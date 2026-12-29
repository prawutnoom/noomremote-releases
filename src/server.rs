use std::{
    collections::HashMap,
    net::SocketAddr,
    sync::{Arc, Mutex, RwLock, Weak},
    time::Duration,
};

use bytes::Bytes;

pub use connection::*;
use hbb_common::tcp::{self, new_listener};
use hbb_common::{
    allow_err,
    bail,
    config::{Config, Config2, CONNECT_TIMEOUT, RELAY_PORT},
    log,
    protobuf::{Enum, Message as _},
    rendezvous_proto::*,
    socket_client,
    sodiumoxide::crypto::{box_, sign},
    timeout, tokio,
    websocket::{check_ws, is_ws_endpoint},
    ResultType, Stream,
};
use base::message_proto::*;
use service::ServiceTmpl;
use service::{EmptyExtraFieldService, GenericService, Service, Subscriber};
use video_service::VideoSource;

use crate::{
    ipc::Data,
    pairing::{
        clean, encode, own_key, owner,
        proof::{host_proof, SessionBinding},
        tailscale::{self, Link},
        Controller, Trust,
    },
};

mod clipboard_service;
pub mod input_service;

mod connection;
pub mod display_service;
#[cfg(windows)]
pub mod portable_service;
mod service;
mod video_qos;
pub mod video_service;

pub type Childs = Arc<Mutex<Vec<std::process::Child>>>;
type ConnMap = HashMap<i32, ConnInner>;

#[derive(Clone, Default)]
pub struct ConnectionMeta {
    pub control_permissions: Option<ControlPermissions>,
    pub is_kcp: bool,
    /// Only for a connection the direct server accepted itself.
    pub link: Option<Link>,
}

#[cfg(target_os = "macos")]
const CONFIG_SYNC_INTERVAL_SECS: f32 = 0.3;
#[cfg(target_os = "macos")]
// 3s is enough for at least one initial sync attempt:
// 0.3s backoff + up to 1s connect timeout + up to 1s response timeout.
const CONFIG_SYNC_INITIAL_WAIT_SECS: u64 = 3;

lazy_static::lazy_static! {
    pub static ref CHILD_PROCESS: Childs = Default::default();
}

pub struct Server {
    connections: ConnMap,
    services: HashMap<String, Box<dyn Service>>,
    id_count: i32,
}

pub type ServerPtr = Arc<RwLock<Server>>;
pub type ServerPtrWeak = Weak<RwLock<Server>>;

#[cfg(test)]
pub fn new_for_test() -> ServerPtr {
    Arc::new(RwLock::new(Server {
        connections: HashMap::new(),
        services: HashMap::new(),
        id_count: 1000,
    }))
}

pub fn new() -> ServerPtr {
    let mut server = Server {
        connections: HashMap::new(),
        services: HashMap::new(),
        id_count: hbb_common::rand::random::<i32>() % 1000 + 1000, // ensure positive
    };
    {
        server.add_service(Box::new(display_service::new()));
        server.add_service(Box::new(clipboard_service::new(
            clipboard_service::NAME.to_owned(),
        )));
        #[cfg(feature = "unix-file-copy-paste")]
        server.add_service(Box::new(clipboard_service::new(
            clipboard_service::FILE_NAME.to_owned(),
        )));
    }
    {
        if !display_service::capture_cursor_embedded() {
            server.add_service(Box::new(input_service::new_cursor()));
            server.add_service(Box::new(input_service::new_pos()));
            server.add_service(Box::new(input_service::new_window_focus()));
        }
    }
    Arc::new(RwLock::new(server))
}

async fn accept_connection_(
    server: ServerPtr,
    socket: Stream,
    meta: ConnectionMeta,
    slot: crate::rendezvous_mediator::PunchSlot,
) -> ResultType<()> {
    let local_addr = socket.local_addr();
    drop(socket);
    // even we drop socket, below still may fail if not use reuse_addr,
    // there is TIME_WAIT before socket really released, so sometimes we
    // see "Only one usage of each socket address is normally permitted" on windows sometimes,
    let listener = new_listener(local_addr, true).await?;
    log::info!("Server listening on: {}", &listener.local_addr()?);
    if let Ok((stream, addr)) = timeout(CONNECT_TIMEOUT, listener.accept()).await? {
        // The peer is in: the place goes back before the session runs, as every punch's does.
        drop(slot);
        stream.set_nodelay(true).ok();
        let stream_addr = stream.local_addr()?;
        create_tcp_connection(
            server,
            Stream::from(stream, stream_addr),
            addr,
            meta,
        )
        .await?;
    }
    Ok(())
}

pub async fn create_tcp_connection(
    server: ServerPtr,
    stream: Stream,
    addr: SocketAddr,
    meta: ConnectionMeta,
) -> ResultType<()> {
    let mut stream = stream;
    // The address the connection layer keys on, whitelist and admission alike.
    let addr = hbb_common::try_into_v4(addr);
    let id = server.write().unwrap().get_new_id();
    // Admitted before the identity handshake, so a peer that stalls in it, or after it without
    // logging in, holds its place the whole time; an address over its share is turned away.
    let Some(unauthorized) = admit_unauthorized(id, addr.ip()) else {
        bail!("too many unauthenticated connections from {}", addr.ip());
    };
    // Before the handshake, so its read is bounded too; lifted again at authorization.
    stream.set_max_packet_length(MAX_UNAUTHORIZED_MESSAGE);
    let login = tokio::select! {
        login = authenticate(&mut stream, addr, meta.link) => login?,
        _ = unauthorized.evicted() => {
            bail!("evicted to make room for a newer unauthenticated connection");
        }
    };
    let Some((login, controller)) = login else {
        return Ok(());
    };
    drop(unauthorized);
    stream.set_max_packet_length(usize::MAX);

    #[cfg(target_os = "macos")]
    {
        use std::process::Command;
        if let Ok(task) = Command::new("/usr/bin/caffeinate")
            .arg("-u")
            .arg("-t 5")
            .spawn()
        {
            super::CHILD_PROCESS.lock().unwrap().push(task);
        }
        log::info!("wake up macos");
    }
    Connection::start(
        addr,
        stream,
        id,
        Arc::downgrade(&server),
        meta,
        login,
        controller,
    )
    .await;
    Ok(())
}

/// Lets the owner's computers in: returns what one asked for and who it is. `None` when it was
/// refused and has been told why.
async fn authenticate(
    stream: &mut Stream,
    addr: SocketAddr,
    link: Option<Link>,
) -> ResultType<Option<(LoginRequest, Controller)>> {
    let binding = identity_handshake(stream).await?;
    let first = match timeout(CONNECT_TIMEOUT, stream.next()).await? {
        Some(res) => Message::parse_from_bytes(&res?)?,
        None => bail!("Closed before asking for anything"),
    };
    if !is_ip_allowed(addr.ip()) {
        return refuse(stream, "Your ip is blocked by the peer").await;
    }
    if crate::is_server()
        && Config::get_option("allow-only-conn-window-open") == "Y"
        && !crate::check_process("", !crate::platform::is_root())
    {
        return refuse(stream, "The main window is not open").await;
    }
    let Some(message::Union::LoginRequest(login)) = first.union else {
        bail!("Not a login request");
    };
    let owner = owner::get();
    let proven = owner.and_then(|owner| {
        let identity = binding.check_login(&owner, &login.identity, &login.proof)?;
        Some(Controller {
            identity: encode(&identity),
            id: clean(&login.my_id),
            name: clean(&login.my_name),
            trust: Trust::Owner(owner),
        })
    });
    let proven = match (proven, link) {
        (None, Some(link)) if tailscale::enabled() && tailscale::covers(&link) => {
            match tailscale::identify(Some(&link)).await {
                Ok(node) => Some(Controller {
                    identity: format!("tailscale:{}", node.id),
                    id: clean(&login.my_id),
                    name: node.name,
                    trust: Trust::Tailscale,
                }),
                Err(err) => return refuse(stream, &err.to_string()).await,
            }
        }
        (proven, _) => proven,
    };
    match proven {
        Some(controller) => Ok(Some((login, controller))),
        None => {
            hbb_common::throttled_log!(
                Duration::from_secs(10),
                warn,
                "Refused a computer without the owner key, from {}",
                addr.ip()
            );
            refuse(stream, "Identity mismatch: the other computer does not have the same owner key").await
        }
    }
}

async fn refuse<T>(stream: &mut Stream, reason: &str) -> ResultType<Option<T>> {
    let mut response = LoginResponse::new();
    response.set_error(reason.to_owned());
    let mut msg_out = Message::new();
    msg_out.set_login_response(response);
    timeout(CONNECT_TIMEOUT, stream.send(&msg_out)).await??;
    // Let it arrive before the caller drops the stream.
    let _ = timeout(1_000, stream.next()).await;
    Ok(None)
}

/// Our signed identity goes out and the controller's reply keys `stream`. There is no way past it:
/// a connection that does not complete it is dropped.
/// Separate so it can be raced against the connection's eviction.
async fn identity_handshake(stream: &mut Stream) -> ResultType<SessionBinding> {
    let (identity, secret) = own_key()?;
    let (our_pk_b, our_sk_b) = box_::gen_keypair();
    // On a WebRTC transport, bind our DTLS certificate fingerprint to our signed identity so
    // the controller can verify the DTLS channel it negotiated actually terminates at us
    // (not a rendezvous/relay that swapped the SDP fingerprint). Empty on other transports.
    // Fail immediately on WebRTC if the local fingerprint is unavailable: signing "" would
    // only make the client fail-closed after a wasted round-trip.
    let dtls_fingerprint = stream.dtls_fingerprint(true).await.unwrap_or_default();
    if stream.is_webrtc() && dtls_fingerprint.is_empty() {
        bail!("WebRTC local DTLS fingerprint unavailable");
    }
    // A WebRTC stream is encrypted by DTLS and takes no stream key of its own, split or
    // not, so what it advertises is what it runs: 0. Saying 1 there would have a future
    // controller that splits keys on WebRTC agree on a version this side never applies.
    let advertised = if stream.is_webrtc() {
        0
    } else {
        tcp::KX_VERSION_LATEST
    };
    let id_pk = IdPk {
        id: Config::get_id(),
        pk: Bytes::from(our_pk_b.0.to_vec()),
        dtls_fingerprint,
        kx_version: advertised,
        ..Default::default()
    }
    .write_to_bytes()?;
    let signed = sign::sign(&id_pk, &secret);
    let mut msg_out = Message::new();
    msg_out.set_signed_id(SignedId {
        // Without a key the controller hangs up, as it should: nobody may connect here yet.
        proof: owner::get()
            .map(|owner| host_proof(&owner, &identity, &signed))
            .unwrap_or_default()
            .into(),
        id: signed.into(),
        identity: identity.0.to_vec().into(),
        ..Default::default()
    });
    timeout(CONNECT_TIMEOUT, stream.send(&msg_out)).await??;
    let bytes = match timeout(CONNECT_TIMEOUT, stream.next()).await? {
        Some(res) => res?,
        None => bail!("Failed to receive public key"),
    };
    let Some(message::Union::PublicKey(pk)) = Message::parse_from_bytes(&bytes)?.union else {
        bail!("Handshake failed: invalid message type");
    };
    let key = tcp::Encrypt::decode(&pk.symmetric_value, &pk.asymmetric_value, &our_sk_b)?;
    if pk.kx_version > advertised {
        bail!(
            "Handshake failed: key exchange version {} not offered, {} was",
            pk.kx_version,
            advertised
        );
    }
    let transcript = tcp::KxTranscript {
        initiator_pk: &pk.asymmetric_value,
        responder_pk: &our_pk_b.0,
        advertised,
        picked: pk.kx_version,
    };
    let binding = SessionBinding::new(&key, &transcript, &identity);
    stream.set_negotiated_key(key, false, &transcript)?;
    Ok(binding)
}

pub(crate) async fn accept_connection(
    server: ServerPtr,
    socket: Stream,
    peer_addr: SocketAddr,
    meta: ConnectionMeta,
    slot: crate::rendezvous_mediator::PunchSlot,
) {
    if let Err(err) = accept_connection_(server, socket, meta, slot).await {
        log::warn!("Failed to accept connection from {}: {}", peer_addr, err);
    }
}

pub async fn create_relay_connection(
    server: ServerPtr,
    relay_server: String,
    uuid: String,
    peer_addr: SocketAddr,
    ipv4: bool,
    meta: ConnectionMeta,
) {
    if let Err(err) = create_relay_connection_(
        server,
        relay_server,
        uuid.clone(),
        peer_addr,
        ipv4,
        meta,
    )
    .await
    {
        log::error!(
            "Failed to create relay connection for {} with uuid {}: {}",
            peer_addr,
            uuid,
            err
        );
    }
}

async fn create_relay_connection_(
    server: ServerPtr,
    relay_server: String,
    uuid: String,
    peer_addr: SocketAddr,
    ipv4: bool,
    meta: ConnectionMeta,
) -> ResultType<()> {
    // The proxy's address family does not constrain the relay target.
    let relay_server = crate::check_port(relay_server, RELAY_PORT);
    let use_ws_proxy = Config::is_proxy() && is_ws_endpoint(&check_ws(&relay_server));
    let mut stream = socket_client::connect_tcp(
        socket_client::ipv4_to_ipv6(relay_server, ipv4 || use_ws_proxy),
        CONNECT_TIMEOUT,
    )
    .await?;
    let mut msg_out = RendezvousMessage::new();
    let licence_key = crate::get_key(true).await;
    msg_out.set_request_relay(RequestRelay {
        licence_key,
        uuid,
        ..Default::default()
    });
    stream.send(&msg_out).await?;
    create_tcp_connection(server, stream, peer_addr, meta).await?;
    Ok(())
}

impl Server {
    fn is_video_service_name(name: &str) -> bool {
        name.starts_with(VideoSource::Monitor.service_name_prefix())
    }

    pub fn try_add_monitor_service(&mut self, display_idx: usize) {
        let monitor_service_name =
            video_service::get_service_name(VideoSource::Monitor, display_idx);
        if !self.contains(&monitor_service_name) {
            self.add_service(Box::new(video_service::new(
                VideoSource::Monitor,
                display_idx,
            )));
        }
    }

    pub fn add_monitor_connection(
        &mut self,
        conn: ConnInner,
        noperms: &Vec<&'static str>,
        display_idx: usize,
    ) {
        let monitor_service_name =
            video_service::get_service_name(VideoSource::Monitor, display_idx);
        for s in self.services.values() {
            let name = s.name();
            if Self::is_video_service_name(&name) && name != monitor_service_name {
                continue;
            }
            if !noperms.contains(&(&name as _)) {
                s.on_subscribe(conn.clone());
            }
        }
        #[cfg(target_os = "macos")]
        self.update_enable_retina();
        self.connections.insert(conn.id(), conn);
    }

    pub fn remove_connection(&mut self, conn: &ConnInner) {
        for s in self.services.values() {
            s.on_unsubscribe(conn.id());
        }
        self.connections.remove(&conn.id());
        #[cfg(target_os = "macos")]
        self.update_enable_retina();
    }

    pub fn close_connections(&mut self) {
        let conn_inners: Vec<_> = self.connections.values_mut().collect();
        for c in conn_inners {
            let mut misc = Misc::new();
            misc.set_stop_service(true);
            let mut msg = Message::new();
            msg.set_misc(misc);
            c.send(Arc::new(msg));
        }
    }

    fn add_service(&mut self, service: Box<dyn Service>) {
        let name = service.name();
        self.services.insert(name, service);
    }

    pub fn contains(&self, name: &str) -> bool {
        self.services.contains_key(name)
    }

    pub fn subscribe(&mut self, name: &str, conn: ConnInner, sub: bool) {
        if let Some(s) = self.services.get(name) {
            if s.is_subed(conn.id()) == sub {
                return;
            }
            if sub {
                s.on_subscribe(conn.clone());
            } else {
                s.on_unsubscribe(conn.id());
            }
            #[cfg(target_os = "macos")]
            self.update_enable_retina();
        }
    }

    // get a new unique id
    pub fn get_new_id(&mut self) -> i32 {
        self.id_count += 1;
        self.id_count
    }

    pub fn set_video_service_opt(
        &self,
        display: Option<(VideoSource, usize)>,
        opt: &str,
        value: &str,
    ) {
        for (k, v) in self.services.iter() {
            if let Some((source, display)) = display {
                if k != &video_service::get_service_name(source, display) {
                    continue;
                }
            }

            if Self::is_video_service_name(k) {
                v.set_option(opt, value);
            }
        }
    }

    fn get_subbed_displays_count(&self, conn_id: i32) -> usize {
        self.services
            .keys()
            .filter(|k| {
                Self::is_video_service_name(k)
                    && self
                        .services
                        .get(*k)
                        .map(|s| s.is_subed(conn_id))
                        .unwrap_or(false)
            })
            .count()
    }

    fn capture_displays(
        &mut self,
        conn: ConnInner,
        source: VideoSource,
        displays: &[usize],
        include: bool,
        exclude: bool,
    ) {
        let displays = displays
            .iter()
            .map(|d| video_service::get_service_name(source, *d))
            .collect::<Vec<_>>();
        let keys = self.services.keys().cloned().collect::<Vec<_>>();
        for name in keys.iter() {
            if Self::is_video_service_name(&name) {
                if displays.contains(&name) {
                    if include {
                        self.subscribe(&name, conn.clone(), true);
                    }
                } else {
                    if exclude {
                        self.subscribe(&name, conn.clone(), false);
                    }
                }
            }
        }
    }

    #[cfg(target_os = "macos")]
    fn update_enable_retina(&self) {
        let mut video_service_count = 0;
        for (name, service) in self.services.iter() {
            if Self::is_video_service_name(&name) && service.ok() {
                video_service_count += 1;
            }
        }
        *scrap::quartz::ENABLE_RETINA.lock().unwrap() = video_service_count < 2;
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        for s in self.services.values() {
            s.join();
        }
    }
}

pub fn check_zombie() {
    std::thread::spawn(|| loop {
        let mut lock = CHILD_PROCESS.lock().unwrap();
        let mut i = 0;
        while i != lock.len() {
            let c = &mut (*lock)[i];
            if let Ok(Some(_)) = c.try_wait() {
                lock.remove(i);
            } else {
                i += 1;
            }
        }
        drop(lock);
        std::thread::sleep(Duration::from_millis(100));
    });
}

/// Start the host server that allows the remote peer to control the current machine.
///
/// # Arguments
///
/// * `is_server` - Whether the current client is definitely the server.
/// If true, the server will be started.
/// Otherwise, client will check if there's already a server and start one if not.
/// * `no_server` - If `is_server` is false, whether to start a server if not found.
#[tokio::main]
pub async fn start_server(is_server: bool, no_server: bool) {
    use std::sync::Once;
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        #[cfg(windows)]
        base::platform::windows::start_cpu_performance_monitor();
    });

    if is_server {
        #[cfg(windows)]
        if !crate::is_server() {
            if let Err(err) = start_gui_ipc().await {
                log::error!("Local hosting unavailable: failed to start GUI IPC listener: {err:#}");
                return;
            }
        }
        crate::common::set_server_running(true);
        if !cfg!(windows) || crate::is_server() {
            std::thread::spawn(move || {
                if let Err(err) = crate::ipc::start("") {
                    log::error!("Failed to start ipc: {}", err);
                    if crate::is_server() {
                        #[cfg(windows)]
                        {
                            const MAIN_IPC_STARTUP_GRACE: Duration = Duration::from_secs(1);
                            // Give the GUI time to arrange its replacement before forced takeover.
                            std::thread::sleep(MAIN_IPC_STARTUP_GRACE);
                            match crate::ipc::start("") {
                                Ok(()) => return,
                                Err(err) => log::error!("Failed to retry ipc startup: {err}"),
                            }
                        }
                        log::error!("ipc is occupied by another process, try kill it");
                        std::thread::spawn(stop_main_window_process).join().ok();
                    }
                    std::process::exit(-1);
                }
            });
        }
        input_service::fix_key_down_timeout_loop();
        #[cfg(target_os = "macos")]
        wait_initial_config_sync().await;
        #[cfg(feature = "hwcodec")]
        scrap::hwcodec::start_check_process();
        crate::RendezvousMediator::start_all().await;
    } else {
        match crate::ipc::connect(1000, "").await {
            Ok(mut conn) => {
                if conn.send(&Data::SyncConfig(None)).await.is_ok() {
                    if let Ok(Some(data)) = conn.next_timeout(1000).await {
                        match data {
                            Data::SyncConfig(Some(configs)) => {
                                let (config, config2) = *configs;
                                if Config::set(config) {
                                    log::info!("config synced");
                                }
                                if Config2::set(config2) {
                                    log::info!("config2 synced");
                                }
                            }
                            _ => {}
                        }
                    }
                }
                #[cfg(feature = "hwcodec")]
                #[cfg(target_os = "windows")]
                crate::ipc::client_get_hwcodec_config_thread(0);
            }
            Err(err) => {
                log::info!("server not started: {err:?}, no_server: {no_server}");
                if no_server {
                    hbb_common::sleep(1.0).await;
                    std::thread::spawn(|| start_server(false, true));
                } else {
                    log::info!("try start server");
                    std::thread::spawn(|| start_server(true, false));
                }
            }
        }
    }
}

#[cfg(windows)]
async fn start_gui_ipc() -> ResultType<()> {
    let incoming = crate::ipc::new_listener("").await?;
    tokio::spawn(crate::ipc::start_with_listener("", incoming));
    Ok(())
}

#[cfg(target_os = "macos")]
#[tokio::main(flavor = "current_thread")]
pub async fn start_ipc_url_server() {
    log::debug!("Start an ipc server for listening to url schemes");
    match crate::ipc::new_listener("_url").await {
        Ok(mut incoming) => {
            while let Some(Ok(conn)) = incoming.next().await {
                let mut conn = crate::ipc::Connection::new(conn);
                match conn.next_timeout(1000).await {
                    Ok(Some(data)) => match data {
                        Data::UrlLink(url) => {
                            let mut m = HashMap::new();
                            m.insert("name", "on_url_scheme_received");
                            m.insert("url", url.as_str());
                            let event = serde_json::to_string(&m).unwrap_or("".to_owned());
                            match crate::flutter::push_global_event(
                                crate::flutter::APP_TYPE_MAIN,
                                event,
                            ) {
                                None => log::warn!("No main window app found!"),
                                Some(..) => {}
                            }
                        }
                        _ => {
                            log::warn!("An unexpected data was sent to the ipc url server.")
                        }
                    },
                    Err(err) => {
                        log::error!("{}", err);
                    }
                    _ => {}
                }
            }
        }
        Err(err) => {
            log::error!("{}", err);
        }
    }
}

#[cfg(target_os = "macos")]
async fn wait_initial_config_sync() {
    if crate::platform::is_root() {
        return;
    }

    // Non-server process should not block startup, but still keeps background sync/watch alive.
    if !crate::is_server() {
        tokio::spawn(async move {
            sync_and_watch_config_dir(None).await;
        });
        return;
    }

    let (sync_done_tx, mut sync_done_rx) = tokio::sync::oneshot::channel::<()>();
    tokio::spawn(async move {
        sync_and_watch_config_dir(Some(sync_done_tx)).await;
    });

    // Server process waits up to N seconds for initial root->local sync to reduce stale-start window.
    tokio::select! {
        _ = &mut sync_done_rx => {
        }
        _ = tokio::time::sleep(Duration::from_secs(CONFIG_SYNC_INITIAL_WAIT_SECS)) => {
            log::warn!(
                "timed out waiting {}s for initial config sync, continue startup and keep syncing in background",
                CONFIG_SYNC_INITIAL_WAIT_SECS
            );
        }
    }
}

#[cfg(target_os = "macos")]
async fn sync_and_watch_config_dir(sync_done_tx: Option<tokio::sync::oneshot::Sender<()>>) {
    let mut cfg0 = (Config::get(), Config2::get());
    let mut synced = false;
    let mut is_root_config_empty = false;
    let mut sync_done_tx = sync_done_tx;
    let tries = if crate::is_server() { 30 } else { 3 };
    log::debug!("#tries of ipc service connection: {}", tries);
    use hbb_common::sleep;
    for i in 1..=tries {
        sleep(i as f32 * CONFIG_SYNC_INTERVAL_SECS).await;
        match crate::ipc::connect_root_service(1000).await {
            Ok(mut conn) => {
                if !synced {
                    if conn.send(&Data::SyncConfig(None)).await.is_ok() {
                        if let Ok(Some(data)) = conn.next_timeout(1000).await {
                            match data {
                                Data::SyncConfig(Some(configs)) => {
                                    let (config, config2) = *configs;
                                    let _chk = crate::ipc::CheckIfRestart::new();
                                    #[cfg(target_os = "macos")]
                                    let _chk_pk = crate::CheckIfResendPk::new();
                                    if !config.is_empty() {
                                        cfg0 = (config.clone(), config2.clone());
                                        Config::set(config);
                                        Config2::set(config2);
                                        log::info!("sync config from root");
                                    } else {
                                        // only on macos, because this issue was only reproduced on macos
                                        #[cfg(target_os = "macos")]
                                        {
                                            // root config is empty, mark for sync in watch loop
                                            // to prevent root from generating a new config on login screen
                                            is_root_config_empty = true;
                                        }
                                    }
                                    synced = true;
                                    // Notify startup waiter once initial sync phase finishes successfully.
                                    if let Some(tx) = sync_done_tx.take() {
                                        let _ = tx.send(());
                                    }
                                }
                                _ => {}
                            };
                        };
                    }
                    if !synced {
                        log::warn!(
                            "initial config sync from root failed, reconnecting to ipc_service"
                        );
                        continue;
                    }
                }

                loop {
                    sleep(CONFIG_SYNC_INTERVAL_SECS).await;
                    let cfg = (Config::get(), Config2::get());
                    let should_sync = cfg != cfg0 || (is_root_config_empty && !cfg.0.is_empty());
                    if should_sync {
                        if is_root_config_empty {
                            log::info!("root config is empty, sync our config to root");
                        } else {
                            log::info!("config updated, sync to root");
                        }
                        match conn.send(&Data::SyncConfig(Some(cfg.clone().into()))).await {
                            Err(e) => {
                                log::error!("sync config to root failed: {}", e);
                                match crate::ipc::connect_root_service(1000).await {
                                    Ok(mut _conn) => {
                                        conn = _conn;
                                        log::info!("reconnected to ipc_service");
                                    }
                                    _ => {}
                                }
                            }
                            _ => {
                                match conn.next_timeout(1000).await {
                                    Ok(Some(Data::SyncConfig(None))) => {
                                        cfg0 = cfg;
                                        is_root_config_empty = false;
                                    }
                                    _ => hbb_common::throttled_log!(
                                        Duration::from_secs(30),
                                        error,
                                        "Host did not confirm configuration sync"
                                    ),
                                }
                            }
                        }
                    }
                }
            }
            Err(_) => {
                log::info!("#{} try: failed to connect to ipc_service", i);
            }
        }
    }
    // Notify startup waiter even when initial sync is skipped/failed, to avoid unnecessary waiting.
    if let Some(tx) = sync_done_tx.take() {
        let _ = tx.send(());
    }
    log::warn!("skipped config sync");
}

#[tokio::main(flavor = "current_thread")]
pub async fn stop_main_window_process() {
    const IPC_TIMEOUT_MS: u64 = 1_000;
    // this may also kill another --server process,
    // but --server usually can be auto restarted by --service, so it is ok
    if let Ok(mut conn) = crate::ipc::connect(IPC_TIMEOUT_MS, "").await {
        #[cfg(target_os = "macos")]
        if unsafe { hbb_common::libc::geteuid() } != 0 && crate::platform::is_installed() {
            allow_err!(
                conn.send_takeover_close(IPC_TIMEOUT_MS).await,
                "Main IPC takeover failed"
            );
            return;
        }
        conn.send(&crate::ipc::Data::Close).await.ok();
    }
    #[cfg(windows)]
    {
        // in case above failure, e.g. zombie process
        if let Err(e) = crate::platform::try_kill_rustdesk_main_window_process() {
            log::error!("kill failed: {}", e);
        }
    }
}

#[cfg(all(test, windows))]
mod windows_gui_startup_tests {
    use super::*;
    use parity_tokio_ipc::{Endpoint, SecurityAttributes};
    use std::{os::windows::io::AsRawHandle, process::Command};
    use windows::Win32::{
        Foundation::{HANDLE, WAIT_OBJECT_0},
        System::Threading::WaitForSingleObject,
    };

    const CHILD_TEST: &str = "RUSTDESK_TEST_GUI_IPC_CHILD";
    const CHILD_TIMEOUT_MS: u32 = 10_000;
    // An unmatched test filter exits with zero without running the child assertions.
    const CHILD_SUCCESS_EXIT_CODE: i32 = 42;

    #[test]
    fn windows_gui_survives_ipc_bind_failure() {
        if std::env::var_os(CHILD_TEST).is_some() {
            *hbb_common::config::APP_NAME.write().unwrap() =
                format!("RustDesk-ipc-test-{}", std::process::id());
            let runtime = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .unwrap();
            let _incoming = runtime.block_on(async {
                let mut endpoint = Endpoint::new(Config::ipc_path(""));
                endpoint
                    .set_security_attributes(SecurityAttributes::allow_everyone_create().unwrap());
                endpoint.incoming().unwrap()
            });
            start_server(true, false);
            assert!(!crate::common::is_server_running());
            std::process::exit(CHILD_SUCCESS_EXIT_CODE);
        }

        let mut child = Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "server::windows_gui_startup_tests::windows_gui_survives_ipc_bind_failure",
                "--nocapture",
            ])
            .env(CHILD_TEST, "1")
            .spawn()
            .unwrap();
        let result =
            unsafe { WaitForSingleObject(HANDLE(child.as_raw_handle()), CHILD_TIMEOUT_MS) };
        if result != WAIT_OBJECT_0 {
            child.kill().unwrap();
            child.wait().unwrap();
            panic!("GUI IPC startup test timed out or failed to wait: {result:?}");
        }
        assert_eq!(
            child.wait().unwrap().code(),
            Some(CHILD_SUCCESS_EXIT_CODE),
            "GUI subprocess did not complete the startup assertions"
        );
    }
}
