//! Who may connect. The computers of one Tailscale network let each other in because Tailscale
//! vouches for them, unless that is switched off. Everywhere else all computers of one owner hold
//! the same secret key and let each other in by it. Neither asks for anything to be confirmed or
//! for a password, and nobody else gets a session.

pub mod addresses;
pub mod computers;
pub mod owner;
pub mod presence;
pub mod proof;
pub mod tailscale;
pub mod ui;

use hbb_common::{
    anyhow::{anyhow, Context},
    config::{store_path, Config},
    sodiumoxide::crypto::sign::{PublicKey, SecretKey},
    toml, ResultType,
};
use std::{io::ErrorKind, path::PathBuf};

pub type Identity = PublicKey;

const MAX_NAME: usize = 64;

/// The computer that controls this one, as it introduced itself after being let in.
pub struct Controller {
    pub identity: String,
    pub id: String,
    pub name: String,
    pub trust: Trust,
}

/// Why a controller was let in.
pub enum Trust {
    /// It proved that it holds this key.
    Owner(owner::OwnerKey),
    /// Tailscale vouched for it.
    Tailscale,
}

impl Trust {
    /// Says why the session has to end, once the reason to let it in is gone.
    pub fn lost(&self) -> Option<&'static str> {
        match self {
            Self::Owner(key) if owner::get().as_ref() != Some(key) => {
                Some("The owner key was changed on that computer")
            }
            Self::Tailscale if !tailscale::enabled() => {
                Some("Tailscale access was switched off on that computer")
            }
            _ => None,
        }
    }
}

pub fn encode(identity: &Identity) -> String {
    crate::encode64(identity.0)
}

/// Text from another computer, about to be shown.
pub fn clean(text: &str) -> String {
    text.chars().filter(|c| !c.is_control()).take(MAX_NAME).collect::<String>().trim().to_owned()
}

/// This computer's own key pair.
pub fn own_key() -> ResultType<(Identity, SecretKey)> {
    let (secret, public) = Config::get_key_pair();
    match (PublicKey::from_slice(&public), SecretKey::from_slice(&secret)) {
        (Some(public), Some(secret)) => Ok((public, secret)),
        _ => Err(anyhow!("This computer has no usable identity key")),
    }
}

fn file(suffix: &str) -> PathBuf {
    Config::path(format!("{}{suffix}.toml", crate::get_app_name()))
}

/// Unlike `config::load_path`, a file that is there but unreadable is an error: taking it for an
/// empty list would erase every computer with the next change.
fn load<T: serde::de::DeserializeOwned + Default>(suffix: &str) -> ResultType<T> {
    let path = file(suffix);
    match std::fs::read_to_string(&path) {
        Ok(text) => toml::from_str(&text).with_context(|| format!("Cannot read {}", path.display())),
        Err(err) if err.kind() == ErrorKind::NotFound => Ok(T::default()),
        Err(err) => Err(err).with_context(|| format!("Cannot open {}", path.display())),
    }
}

fn store<T: serde::Serialize>(suffix: &str, value: &T) -> ResultType<()> {
    let path = file(suffix);
    store_path(path.clone(), value).with_context(|| format!("Cannot save {}", path.display()))
}
