#!/usr/bin/env python3
"""Apply the small Padavan-specific patch to the pinned tg-ws-proxy-rs source."""
from pathlib import Path
import sys

root = Path(sys.argv[1])

def replace_once(path: str, old: str, new: str) -> None:
    file = root / path
    text = file.read_text()
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"patch mismatch in {path}: expected one anchor, found {count}")
    file.write_text(text.replace(old, new, 1))

replace_once(
    "Cargo.toml",
    "opt-level = 3\nlto = true\ncodegen-units = 1\nstrip = true\n",
    """opt-level = "s"
lto = true
codegen-units = 1
strip = true
panic = "abort"

# Keep the cryptographic and async hot paths fully optimized; size-optimize
# the CLI, parsing, and non-critical glue for the constrained router flash.
[profile.release.package.aes]
opt-level = 3
[profile.release.package.ctr]
opt-level = 3
[profile.release.package.cipher]
opt-level = 3
[profile.release.package.sha2]
opt-level = 3
[profile.release.package.hmac]
opt-level = 3
[profile.release.package.ring]
opt-level = 3
[profile.release.package.tokio]
opt-level = 3
[profile.release.package.rustls]
opt-level = 3
[profile.release.package.tokio-rustls]
opt-level = 3
[profile.release.package.tokio-tungstenite]
opt-level = 3
[profile.release.package.tungstenite]
opt-level = 3
[profile.release.package.h2]
opt-level = 3
[profile.release.package.bytes]
opt-level = 3
""",
)

replace_once(
    "src/config.rs",
    "    pub transparent: bool,\n",
    """    pub transparent: bool,

    /// Do not install nftables or policy routes; the embedding firmware owns them.
    #[arg(long, env = "TG_TRANSPARENT_EXTERNAL_FIREWALL")]
    pub transparent_external_firewall: bool,
""",
)

replace_once(
    "src/server.rs",
    "    let transparent = if config.interception_port().is_some() {\n",
    """    // Padavan has iptables/iproute2 but no nftables. In external-firewall
    // mode the firmware installs TPROXY and policy routing itself.
    let transparent = if config.interception_port().is_some()
        && !config.transparent_external_firewall
    {
""",
)

test_file = root / "tests/config.rs"
test_text = test_file.read_text()
test = """
#[test]
fn transparent_external_firewall_is_opt_in() {
    let base = Config::try_parse_from(["tg-ws-proxy"]).unwrap();
    assert!(!base.transparent_external_firewall);

    let cfg = Config::try_parse_from([
        "tg-ws-proxy",
        "--transparent",
        "--port",
        "15000",
        "--transparent-external-firewall",
        "--outbound-mark",
        "0x02000000",
    ])
    .unwrap();
    assert!(cfg.transparent);
    assert!(cfg.transparent_external_firewall);
    assert_eq!(cfg.interception_port(), Some(15000));
    assert_eq!(cfg.outbound_mark, Some(0x02000000));
}
"""
if "fn transparent_external_firewall_is_opt_in()" not in test_text:
    test_file.write_text(test_text.rstrip() + "\n" + test)

pin_test = """
#[test]
fn telegram_tunnel_pins_cfproxy_for_normal_and_media_without_tcp() {
    let cfg = Config::try_parse_from([
        "tg-ws-proxy",
        "--transparent",
        "--port",
        "15000",
        "--default-domains",
        "--pinned-upstream",
        "cfproxy",
        "--pinned-media-upstream",
        "cfproxy",
        "--outbound-mark",
        "0x02000000",
        "--no-outbound-proxy",
    ])
    .unwrap();

    let expected = [UpstreamTier::Cfproxy];
    assert_eq!(cfg.forced_upstreams(false), Some(expected.as_slice()));
    assert_eq!(cfg.forced_upstreams(true), Some(expected.as_slice()));
    assert!(!cfg.forced_upstreams(false).unwrap().contains(&UpstreamTier::Tcp));
    assert!(!cfg.forced_upstreams(true).unwrap().contains(&UpstreamTier::Tcp));
}
"""
test_text = test_file.read_text()
if "fn telegram_tunnel_pins_cfproxy_for_normal_and_media_without_tcp()" not in test_text:
    test_file.write_text(test_text.rstrip() + "\n" + pin_test)


# Keep the interactive connectivity check bounded on low-power routers.
# The continuous health monitor still scans the complete domain set; only the
# one-shot CLI check samples two fetched domains per Telegram DC.
replace_once(
    "src/transparent/health.rs",
    "    let domain_count = config.cf_domains.len();",
    """    let domain_count = if check {
        config.cf_domains.len().min(2)
    } else {
        config.cf_domains.len()
    };""",
)

replace_once(
    "src/transparent/health.rs",
    "    while let Some((dc, probe, elapsed)) = jobs.next().await {",
    """    while let Some((dc, probe, elapsed)) = jobs.next().await {
        if check {
            print!(".");
            let _ = {
                use std::io::Write;
                std::io::stdout().flush()
            };
        }""",
)

replace_once(
    "src/transparent/health.rs",
    "pub(crate) async fn check(config: &Config, runtime: &Runtime) -> bool {\n    let survey = measure(config, runtime, Vec::new(), true).await;",
    """pub(crate) async fn check(config: &Config, runtime: &Runtime) -> bool {
    println!(
        "Checking up to {} Cloudflare domains per Telegram DC; one dot marks a completed probe:",
        config.cf_domains.len().min(2)
    );
    let survey = measure(config, runtime, Vec::new(), true).await;
    println!();""",
)

print("Applied Padavan external-firewall and bounded-check patches to tg-ws-proxy-rs.")
