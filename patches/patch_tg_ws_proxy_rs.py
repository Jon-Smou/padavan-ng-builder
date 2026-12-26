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

print("Applied Padavan external-firewall patch to tg-ws-proxy-rs.")
