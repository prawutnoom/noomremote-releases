//! Access without an owner key, for connections that run through Tailscale.
//!
//! Tailscale has already authenticated both computers by their WireGuard keys, and the policy of
//! the network decides who gets through to this one's port. What is left to find out is who that
//! is, and only the Tailscale service on this computer is asked: an address or a name proves
//! nothing. Computers that belong to another network and were merely shared stay outside, as does
//! everyone Tailscale does not know.

use super::addresses;
use base::config::keys::OPTION_ENABLE_TAILSCALE_ACCESS;
use hbb_common::{
    anyhow::anyhow,
    bail,
    config::{option2bool, Config},
    timeout,
    tokio::{self, net::lookup_host},
    try_into_v4, ResultType,
};
use serde_derive::Serialize;
use serde_json::Value;
use std::{
    net::{IpAddr, SocketAddr},
    process::Command,
};

/// Text for the user when Tailscale does not vouch for the other computer.
pub const UNCONFIRMED: &str = "Identity mismatch: Tailscale could not confirm the other computer";
/// The same for a connection that does not run through Tailscale, and no owner key to go by.
const OUTSIDE: &str = "outside-tailscale-tip";

const WAIT_MS: u64 = 5_000;

/// The two ends of a connection as the system reports them. Only for one this computer opened or
/// accepted itself: what a rendezvous server says about the other end is not evidence.
#[derive(Clone, Copy, Debug)]
pub struct Link {
    pub own: SocketAddr,
    pub other: SocketAddr,
}

/// A computer of the same Tailscale network.
#[derive(Debug, PartialEq)]
pub struct Node {
    /// Given by Tailscale, and never to another computer.
    pub id: String,
    pub name: String,
}

pub fn enabled() -> bool {
    option2bool(
        OPTION_ENABLE_TAILSCALE_ACCESS,
        &Config::get_option(OPTION_ENABLE_TAILSCALE_ACCESS),
    )
}

/// Where `host` is on Tailscale. `None` when it is elsewhere, or a proxy would be in between.
pub async fn address_of(host: &str) -> Option<SocketAddr> {
    if !enabled() || Config::is_proxy() {
        return None;
    }
    lookup_host(host).await.ok()?.find(|address| is_tailscale(address.ip()))
}

/// Whether the connection runs through Tailscale, which then has to vouch for the other end.
pub fn covers(link: &Link) -> bool {
    [link.own, link.other].iter().all(|end| is_tailscale(try_into_v4(*end).ip()))
}

/// Who is at the other end. An error, with a text for the user, unless Tailscale confirms that it
/// is another computer of this network.
pub async fn identify(link: Option<&Link>) -> ResultType<Node> {
    let Some(link) = link.filter(|link| covers(link)) else {
        bail!(OUTSIDE);
    };
    let (own, other) = (try_into_v4(link.own), try_into_v4(link.other));
    let node = match tokio::try_join!(whois(own), whois(other)) {
        Ok((own_node, other_node)) => judge((&own_node, own.ip()), (&other_node, other.ip())),
        Err(err) => Err(err),
    };
    node.map_err(|err| {
        hbb_common::throttled_log!(
            std::time::Duration::from_secs(10),
            warn,
            "Not trusted over Tailscale, {}: {err:#}",
            other.ip()
        );
        anyhow!(UNCONFIRMED)
    })
}

/// What Tailscale's own service knows about the computer behind an address.
async fn whois(address: SocketAddr) -> ResultType<Value> {
    let Some(mut command) = program() else {
        bail!("Tailscale is not installed");
    };
    command.args(["whois", "--json"]).arg(address.to_string());
    let output = tokio::process::Command::from(command).kill_on_drop(true).output();
    let output = timeout(WAIT_MS, output).await??;
    if !output.status.success() {
        bail!("{}", String::from_utf8_lossy(&output.stderr).trim());
    }
    Ok(serde_json::from_slice::<Value>(&output.stdout)?["Node"].take())
}

/// Each computer comes with the address it was seen at.
fn judge((own, own_ip): (&Value, IpAddr), (other, other_ip): (&Value, IpAddr)) -> ResultType<Node> {
    if !has_address(own, own_ip) || !has_address(other, other_ip) {
        bail!("the address belongs to another computer");
    }
    let id = other["StableID"].as_str().unwrap_or_default();
    if id.is_empty() || own["StableID"] == id {
        // Every program and account on this computer could connect like that.
        bail!("it is this computer itself");
    }
    let (name, network) = full_name(other).ok_or_else(|| anyhow!("it has no name"))?;
    if full_name(own).map(|(_, network)| network) != Some(network) {
        bail!("it belongs to another network");
    }
    let shared = &other["Hostinfo"]["ShareeNode"];
    for flag in [&other["Sharer"], shared, &other["IsWireGuardOnly"], &other["IsJailed"], &other["Expired"]] {
        if !matches!(flag, Value::Null | Value::Bool(false)) {
            bail!("it is shared from another network, or not a full member of this one");
        }
    }
    Ok(Node { id: id.to_owned(), name: super::clean(name) })
}

fn has_address(node: &Value, ip: IpAddr) -> bool {
    let addresses = node["Addresses"].as_array().into_iter().flatten();
    addresses
        .filter_map(|address| address.as_str()?.split('/').next()?.parse::<IpAddr>().ok())
        .any(|address| address == ip)
}

/// `laptop.tail1234.ts.net.` as the computer and its network.
fn full_name(node: &Value) -> Option<(&str, &str)> {
    let (name, network) = node["Name"].as_str()?.trim_end_matches('.').split_once('.')?;
    (!name.is_empty() && !network.is_empty()).then_some((name, network))
}

/// 100.64.0.0/10 and fd7a:115c:a1e0::/48, from which Tailscale gives every computer its addresses.
fn is_tailscale(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(ip) => addresses::is_tailscale(ip),
        IpAddr::V6(ip) => ip.segments()[..3] == [0xfd7a, 0x115c, 0xa1e0],
    }
}

#[cfg(windows)]
fn program() -> Option<Command> {
    use std::os::windows::process::CommandExt;

    let programs = std::env::var_os("ProgramFiles")?;
    let mut command =
        Command::new(std::path::Path::new(&programs).join(r"Tailscale\tailscale.exe"));
    command.creation_flags(winapi::um::winbase::CREATE_NO_WINDOW);
    Some(command)
}

#[cfg(target_os = "macos")]
fn program() -> Option<Command> {
    let mut command = Command::new("/Applications/Tailscale.app/Contents/MacOS/Tailscale");
    // It is the same program as the one with the window.
    command.env("TAILSCALE_BE_CLI", "1");
    Some(command)
}

/// What the settings show.
#[derive(Debug, Default, PartialEq, Serialize)]
pub struct State {
    pub online: bool,
    /// To type on another computer.
    pub address: Option<String>,
}

pub fn state() -> State {
    let status = program().and_then(|mut command| {
        // Without Tailscale there is no such program.
        command.args(["status", "--json", "--peers=false"]).output().ok()
    });
    let address = addresses::own().tailscale.into_iter().next();
    State {
        online: address.is_some() && status.is_some_and(|status| is_online(&status.stdout)),
        address,
    }
}

fn is_online(status: &[u8]) -> bool {
    let status: Value = serde_json::from_slice(status).unwrap_or_default();
    status["BackendState"] == "Running" && status["Self"]["Online"] == true
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn node(id: &str, name: &str, ip: &str) -> Value {
        json!({ "StableID": id, "Name": name, "Addresses": [format!("{ip}/32"), "fd7a:115c:a1e0::1/128"] })
    }

    #[test]
    fn only_other_computers_of_the_same_network_are_let_in() {
        let ip = |text: &str| text.parse::<IpAddr>().unwrap();
        let own = node("n1", "desk.tail1.ts.net.", "100.64.0.1");
        let asks = |other: &Value, at: &str| judge((&own, ip("100.64.0.1")), (other, ip(at)));

        let laptop = node("n2", "laptop.tail1.ts.net.", "100.64.0.2");
        let known = Node { id: "n2".to_owned(), name: "laptop".to_owned() };
        assert_eq!(asks(&laptop, "100.64.0.2").unwrap(), known);

        // The right computer at an address it does not have, and the other way round.
        assert!(asks(&laptop, "100.64.0.3").is_err());
        assert!(judge((&own, ip("100.64.0.9")), (&laptop, ip("100.64.0.2"))).is_err());
        assert!(asks(&own, "100.64.0.1").is_err());
        assert!(asks(&Value::Null, "100.64.0.2").is_err());
        for network in ["laptop.tail2.ts.net.", "laptop.nottail1.ts.net.", "laptop", ""] {
            assert!(asks(&node("n2", network, "100.64.0.2"), "100.64.0.2").is_err(), "{network}");
        }
        for (flag, value) in [
            ("Sharer", json!(7)),
            ("Hostinfo", json!({ "ShareeNode": true })),
            ("IsWireGuardOnly", json!(true)),
            ("IsJailed", json!(true)),
            ("Expired", json!(true)),
        ] {
            let mut other = laptop.clone();
            other[flag] = value;
            assert!(asks(&other, "100.64.0.2").is_err(), "{flag}");
        }
    }

    #[tokio::test]
    async fn a_connection_outside_tailscale_is_never_trusted() {
        let at = |text: &str| text.parse::<SocketAddr>().unwrap();
        for (own, other) in [
            ("127.0.0.1:21128", "127.0.0.1:5000"),
            ("192.168.1.2:21128", "192.168.1.3:5000"),
            // An address of Tailscale's that did not come in through Tailscale.
            ("192.168.1.2:21128", "100.64.0.2:5000"),
            ("100.64.0.1:21128", "192.168.1.3:5000"),
        ] {
            let link = Link { own: at(own), other: at(other) };
            let refused = identify(Some(&link)).await.unwrap_err();
            assert_eq!(refused.to_string(), OUTSIDE);
        }
        assert!(identify(None).await.is_err());
    }
}
