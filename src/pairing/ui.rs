//! What the main window can ask, as JSON in both directions so that one bridge function is enough.

use super::{
    addresses, computers,
    owner::{self, OwnerKey},
    presence, tailscale,
};
use hbb_common::{bail, config::PeerConfig, tokio, ResultType};
use serde_derive::Deserialize;
use serde_json::{json, Value};

#[derive(Debug, Deserialize)]
#[serde(tag = "do", rename_all = "kebab-case")]
enum Request {
    /// My Computers, with who is online.
    Computers,
    Rename { id: String, name: String },
    Remove { id: String },
    /// Computers on this network that are not in the list.
    Nearby,
    /// Where this computer can be reached without a server.
    Addresses,
    /// Whether computers of the same Tailscale network can reach this one.
    Tailscale,

    /// Whether this computer has an owner key.
    OwnerKey,
    NewOwnerKey,
    SetOwnerKey { key: String },
    /// The key itself, to copy it to another computer.
    ShowOwnerKey,

    /// Installs a newer version, whose setup program the main window has downloaded.
    #[cfg(windows)]
    Update {
        setup: std::path::PathBuf,
        sha256: String,
    },
}

/// `{"ok": …}`, or `{"error": "…"}` with a text for the user.
pub fn handle(request: &str) -> String {
    match serde_json::from_str(request).map_err(Into::into).and_then(answer) {
        Ok(value) => json!({ "ok": value }),
        Err(err) => json!({ "error": err.to_string() }),
    }
    .to_string()
}

fn answer(request: Request) -> ResultType<Value> {
    Ok(match request {
        Request::Computers => {
            presence::refresh();
            let mut list = Vec::new();
            for computer in computers::list()? {
                let presence = presence::of(&computer.id);
                let mut value = serde_json::to_value(computer)?;
                value["online"] = json!(presence.online);
                value["ping"] = json!(presence.ping);
                list.push(value);
            }
            Value::Array(list)
        }
        Request::Rename { id, name } => json!(computers::rename(&id, &name)?),
        Request::Remove { id } => {
            computers::remove(&id)?;
            // Its settings, and the password for its lock screen if one was saved.
            PeerConfig::remove(&id);
            Value::Null
        }
        Request::Nearby => {
            presence::refresh();
            json!(presence::nearby())
        }
        Request::Addresses => json!(addresses::own()),
        Request::Tailscale => json!(tailscale::state()),
        Request::OwnerKey => {
            let key = owner::get();
            if let Some(key) = &key {
                // The service has its own profile, which is empty after installing.
                let offer = owner::Request::Offer { key: key.clone(), saved: owner::has_saved() };
                if let Err(err) = ask_host(offer) {
                    hbb_common::throttled_log!(
                        std::time::Duration::from_secs(60),
                        warn,
                        "The service did not get the owner key: {err:#}"
                    );
                }
            }
            json!(key.is_some())
        }
        Request::NewOwnerKey => json!(use_key(OwnerKey::new())?),
        Request::SetOwnerKey { key } => json!(use_key(key.try_into()?)?),
        Request::ShowOwnerKey => json!(owner::get()),
        #[cfg(windows)]
        Request::Update { setup, sha256 } => {
            // Installing replaces the folder of the program, and a key that came as a file in it.
            if let (Some(key), false) = (owner::get(), owner::has_saved()) {
                use_key(key)?;
            }
            json!(crate::platform::windows::update::start(&setup, &sha256)?)
        }
    })
}

/// The host first: with two different keys this computer could control others but not be controlled.
fn use_key(key: OwnerKey) -> ResultType<()> {
    ask_host(owner::Request::SetKey(key.clone()))?;
    owner::set(&key)
}

#[tokio::main(flavor = "current_thread")]
async fn ask_host(request: owner::Request) -> ResultType<()> {
    match crate::ipc::owner_key(request).await? {
        owner::Response::Done => Ok(()),
        owner::Response::Error(error) => bail!(error),
    }
}
