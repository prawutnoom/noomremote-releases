//! Option keys shared across the app.
//!
//! The handful that `hbb_common` itself reads stay defined there and are
//! re-exported here, so callers always use this one path.

pub use hbb_common::config::keys::*;

pub const OPTION_ALLOW_CLOSE_OTHER_CONNECTIONS_ON_REMOTE_DESKTOP_WINDOW_CLOSE: &str =
    "allow-close-other-connections-on-remote-desktop-window-close";
pub const OPTION_TEXTURE_RENDER: &str = "use-texture-render";
pub const OPTION_ALLOW_D3D_RENDER: &str = "allow-d3d-render";
pub const OPTION_ENABLE_KEYBOARD: &str = "enable-keyboard";
pub const OPTION_ENABLE_CLIPBOARD: &str = "enable-clipboard";
pub const OPTION_ENABLE_FILE_TRANSFER: &str = "enable-file-transfer";
pub const OPTION_ENABLE_REMOTE_RESTART: &str = "enable-remote-restart";
pub const OPTION_ENABLE_BLOCK_INPUT: &str = "enable-block-input";
pub const OPTION_ENABLE_PERM_CHANGE_IN_ACCEPT_WINDOW: &str = "enable-perm-change-in-accept-window";
pub const OPTION_ALLOW_SCOPE_VIOLATION_CLOSE: &str = "allow-scope-violation-close";
pub const OPTION_ENABLE_HWCODEC: &str = "enable-hwcodec";
pub const OPTION_ENABLE_DIRECTX_CAPTURE: &str = "enable-directx-capture";
pub const OPTION_AV1_TEST: &str = "av1-test";
/// Maximum number of files allowed during a single file transfer request.
///
/// Key: `file-transfer-max-files`.
/// Unit: number of files (not bytes).
///
/// Behaviour:
/// - If set to a positive integer N, at most N files are allowed.
/// - If set to 0, a safe built-in default is used (see DEFAULT_MAX_VALIDATED_FILES).
/// - If unset, negative, or non-integer, no explicit limit is enforced for backward compatibility.
pub const OPTION_FILE_TRANSFER_MAX_FILES: &str = "file-transfer-max-files";
pub const OPTION_DISABLE_UDP: &str = "disable-udp";

// built-in options
pub const OPTION_HIDE_STOP_SERVICE: &str = "hide-stop-service";
pub const OPTION_HIDE_TOOLBAR_OS_PASSWORD: &str = "hide-toolbar-os-password";
pub const OPTION_ALLOW_COMMAND_LINE_SETTINGS_WHEN_SETTINGS_DISABLED: &str =
    "allow-command-line-settings-when-settings-disabled";

// Connection punch-through options
pub const OPTION_ENABLE_TCP_PUNCH: &str = "enable-tcp-punch";
pub const OPTION_ENABLE_UDP_PUNCH: &str = "enable-udp-punch";
pub const OPTION_ENABLE_IPV6_PUNCH: &str = "enable-ipv6-punch";
pub const OPTION_ENABLE_WEBRTC: &str = "enable-webrtc";
pub const OPTION_RELAY_FALLBACK_DELAY: &str = "relay-fallback-delay";
pub const OPTION_ALLOW_KCP_CC: &str = "allow-kcp-congestion-control";
pub const OPTION_HIDE_TRAY: &str = "hide-tray";
pub const OPTION_ENABLE_TAILSCALE_ACCESS: &str = "enable-tailscale-access";
pub const OPTION_ONE_WAY_CLIPBOARD_REDIRECTION: &str = "one-way-clipboard-redirection";
pub const OPTION_ONE_WAY_FILE_TRANSFER: &str = "one-way-file-transfer";

pub const OPTION_ALLOW_SYNC_CLIPBOARD_BETWEEN_SESSIONS: &str =
    "allow-sync-clipboard-between-sessions";
pub const OPTION_ALLOW_UNICODE_INPUT: &str = "allow-unicode-input";

// Server-side: keep host system awake during incoming sessions (Security setting)
pub const OPTION_KEEP_AWAKE_DURING_INCOMING_SESSIONS: &str = "keep-awake-during-incoming-sessions";

#[cfg(test)]
mod tests {
    /// The glob above and the constants below share one namespace, and Rust
    /// silently prefers the explicit item over a glob import. A key defined on
    /// both sides would therefore compile, with the client and the server
    /// disagreeing about its string value and nothing to signal it. Keep the
    /// two sets apart.
    #[test]
    fn key_names_do_not_collide_with_hbb_common() {
        fn names(src: &str) -> Vec<&str> {
            src.lines()
                .filter_map(|l| l.trim().strip_prefix("pub const "))
                .filter_map(|l| l.split(':').next())
                .map(str::trim)
                .filter(|n| n.starts_with("OPTION_") || n.starts_with("KEYS_"))
                .collect()
        }

        let here = names(include_str!("keys.rs"));
        let there = names(include_str!("../../../hbb_common/src/config.rs"));
        assert!(
            !here.is_empty() && !there.is_empty(),
            "key parsing found nothing"
        );

        let both: Vec<_> = here.iter().filter(|n| there.contains(n)).collect();
        assert!(
            both.is_empty(),
            "defined in both crates, so the local one shadows hbb_common's \
             with no diagnostic: {:?}",
            both
        );
    }
}
