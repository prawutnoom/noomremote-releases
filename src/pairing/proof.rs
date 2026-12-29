//! What two computers prove to each other, always bound to the one encrypted session they share.
//!
//! The host's half of the key exchange carries a proof that it holds the owner key, so a controller
//! knows that before it says anything. The controller then proves the same over the session's
//! binding, which only the two ends of that exchange can compute, so its proof is worthless in any
//! other session.

use super::owner::OwnerKey;
use hbb_common::{
    sodiumoxide::crypto::{hash::sha256, secretbox, sign::PublicKey},
    tcp::KxTranscript,
};

type Digest = [u8; sha256::DIGESTBYTES];

/// A secret both ends of one session derive from its key exchange, and nobody else can.
#[derive(Clone, PartialEq, Eq)]
pub struct SessionBinding(Digest);

impl std::fmt::Debug for SessionBinding {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("SessionBinding")
    }
}

fn digest(label: &str, parts: &[&[u8]]) -> Digest {
    let mut state = sha256::State::new();
    // Length-prefixed so adjacent fields cannot alias.
    for part in std::iter::once(&label.as_bytes()).chain(parts) {
        state.update(&(part.len() as u64).to_le_bytes());
        state.update(part);
    }
    state.finalize().0
}

impl SessionBinding {
    pub fn new(key: &secretbox::Key, transcript: &KxTranscript, host: &PublicKey) -> Self {
        Self(digest(
            "noom-remote session 1",
            &[
                &key.0,
                transcript.initiator_pk,
                transcript.responder_pk,
                &transcript.advertised.to_le_bytes(),
                &transcript.picked.to_le_bytes(),
                &host.0,
            ],
        ))
    }

    /// What the controller with this identity sends to be let in.
    pub fn login_proof(&self, owner: &OwnerKey, controller: &PublicKey) -> Vec<u8> {
        owner.tag(&self.login(&controller.0))
    }

    /// The identity a controller proved for this session, if it holds the owner key.
    pub fn check_login(&self, owner: &OwnerKey, identity: &[u8], proof: &[u8]) -> Option<PublicKey> {
        if !owner.made(proof, &self.login(identity)) {
            return None;
        }
        PublicKey::from_slice(identity)
    }

    fn login(&self, identity: &[u8]) -> Digest {
        digest("noom-remote login 2", &[&self.0, identity])
    }
}

/// What a host sends along with `signed`, its half of the key exchange signed by `host`. That half
/// is new for every session, and so is the proof.
pub fn host_proof(owner: &OwnerKey, host: &PublicKey, signed: &[u8]) -> Vec<u8> {
    owner.tag(&digest("noom-remote host 1", &[&host.0, signed]))
}

pub fn check_host(owner: &OwnerKey, host: &PublicKey, signed: &[u8], proof: &[u8]) -> bool {
    owner.made(proof, &digest("noom-remote host 1", &[&host.0, signed]))
}

#[cfg(test)]
mod tests {
    use super::*;
    use hbb_common::sodiumoxide::crypto::sign;

    fn binding(key: u8, host: &PublicKey) -> SessionBinding {
        SessionBinding::new(
            &secretbox::Key([key; 32]),
            &KxTranscript {
                initiator_pk: &[1; 32],
                responder_pk: &[2; 32],
                advertised: 1,
                picked: 1,
            },
            host,
        )
    }

    #[test]
    fn a_login_is_good_for_its_own_session_and_owner_only() {
        let owner = OwnerKey::new();
        let (host, _) = sign::gen_keypair();
        let (controller, _) = sign::gen_keypair();
        let session = binding(3, &host);
        let proof = session.login_proof(&owner, &controller);
        assert_eq!(session.check_login(&owner, &controller.0, &proof), Some(controller));
        assert!(session.check_login(&OwnerKey::new(), &controller.0, &proof).is_none());
        assert!(session.check_login(&owner, &host.0, &proof).is_none());
        // The same controller, relayed into a session with another key or another host.
        assert!(binding(4, &host).check_login(&owner, &controller.0, &proof).is_none());
        let (other_host, _) = sign::gen_keypair();
        assert!(binding(3, &other_host).check_login(&owner, &controller.0, &proof).is_none());
        assert!(session.check_login(&owner, &controller.0, &[]).is_none());
    }

    #[test]
    fn a_host_proof_is_good_for_its_own_key_exchange_only() {
        let owner = OwnerKey::new();
        let (host, _) = sign::gen_keypair();
        let proof = host_proof(&owner, &host, b"half");
        assert!(check_host(&owner, &host, b"half", &proof));
        assert!(!check_host(&owner, &host, b"another half", &proof));
        assert!(!check_host(&owner, &sign::gen_keypair().0, b"half", &proof));
        assert!(!check_host(&OwnerKey::new(), &host, b"half", &proof));
        assert!(!check_host(&owner, &host, b"half", &[]));
    }
}
