//! The owner's secret key. Every computer of one owner holds the same one, and holding it is all
//! it takes to control another of them. Without it a computer lets nobody in.
//!
//! It is either saved in this profile, protected like the computer's own key, or it came as a file
//! beside the program in the owner's private package. The public packages never contain one.

use hbb_common::{
    anyhow::{anyhow, Context},
    key_protection,
    sodiumoxide::crypto::auth,
    ResultType,
};
use serde_derive::{Deserialize, Serialize};
use std::{io::ErrorKind, sync::Mutex, time::Duration};

const SHIPPED_FILE: &str = "owner.key";

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(into = "String", try_from = "String")]
pub struct OwnerKey(auth::Key);

impl std::fmt::Debug for OwnerKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("OwnerKey")
    }
}

impl From<OwnerKey> for String {
    fn from(key: OwnerKey) -> Self {
        crate::encode64(key.0 .0)
    }
}

impl TryFrom<String> for OwnerKey {
    type Error = hbb_common::anyhow::Error;

    fn try_from(text: String) -> ResultType<Self> {
        crate::decode64(text.split_whitespace().collect::<String>())
            .ok()
            .and_then(|key| auth::Key::from_slice(&key))
            .map(Self)
            .ok_or_else(|| anyhow!("This is not an owner key"))
    }
}

impl OwnerKey {
    pub fn new() -> Self {
        Self(auth::gen_key())
    }

    pub(super) fn tag(&self, message: &[u8]) -> Vec<u8> {
        auth::authenticate(message, &self.0).as_ref().to_vec()
    }

    pub(super) fn made(&self, tag: &[u8], message: &[u8]) -> bool {
        auth::Tag::from_slice(tag).map_or(false, |tag| auth::verify(&tag, message, &self.0))
    }
}

#[derive(Default, Serialize, Deserialize)]
struct Saved {
    #[serde(default)]
    key: Vec<u8>,
}

lazy_static::lazy_static! {
    static ref KEY: Mutex<Option<OwnerKey>> = Default::default();
}

pub fn get() -> Option<OwnerKey> {
    let mut key = KEY.lock().unwrap();
    if key.is_none() {
        for read in [saved, shipped] {
            match read() {
                Ok(None) => continue,
                Ok(found) => *key = found,
                Err(err) => {
                    hbb_common::throttled_log!(
                        Duration::from_secs(60),
                        error,
                        "The owner key is unusable: {err:#}"
                    );
                    continue;
                }
            }
            break;
        }
    }
    key.clone()
}

/// Sessions that began with another key end within a second.
pub fn set(key: &OwnerKey) -> ResultType<()> {
    let mut lock = KEY.lock().unwrap();
    let key_bytes = key_protection::protect(&key.0 .0)?;
    super::store("_owner", &Saved { key: key_bytes })?;
    *lock = Some(key.clone());
    Ok(())
}

fn saved() -> ResultType<Option<OwnerKey>> {
    let key = super::load::<Saved>("_owner")?.key;
    if key.is_empty() {
        return Ok(None);
    }
    let key = auth::Key::from_slice(&key_protection::unprotect(&key)?);
    Ok(Some(OwnerKey(key.ok_or_else(|| anyhow!("The saved key is damaged"))?)))
}

fn shipped() -> ResultType<Option<OwnerKey>> {
    let path = std::env::current_exe()?.with_file_name(SHIPPED_FILE);
    match std::fs::read_to_string(&path) {
        Ok(text) => OwnerKey::try_from(text).map(Some),
        Err(err) if err.kind() == ErrorKind::NotFound => Ok(None),
        Err(err) => Err(err).with_context(|| format!("Cannot open {}", path.display())),
    }
}

/// What the main window may ask of the process that hosts this computer, which has its own profile
/// when it is the installed service.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub enum Request {
    /// The key of the main window. `saved` if somebody chose it there, so that it did not just come
    /// with the program.
    Offer { key: OwnerKey, saved: bool },
    SetKey(OwnerKey),
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub enum Response {
    Done,
    Error(String),
}

pub fn handle(request: Request) -> Response {
    let key = match request {
        Request::SetKey(key) => key,
        Request::Offer { key, saved } => {
            if !takes(get().as_ref(), has_saved, &key, saved) {
                return Response::Done;
            }
            key
        }
    };
    if let Err(err) = set(&key) {
        return Response::Error(format!("{err:#}"));
    }
    hbb_common::log::info!("The owner key was changed");
    Response::Done
}

/// Whether the main window saved a key itself. A file that cannot be read counts as one.
pub fn has_saved() -> bool {
    !matches!(saved(), Ok(None))
}

/// A freshly installed service knows no more than the package it came in. What was chosen before
/// installing goes on to count, but no offer replaces a key that was saved here.
fn takes(
    own: Option<&OwnerKey>,
    own_saved: impl FnOnce() -> bool,
    offered: &OwnerKey,
    offered_saved: bool,
) -> bool {
    match own {
        None => true,
        Some(own) => offered_saved && own != offered && !own_saved(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_new_service_takes_the_key_chosen_before_installing() {
        let (chosen, shipped) = (OwnerKey::new(), OwnerKey::new());
        assert!(takes(None, || false, &shipped, false));
        assert!(takes(Some(&shipped), || false, &chosen, true));
        assert!(!takes(Some(&shipped), || false, &chosen, false));
        assert!(!takes(Some(&shipped), || true, &chosen, true));
        assert!(!takes(Some(&chosen), || false, &chosen, true));
    }

    #[test]
    fn a_key_survives_copy_and_paste_and_stays_out_of_logs() {
        let key = OwnerKey::new();
        let text = String::from(key.clone());
        assert_eq!(OwnerKey::try_from(format!(" {text}\r\n")).unwrap(), key);
        assert!(OwnerKey::try_from(text[..20].to_owned()).is_err());
        assert!(OwnerKey::try_from(String::new()).is_err());
        assert!(!format!("{:?}", Request::SetKey(key)).contains(&text));
    }
}
