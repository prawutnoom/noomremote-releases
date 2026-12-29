//! Which computers can be reached right now and how far away they are. On the same network and over
//! Tailscale they answer a discovery packet themselves, or a connection to the address they were
//! reached at before; the rendezvous server, if there is one, knows about the others.
//!
//! None of this is proof of anything. It decides what the list shows and which address is tried
//! first; whoever answers there still has to be confirmed by the owner key or by Tailscale.

use super::{addresses, clean, computers};
use base::message_proto::{message, Message};
use hbb_common::{
    bail,
    config::Config,
    futures::{
        future::{join_all, select_ok},
        FutureExt,
    },
    log,
    protobuf::Message as _,
    rendezvous_proto::{rendezvous_message, PeerDiscovery, RendezvousMessage},
    socket_client::connect_tcp_local,
    timeout,
    tokio::{self, net::UdpSocket},
    ResultType,
};
use serde_derive::Serialize;
use std::{
    collections::HashMap,
    net::{SocketAddr, ToSocketAddrs},
    sync::Mutex,
    time::{Duration, Instant},
};

const INTERVAL: Duration = Duration::from_secs(5);
const WAIT_MS: u64 = 700;
/// For a connection, which may have to find its way through a VPN first.
const CONNECT_WAIT_MS: u64 = 2_000;
/// The first packet through a VPN can take longer than one round waits.
const FIND_ROUNDS: usize = 3;

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize)]
pub struct Presence {
    /// `None` until the first round is over.
    pub online: Option<bool>,
    /// Round trip in milliseconds, when the computer answered directly.
    pub ping: Option<u32>,
}

/// A computer on this network or on Tailscale's that runs the same program and is not in the list yet.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Nearby {
    pub id: String,
    pub name: String,
    pub platform: String,
    pub address: String,
}

#[derive(Default)]
struct State {
    running: bool,
    finished: Option<Instant>,
    computers: HashMap<String, Presence>,
    /// One for each address a computer answers at.
    nearby: Vec<Nearby>,
}

lazy_static::lazy_static! {
    static ref STATE: Mutex<State> = Default::default();
}

pub fn of(id: &str) -> Presence {
    let state = STATE.lock().unwrap();
    state.computers.get(id).copied().unwrap_or_default()
}

pub fn nearby() -> Vec<Nearby> {
    let mut nearby: Vec<Nearby> = Vec::new();
    for computer in &STATE.lock().unwrap().nearby {
        if !nearby.iter().any(|n| n.id == computer.id) {
            nearby.push(computer.clone());
        }
    }
    nearby
}

/// Where a computer that is not in the list answers directly.
pub fn addresses(id: &str) -> Vec<String> {
    let state = STATE.lock().unwrap();
    state.nearby.iter().filter(|n| n.id == id).map(|n| n.address.clone()).collect()
}

/// The same for somebody who connects before the list was filled, or without ever opening it.
pub async fn find(id: &str) -> Vec<String> {
    for _ in 0..FIND_ROUNDS {
        let pongs = match discover(&[]).await {
            Ok(pongs) => pongs,
            Err(err) => {
                log::warn!("Could not look for {id}: {err:#}");
                break;
            }
        };
        let found: Vec<_> = pongs.into_iter().filter(|pong| pong.computer.id == id).collect();
        if !found.is_empty() {
            let addresses = found.into_iter().map(|pong| pong.computer.address);
            return addresses.filter(|address| !address.is_empty()).collect();
        }
    }
    Vec::new()
}

/// Looks again unless that happened just now. Called for as long as somebody watches the list, so
/// nothing runs behind a hidden window.
pub fn refresh() {
    {
        let mut state = STATE.lock().unwrap();
        if state.running || state.finished.is_some_and(|at| at.elapsed() < INTERVAL) {
            return;
        }
        state.running = true;
    }
    std::thread::spawn(|| {
        if let Err(err) = look() {
            hbb_common::throttled_log!(
                Duration::from_secs(60),
                warn,
                "Could not look for computers: {err:#}"
            );
        }
        let mut state = STATE.lock().unwrap();
        state.running = false;
        state.finished = Some(Instant::now());
    });
}

struct Pong {
    computer: Nearby,
    ping: u32,
}

#[tokio::main(flavor = "current_thread")]
async fn look() -> ResultType<()> {
    let known = computers::list()?;
    let pongs = discover(&known).await?;

    let mut found = HashMap::new();
    let mut addresses: HashMap<String, Vec<String>> = HashMap::new();
    let mut nearby: Vec<Nearby> = Vec::new();
    for Pong { computer, ping } in pongs {
        if known.iter().any(|c| c.id == computer.id) {
            if !computer.address.is_empty() {
                addresses.entry(computer.id.clone()).or_default().push(computer.address);
            }
            let presence = found.entry(computer.id).or_insert(Presence {
                online: Some(true),
                ping: Some(ping),
            });
            presence.ping = presence.ping.min(Some(ping));
        } else if !computer.address.is_empty() && !nearby.contains(&computer) {
            nearby.push(computer);
        }
    }
    for (id, addresses) in &addresses {
        computers::found_at(id, addresses)?;
    }
    let silent: Vec<computers::Computer> =
        known.into_iter().filter(|c| !found.contains_key(&c.id)).collect();
    {
        let mut state = STATE.lock().unwrap();
        state.nearby = nearby;
        state.computers.retain(|id, _| silent.iter().any(|c| c.id == *id));
        state.computers.extend(found);
    }
    let answers = join_all(silent.iter().map(knock)).await;
    let mut rest = Vec::new();
    for (computer, answer) in silent.into_iter().zip(answers) {
        let Some((address, ping)) = answer else {
            rest.push(computer.id);
            continue;
        };
        computers::found_at(&computer.id, &[address])?;
        let presence = Presence {
            online: Some(true),
            ping: Some(ping),
        };
        STATE.lock().unwrap().computers.insert(computer.id, presence);
    }
    if !rest.is_empty() {
        crate::client::peer_online::query_online_states(rest, |onlines, offlines| {
            let mut state = STATE.lock().unwrap();
            for (ids, online) in [(onlines, true), (offlines, false)] {
                for id in ids {
                    let presence = Presence {
                        online: Some(online),
                        ping: None,
                    };
                    state.computers.insert(id, presence);
                }
            }
        })
        .await;
    }
    Ok(())
}

/// Discovery packets do not get through everywhere, but where a session can begin this does. Returns
/// the address that answered first and how many milliseconds away it is.
async fn knock(computer: &computers::Computer) -> Option<(String, u32)> {
    let attempts: Vec<_> = computer
        .addresses()
        .into_iter()
        .map(|address| {
            async move {
                let ping = timeout(CONNECT_WAIT_MS, greeted(&address, &computer.identity)).await??;
                hbb_common::anyhow::Ok((address, ping))
            }
            .boxed()
        })
        .collect();
    if attempts.is_empty() {
        return None;
    }
    select_ok(attempts).await.ok().map(|(answer, _)| answer)
}

/// The host introduces itself first, so there is nothing to send.
async fn greeted(address: &str, identity: &str) -> ResultType<u32> {
    let sent = Instant::now();
    let host = crate::check_port(address, crate::DIRECT_PORT);
    let mut stream = connect_tcp_local(host, None, CONNECT_WAIT_MS).await?;
    let ping = sent.elapsed().as_millis() as u32;
    let Some(greeting) = stream.next().await else {
        bail!("Reset by the peer");
    };
    match Message::parse_from_bytes(&greeting?)?.union {
        Some(message::Union::SignedId(si)) if crate::encode64(&si.identity) == identity => Ok(ping),
        _ => bail!("Another computer answered"),
    }
}

/// Asks the whole network, everyone on Tailscale's, and the known addresses in case they are on yet
/// another one.
async fn discover(known: &[computers::Computer]) -> ResultType<Vec<Pong>> {
    let mut ping = RendezvousMessage::new();
    ping.set_peer_discovery(PeerDiscovery {
        cmd: "ping".to_owned(),
        // So that this computer does not answer itself.
        id: Config::get_id(),
        ..Default::default()
    });
    let ping = ping.write_to_bytes()?;
    let everyone = SocketAddr::from(([255, 255, 255, 255], crate::DISCOVERY_PORT));
    let mut targets = vec![everyone];
    for address in known.iter().flat_map(|c| c.addresses()) {
        let host = crate::check_port(&address, crate::DIRECT_PORT);
        let resolved = tokio::task::spawn_blocking(move || host.to_socket_addrs()).await?;
        if let Some(mut to) = resolved.ok().and_then(|mut all| all.find(|a| a.is_ipv4())) {
            to.set_port(crate::DISCOVERY_PORT);
            if !targets.contains(&to) {
                targets.push(to);
            }
        }
    }
    for ip in tokio::task::spawn_blocking(addresses::on_tailscale).await? {
        let to = SocketAddr::from((ip, crate::DISCOVERY_PORT));
        if !targets.contains(&to) {
            targets.push(to);
        }
    }
    let mut asking = Vec::new();
    for socket in crate::lan::broadcast_sockets() {
        // The unspecified address routes by itself; the others only speak for their own network.
        let routes = socket.local_addr().map_or(false, |a| a.ip().is_unspecified());
        socket.set_nonblocking(true)?;
        let socket = UdpSocket::from_std(socket)?;
        let targets = if routes { &targets[..] } else { &targets[..1] };
        asking.push(ask(socket, &ping, targets));
    }
    Ok(join_all(asking).await.into_iter().flatten().collect())
}

async fn ask(socket: UdpSocket, ping: &[u8], targets: &[SocketAddr]) -> Vec<Pong> {
    let sent = Instant::now();
    for target in targets {
        if let Err(err) = socket.send_to(ping, target).await {
            // Common for adapters that are not connected.
            log::trace!("discovery to {target} failed: {err}");
        }
    }
    let mut pongs = Vec::new();
    let _ = timeout(WAIT_MS, async {
        let mut buf = [0; 2048];
        loop {
            // Windows reports an unreachable target here; the others may still answer.
            let Ok((len, from)) = socket.recv_from(&mut buf).await else {
                hbb_common::sleep(0.01).await;
                continue;
            };
            if let Some(computer) = read_pong(&buf[..len], from) {
                pongs.push(Pong {
                    computer,
                    ping: sent.elapsed().as_millis() as u32,
                });
            }
        }
    })
    .await;
    pongs
}

fn read_pong(bytes: &[u8], from: SocketAddr) -> Option<Nearby> {
    let message = RendezvousMessage::parse_from_bytes(bytes).ok()?;
    let Some(rendezvous_message::Union::PeerDiscovery(pong)) = message.union else {
        return None;
    };
    if pong.cmd != "pong" || !crate::common::is_valid_untrusted_peer_id(&pong.id) {
        return None;
    }
    let address = match pong.misc.parse::<u16>() {
        // Direct connections are switched off there.
        Ok(0) => String::new(),
        Ok(port) if port as i32 != crate::DIRECT_PORT => format!("{}:{port}", from.ip()),
        _ => from.ip().to_string(),
    };
    Some(Nearby {
        name: match clean(&pong.hostname) {
            name if name.is_empty() => pong.id.clone(),
            name => name,
        },
        platform: clean(&pong.platform),
        id: pong.id,
        address,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_pong_tells_where_to_connect() {
        let pong = |misc: &str| {
            let mut message = RendezvousMessage::new();
            message.set_peer_discovery(PeerDiscovery {
                cmd: "pong".to_owned(),
                id: "123456789".to_owned(),
                hostname: "PC\n".to_owned(),
                misc: misc.to_owned(),
                ..Default::default()
            });
            let from = "192.168.1.5:21129".parse().unwrap();
            read_pong(&message.write_to_bytes().unwrap(), from).unwrap()
        };
        assert_eq!(pong("21128").address, "192.168.1.5");
        assert_eq!(pong("4000").address, "192.168.1.5:4000");
        assert_eq!(pong("0").address, "");
        assert_eq!(pong("21128").name, "PC");
    }
}
