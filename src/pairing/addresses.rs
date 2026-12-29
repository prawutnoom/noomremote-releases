//! The addresses at which computers reach each other without any server.

use crate::ui_interface::get_option;
use base::config::keys::OPTION_ENABLE_DIRECT_SERVER;
use hbb_common::config::option2bool;
use serde_derive::Serialize;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket};

/// Where the owner's other computers can connect to this one.
#[derive(Debug, Default, PartialEq, Serialize)]
pub struct Own {
    /// From anywhere, as long as both computers are in the same Tailscale network.
    pub tailscale: Vec<String>,
    /// From the same network.
    pub lan: Vec<String>,
}

pub fn own() -> Own {
    // The options of the host, which has its own profile when it is installed.
    if !option2bool(OPTION_ENABLE_DIRECT_SERVER, &get_option(OPTION_ENABLE_DIRECT_SERVER)) {
        return Own::default();
    }
    let port = get_option("direct-access-port").parse().ok().filter(|port| *port > 0);
    let interfaces = default_net::get_interfaces();
    let ips = interfaces.iter().flat_map(|interface| {
        interface.ipv4.iter().map(|net| (net.addr, interface.gateway.is_some()))
    });
    group(ips.chain(tailscale_ip().map(|ip| (ip, false))), port.unwrap_or(crate::DIRECT_PORT))
}

/// `default_net` leaves out adapters of the type Tailscale's has on Windows, so this asks which
/// address packets to Tailscale's own DNS server would come from. Nothing is sent.
fn tailscale_ip() -> Option<Ipv4Addr> {
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).ok()?;
    socket.connect((Ipv4Addr::new(100, 100, 100, 100), 53)).ok()?;
    match socket.local_addr().ok()?.ip() {
        IpAddr::V4(ip) if is_tailscale(ip) => Some(ip),
        _ => None,
    }
}

/// The computers of the same Tailscale network that are on. Broadcasts do not get there, so each of
/// them has to be asked by itself.
#[cfg(windows)]
pub fn on_tailscale() -> Vec<Ipv4Addr> {
    use std::os::windows::process::CommandExt;

    let Some(programs) = std::env::var_os("ProgramFiles") else {
        return Vec::new();
    };
    let status = std::process::Command::new(
        std::path::Path::new(&programs).join(r"Tailscale\tailscale.exe"),
    )
    .args(["status", "--json"])
    .creation_flags(winapi::um::winbase::CREATE_NO_WINDOW)
    .output();
    // Without Tailscale there is no such program.
    status.map(|status| online(&status.stdout)).unwrap_or_default()
}

#[cfg(target_os = "macos")]
pub fn on_tailscale() -> Vec<Ipv4Addr> {
    let status = std::process::Command::new("/Applications/Tailscale.app/Contents/MacOS/Tailscale")
        .args(["status", "--json"])
        // It is the same program as the one with the window.
        .env("TAILSCALE_BE_CLI", "1")
        .output();
    // Without Tailscale there is no such program.
    status.map(|status| online(&status.stdout)).unwrap_or_default()
}

/// Reads the answer of `tailscale status --json`.
fn online(status: &[u8]) -> Vec<Ipv4Addr> {
    let status: serde_json::Value = serde_json::from_slice(status).unwrap_or_default();
    let peers = status["Peer"].as_object().into_iter().flat_map(|peers| peers.values());
    peers
        .filter(|peer| peer["Online"] == true)
        .filter_map(|peer| peer["TailscaleIPs"].as_array())
        .flatten()
        .filter_map(|ip| ip.as_str()?.parse().ok())
        .collect()
}

/// `ips` come with whether their network has a gateway. Those of virtual machines have none, and no
/// other computer is there.
fn group(ips: impl Iterator<Item = (Ipv4Addr, bool)>, port: i32) -> Own {
    let mut own = Own::default();
    for (ip, has_gateway) in ips {
        let group = if is_tailscale(ip) {
            &mut own.tailscale
        } else if ip.is_private() && has_gateway {
            &mut own.lan
        } else {
            continue;
        };
        let address =
            if port == crate::DIRECT_PORT { ip.to_string() } else { format!("{ip}:{port}") };
        if !group.contains(&address) {
            group.push(address);
        }
    }
    own
}

/// 100.64.0.0/10, from which Tailscale gives every computer its address.
pub(super) fn is_tailscale(ip: Ipv4Addr) -> bool {
    let [first, second, ..] = ip.octets();
    first == 100 && second & 0b1100_0000 == 64
}

/// Whether `address` only leads anywhere on the network it was seen on. Names may lead further.
pub fn is_lan(address: &str) -> bool {
    let ip = address.parse::<SocketAddr>().map(|a| a.ip()).or_else(|_| address.parse());
    match ip {
        Ok(IpAddr::V4(ip)) => ip.is_private() || ip.is_link_local() || ip.is_loopback(),
        Ok(IpAddr::V6(ip)) => ip.is_loopback() || ip.segments()[0] & 0xffc0 == 0xfe80,
        Err(_) => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn own_addresses_are_grouped_by_where_they_work_from() {
        let ips = [
            ("192.168.1.20", true),
            ("100.64.0.1", false),
            ("100.127.255.254", false),
            // Not Tailscale's: 100.64.0.0/10 ends before it, and starts after it.
            ("100.128.0.1", true),
            ("100.63.0.1", true),
            // WSL and Hyper-V, no DHCP server, this computer itself, a public one
            ("172.28.224.1", false),
            ("169.254.1.2", true),
            ("127.0.0.1", true),
            ("8.8.8.8", true),
            ("172.16.3.4", true),
            ("10.1.2.3", true),
        ]
        .map(|(ip, gateway)| (ip.parse().unwrap(), gateway));
        let own = group(ips.into_iter(), crate::DIRECT_PORT);
        assert_eq!(own.tailscale, ["100.64.0.1", "100.127.255.254"]);
        assert_eq!(own.lan, ["192.168.1.20", "172.16.3.4", "10.1.2.3"]);
        assert_eq!(group(ips.into_iter(), 4000).tailscale[0], "100.64.0.1:4000");
    }

    #[test]
    fn computers_of_the_tailscale_network_are_asked_while_they_are_on() {
        let status = br#"{"Self": {"Online": true, "TailscaleIPs": ["100.64.0.1"]}, "Peer": {
            "a": {"Online": true, "TailscaleIPs": ["100.64.0.2", "fd7a:115c:a1e0::2"]},
            "b": {"Online": false, "TailscaleIPs": ["100.64.0.3"]},
            "c": {"Online": true, "TailscaleIPs": null}}}"#;
        assert_eq!(online(status), [Ipv4Addr::new(100, 64, 0, 2)]);
        assert!(online(br#"{"Peer": null}"#).is_empty());
        assert!(online(b"").is_empty());
    }

    #[test]
    fn only_addresses_of_one_network_are_lan() {
        for address in ["192.168.1.5", "192.168.1.5:4000", "10.0.0.1", "172.16.0.1", "fe80::1", "127.0.0.1:1"] {
            assert!(is_lan(address), "{address}");
        }
        for address in ["100.101.102.103", "100.101.102.103:4000", "fd7a:115c:a1e0::1", "laptop", "laptop.tail1234.ts.net:21128"] {
            assert!(!is_lan(address), "{address}");
        }
    }
}
