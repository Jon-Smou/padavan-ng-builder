#!/usr/bin/env python3
"""Verify Padavan's static interception sets exactly match the pinned Rust source."""
from ipaddress import ip_address, ip_network, IPv4Address, IPv6Address, IPv4Network, IPv6Network
from pathlib import Path
import re
import sys

if len(sys.argv) != 3:
    raise SystemExit("usage: verify_tg_proxy_networks.py TG_SOURCE PADAVAN_ADAPTER")

root = Path(sys.argv[1])
adapter = Path(sys.argv[2]).read_text()
source = (root / "src/inbound/socks.rs").read_text()

def source_block(name: str) -> str:
    match = re.search(
        rf"pub\(crate\) const {name}:.*?= &\[(.*?)\];",
        source,
        re.S,
    )
    if not match:
        raise SystemExit(f"cannot find {name} in pinned Rust source")
    return match.group(1)

dc = source_block("DC_IPS")
ranges = source_block("TELEGRAM_RANGES")

rust_v4_exact = {
    str(IPv4Address((int(a) << 24) | (int(b) << 16) | (int(c) << 8) | int(d)))
    for a, b, c, d in re.findall(r"v4\((\d+),\s*(\d+),\s*(\d+),\s*(\d+)\)", dc)
}
rust_v6_exact = set()
for values in re.findall(r"Ipv6Addr::new\(([^)]*)\)", dc):
    parts = [int(part.strip(), 0) for part in values.split(",")]
    rust_v6_exact.add(str(IPv6Address(int.from_bytes(
        b"".join(part.to_bytes(2, "big") for part in parts), "big"
    ))))

rust_v4_ranges = set()
for a, b, c, d, prefix in re.findall(
    r"v4\((\d+),\s*(\d+),\s*(\d+),\s*(\d+)\),\s*(\d+)",
    ranges,
):
    rust_v4_ranges.add(str(IPv4Network((IPv4Address((int(a) << 24) | (int(b) << 16) | (int(c) << 8) | int(d)), int(prefix)), strict=False)))

rust_v6_ranges = set()
for a, b, c, prefix in re.findall(
    r"v6\(((?:0x[0-9a-fA-F]+|\d+)),\s*((?:0x[0-9a-fA-F]+|\d+)),\s*((?:0x[0-9a-fA-F]+|\d+))\),\s*(\d+)",
    ranges,
):
    addr = IPv6Address((int(a, 0) << 112) | (int(b, 0) << 96) | (int(c, 0) << 80))
    rust_v6_ranges.add(str(IPv6Network((addr, int(prefix)), strict=False)))

variables = dict(re.findall(r'^(V[46]_(?:NETS|EXACT))="([^"]*)"$', adapter, re.M))
required = {"V4_NETS", "V6_NETS", "V4_EXACT", "V6_EXACT"}
if not required.issubset(variables):
    raise SystemExit("Padavan adapter is missing one or more Telegram network lists")

pad_v4_ranges = {str(ip_network(x, strict=False)) for x in variables["V4_NETS"].split()}
pad_v6_ranges = {str(ip_network(x, strict=False)) for x in variables["V6_NETS"].split()}
pad_v4_exact = {str(ip_address(x)) for x in variables["V4_EXACT"].split()}
pad_v6_exact = {str(ip_address(x)) for x in variables["V6_EXACT"].split()}

pairs = [
    ("IPv4 ranges", rust_v4_ranges, pad_v4_ranges),
    ("IPv6 ranges", rust_v6_ranges, pad_v6_ranges),
    ("IPv4 exact DCs", rust_v4_exact, pad_v4_exact),
    ("IPv6 exact DCs", rust_v6_exact, pad_v6_exact),
]
failed = False
for label, expected, actual in pairs:
    if expected != actual:
        failed = True
        print(f"{label} mismatch:")
        print("  missing from adapter:", sorted(expected - actual))
        print("  extra in adapter:", sorted(actual - expected))
if failed:
    raise SystemExit(1)

print("Telegram CIDRs and exact DC addresses match tg-ws-proxy-rs v2.9.1.")
