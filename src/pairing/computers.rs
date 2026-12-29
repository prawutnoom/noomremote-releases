//! The computers this one may control: "My Computers". Kept in the profile of the owner's account.

use super::{addresses::is_lan, clean, encode, Identity};
use base::message_proto::PeerInfo;
use hbb_common::{bail, get_time, ResultType};
use serde_derive::{Deserialize, Serialize};
use std::sync::Mutex;

/// Addresses found by discovery change with the network, so only the latest few are worth trying.
const MAX_FOUND_ADDRESSES: usize = 3;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Computer {
    pub id: String,
    /// Its public key, in Base64, by which it is recognised when its ID has changed.
    pub identity: String,
    /// The owner's own name for it; empty shows `hostname`.
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub username: String,
    #[serde(default)]
    pub hostname: String,
    #[serde(default)]
    pub platform: String,
    /// The address the owner typed, if it was not an ID.
    #[serde(default)]
    pub address: String,
    /// Where it was last reached directly, newest first.
    #[serde(default)]
    pub found_at: Vec<String>,
    #[serde(default)]
    pub last_connected: i64,
}

impl Computer {
    pub fn addresses(&self) -> Vec<String> {
        let mut addresses = self.found_at.clone();
        if !self.address.is_empty() && !addresses.contains(&self.address) {
            addresses.push(self.address.clone());
        }
        addresses
    }

    fn shown_name(&self) -> &str {
        [&self.name, &self.hostname]
            .into_iter()
            .find(|name| !name.is_empty())
            .unwrap_or(&self.id)
    }

    fn is(&self, peer: &str) -> bool {
        self.id == peer || self.address == peer || self.found_at.iter().any(|a| a == peer)
    }

    /// `addresses` all work now, so the one used so far stays first if it is among them.
    fn found(&mut self, addresses: &[String]) {
        if !self.found_at.first().is_some_and(|first| addresses.contains(first)) {
            if let Some(address) = addresses.first() {
                self.found_at.retain(|a| a != address);
                self.found_at.insert(0, address.clone());
                self.found_at.truncate(MAX_FOUND_ADDRESSES);
            }
        }
        // Without an owner key it is the one of Tailscale that is needed, even at home.
        if let Some(far) = addresses.iter().find(|address| !is_lan(address)) {
            if !self.addresses().contains(far) {
                self.found_at.truncate(MAX_FOUND_ADDRESSES - 1);
                self.found_at.push(far.clone());
            }
        }
    }
}

#[derive(Default, Serialize, Deserialize)]
struct Saved {
    #[serde(default)]
    computers: Vec<Computer>,
}

lazy_static::lazy_static! {
    // The file is read again each time, since another window of this app may have changed it.
    static ref LOCK: Mutex<()> = Default::default();
}

fn with<T>(apply: impl FnOnce(&mut Vec<Computer>) -> ResultType<T>) -> ResultType<T> {
    let _lock = LOCK.lock().unwrap();
    let mut computers = super::load::<Saved>("_computers")?.computers;
    let before = computers.clone();
    let result = apply(&mut computers)?;
    if computers != before {
        super::store("_computers", &Saved { computers })?;
    }
    Ok(result)
}

fn change(id: &str, apply: impl FnOnce(&mut Computer)) -> ResultType<()> {
    with(|computers| match computers.iter_mut().find(|c| c.is(id)) {
        Some(computer) => {
            apply(computer);
            Ok(())
        }
        None => bail!("This computer is not in the list"),
    })
}

pub fn list() -> ResultType<Vec<Computer>> {
    with(|computers| Ok(computers.clone()))
}

/// The computer with this ID or address.
pub fn find(peer: &str) -> ResultType<Option<Computer>> {
    Ok(list()?.into_iter().find(|c| c.is(peer)))
}

/// What the owner calls the computer with this ID or address.
pub fn name(peer: &str) -> String {
    match find(peer) {
        Ok(Some(computer)) => computer.shown_name().to_owned(),
        _ => peer.to_owned(),
    }
}

pub fn rename(id: &str, name: &str) -> ResultType<()> {
    change(id, |computer| computer.name = name.trim().to_owned())
}

pub fn remove(id: &str) -> ResultType<()> {
    with(|computers| {
        computers.retain(|c| c.id != id);
        Ok(())
    })
}

/// Only a hint of where to look next time: whoever answers there still has to prove who it is.
pub fn found_at(id: &str, addresses: &[String]) -> ResultType<()> {
    change(id, |computer| computer.found(addresses))
}

/// Remembers a computer a session just began with, first in the list. One known before keeps the
/// name it was given.
pub fn connected(peer: &str, id: &str, identity: &Identity, info: &PeerInfo) -> ResultType<()> {
    with(|computers| {
        remember(computers, peer, id, encode(identity), info);
        Ok(())
    })
}

fn remember(computers: &mut Vec<Computer>, peer: &str, id: &str, identity: String, info: &PeerInfo) {
    let known = |c: &Computer| c.id == id || c.identity == identity;
    let mut computer = computers.iter().find(|c| known(c)).cloned().unwrap_or_default();
    computers.retain(|c| !known(c));
    if crate::common::is_direct_ip_access(peer) {
        // One that works from other networks as well is not given up for one that does not.
        if is_lan(peer) && !computer.address.is_empty() && !is_lan(&computer.address) {
            computer.found(&[peer.to_owned()]);
        } else {
            computer.address = peer.to_owned();
        }
    }
    computers.insert(
        0,
        Computer {
            id: id.to_owned(),
            identity,
            username: clean(&info.username),
            hostname: clean(&info.hostname),
            platform: clean(&info.platform),
            last_connected: get_time(),
            ..computer
        },
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_newest_addresses_are_tried_first_and_the_typed_one_is_kept() {
        let mut computer = Computer {
            address: "home.example:21128".to_owned(),
            ..Default::default()
        };
        for address in ["10.0.0.1:1", "10.0.0.2:1", "10.0.0.3:1", "10.0.0.4:1", "10.0.0.3:1"] {
            computer.found(&[address.to_owned()]);
        }
        // Reached through two adapters at once: nothing to change.
        computer.found(&["10.0.0.9:1".to_owned(), "10.0.0.3:1".to_owned()]);
        assert_eq!(
            computer.addresses(),
            ["10.0.0.3:1", "10.0.0.4:1", "10.0.0.2:1", "home.example:21128"]
        );
        assert!(computer.is("10.0.0.4:1") && computer.is("home.example:21128"));
        assert!(!computer.is("10.0.0.1:1"));
    }

    #[test]
    fn the_address_of_tailscale_is_kept_beside_the_one_at_home() {
        let mut computer = Computer::default();
        for home in ["10.0.0.1", "10.0.0.2", "10.0.0.3", "10.0.0.4"] {
            computer.found(&[home.to_owned(), "100.64.0.2".to_owned()]);
        }
        assert_eq!(computer.addresses(), ["10.0.0.4", "10.0.0.3", "100.64.0.2"]);
    }

    #[test]
    fn a_session_adds_the_computer_once_and_keeps_the_name_it_was_given() {
        let info = |hostname: &str| PeerInfo {
            username: "Noom".to_owned(),
            hostname: hostname.to_owned(),
            platform: "Windows".to_owned(),
            ..Default::default()
        };
        let mut computers = Vec::new();
        remember(&mut computers, "111", "111", "a".to_owned(), &info("DESK"));
        remember(&mut computers, "192.168.1.5", "222", "b".to_owned(), &info("LAPTOP"));
        assert_eq!([&computers[0].id, &computers[1].id], ["222", "111"]);
        assert_eq!((computers[0].username.as_str(), computers[0].hostname.as_str()), ("Noom", "LAPTOP"));

        computers[0].name = "Home".to_owned();
        // By its ID this time, which has changed since.
        remember(&mut computers, "333", "333", "b".to_owned(), &info("LAPTOP"));
        assert_eq!(computers.len(), 2);
        assert_eq!((computers[0].id.as_str(), computers[0].name.as_str()), ("333", "Home"));
        assert_eq!(computers[0].addresses(), ["192.168.1.5"]);

        // The address of Tailscale stays when the one at home is typed again.
        remember(&mut computers, "100.101.102.103", "333", "b".to_owned(), &info("LAPTOP"));
        remember(&mut computers, "192.168.1.5", "333", "b".to_owned(), &info("LAPTOP"));
        assert_eq!(computers[0].addresses(), ["192.168.1.5", "100.101.102.103"]);
    }
}
