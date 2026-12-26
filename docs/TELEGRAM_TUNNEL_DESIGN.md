# Archer C5 v4 Telegram-only transparent tunnel — design checkpoint

Status: implementation branch only. No firmware build or router flash has been run.

## Protected baseline and scope

- Padavan base: `Jon-Smou/padavan-ng@b5fc54d1f9fbdd63a297136aaf3dd8a4c3caf133` (Archer C5 v4 Build #90 source).
- Builder base: `Jon-Smou/padavan-ng-builder@387f52fa36ad19813b48452733b0f6e034b87ec0`.
- Work is isolated in `experiment/archer-c5-v4-tg-rust` in both repositories.
- The reference branches/builds and Archer auto-firmware automation are out of scope and must remain untouched.

## Traffic policy

1. Only TCP flows whose destination is in the pinned Telegram DC address ranges are candidates for interception.
2. The Rust transparent inbound parser must recognize a supported MTProto transport before a tunnel upstream is selected.
3. Both normal and media traffic are pinned explicitly to `cfproxy` only. Do not include `tcp`, `ws`, `cfworker`, or any other tier in the pins unless separately reviewed and tested.
4. If the transport is malformed/unsupported, DC mapping is unknown, or every configured tunnel upstream fails, close the connection. Never relay it directly to the original Telegram IP.
5. Non-Telegram destinations are never redirected to the Rust listener. DNS (53/853) is not intercepted by the tunnel.
6. This is a TCP MTProto tunnel, not a general Telegram VPN. UDP voice/video-call traffic is not handled by this proxy and remains direct unless separately designed.

The upstream parser currently recognizes Abridged, Intermediate, and Padded Intermediate framing. Full, HTTP/HTTPS, and FakeTLS inbound framing are not supported by this transparent parser. Compatibility must be tested with actual Telegram Desktop, Android, and iOS clients before claiming broad support.

The IP-and-protocol test is practical filtering, not cryptographic proof of the originating application: a custom client deliberately emulating MTProto can look like Telegram.

## Rust upstream and external firewall mode

Pinned upstream source:
- Repository: `valnesfjord/tg-ws-proxy-rs`
- Tag: `v2.9.1`
- Commit: `fb764f716504a876b72adb38abd7bacbc117c590`
- Target: `mipsel-unknown-linux-musl`, statically linked using the upstream MIPS build procedure.

Padavan has iptables/ip6tables and legacy iproute2, not nftables. The existing builder contains `patches/patch_tg_ws_proxy_rs.py`, which adds an opt-in `--transparent-external-firewall` switch so the Rust process binds its transparent listener but does not install its own nftables firewall. This patch is currently not called by `pre-build.sh`; integration must wire it in and test the exact upstream source anchor.

The proxy must start with:
- `--transparent` and a dedicated local listener port;
- `--transparent-external-firewall`;
- `--default-domains`;
- `--pinned-upstream cfproxy`;
- `--pinned-media-upstream cfproxy`.

The default-domain fetch has a built-in fallback list. Startup and all error paths must be tested to prove the pins do not permit direct TCP fallback. TLS certificate verification remains enabled; do not enable invalid-certificate, HTTP fallback, or fronting options.

## Padavan packet path

- Candidate LAN bridge is Padavan's `IFNAME_BR` (normally `br0`); confirm from the exact board/runtime before installing rules.
- Use dedicated ipset sets for Telegram IPv4 and IPv6 CIDRs, and separate iptables/ip6tables mangle chains.
- Use a dedicated packet-mark bit that does not overlap Zapret2's known `0x40000000` desync mark or `0x10000000` client mark. `0x20000000` is only a candidate until all mark users and multi-WAN paths are audited.
- TPROXY sends only TCP packets in the Telegram sets to the Rust listener. Policy routing sends only the dedicated mark to a local route via loopback.
- Explicitly deny access to the listener port from WAN on IPv4 and IPv6. The listener binds wildcard transparent sockets; firewall isolation is mandatory.
- Do not redirect DNS 53/853, router-originated traffic, DNAT traffic, or non-Telegram destinations.
- IPv6 must be intercepted with working ip6tables TPROXY and policy routing or blocked for Telegram DC destinations while the feature is enabled. No silent IPv6 bypass is acceptable.
- Zapret2 remains enabled. TPROXY chains and marks must be distinct; establish and test ordering so Telegram goes to the Rust tunnel and unrelated traffic keeps the existing Zapret2 path.

The Padavan firewall rebuild path in this source calls `restore_app_rules()`, then `/etc/storage/post_iptables_script.sh` (the current `SCRIPT_POST_FIREWALL` path), then `/opt/bin/update_iptables.sh update`, and subsequently attempts to unload unused mangle modules. Any Rust TPROXY rule installer must be idempotent and run after user/opt firewall scripts but before mangle-module cleanup. It must survive DHCP renewals, WAN reconnects, and repeated firewall rebuilds.

## Kernel and userspace requirements

Linux 3.4 kernel configuration shows:
- `NETFILTER_TPROXY` depends on `EXPERIMENTAL`, `IP_NF_MANGLE`, and `NETFILTER_ADVANCED`.
- `NETFILTER_XT_TARGET_TPROXY` depends on `NETFILTER_TPROXY` and `NETFILTER_XTABLES`.
- `NETFILTER_XT_MATCH_SOCKET` depends on `NETFILTER_TPROXY`.
- Padavan's iptables Makefile already has conditional build hooks for `libxt_TPROXY` and `libxt_socket`.

Enable only the required options; do not turn on unrelated experimental features. Verify the generated kernel config, modules, iptables extensions, and ip6tables extension in the built image.

Hardware NAT may bypass netfilter interception. The exact runtime `hw_nat_mode` is not established yet. The code recalculates HW-NAT allowance in `reload_nat_modules()`; a robust integration must disable offload while the tunnel is enabled and prevent WAN reconnect logic from re-enabling it, then restore the user's original setting when disabled. Do not assume one-time module removal is sufficient.

## Space and memory gate

Build #90 image: 6,029,316 bytes.
Firmware partition: 7,864,320 bytes.
Raw image headroom: 1,835,004 bytes.

The upstream normal MIPS binary is too large for this headroom. UPX 4.2.4 compression is a candidate, not an accepted solution. Measure the actual uncompressed and compressed binary, test that the compressed binary runs on Linux 3.4, and measure peak RAM/CPU on the router. Do not use UPX 5.x because its newer stub may require kernel features unavailable on Linux 3.4.

Do not remove DoH/DoT yet. The Build #90 config includes Stubby and DoH; retain them until the real binary, kernel modules, and scripts are measured. Remove them only if the final image cannot fit with a safe margin and after an explicit decision.

The Build #90 source tree currently has no separate legacy TG WS Proxy package to remove; do not delete unrelated services to create imaginary space.

## Required regression and device tests

### Parser and routing
- Valid Abridged, Intermediate, and Padded Intermediate Telegram sessions.
- Normal and media DCs.
- Known and newly observed Telegram DC IPs within the maintained CIDRs.
- Unknown DC, unknown IP, malformed header, HTTP/TLS, Full, FakeTLS, and unsupported transport all close.
- With all CF tunnel upstreams unavailable, every Telegram TCP connection closes; packet capture confirms no direct connection to the original Telegram DC.
- Non-Telegram TCP destinations are never sent to the listener.
- UDP and ordinary web traffic remain direct.

### Firewall and lifecycle
- IPv4 and IPv6 TPROXY, routing rules, listener isolation from WAN.
- LAN clients cannot use the listener as an unrestricted general proxy.
- Repeated firewall rebuilds, DHCP renewals, WAN reconnects, service enable/disable, and reboot.
- Zapret2 enabled concurrently; no mark collision, duplicate rules, or regressions.
- Hardware NAT off while enabled and restored when disabled.
- Wired WAN and Huawei 827F 4G modem; USB remains available and is not used for storage.

### Acceptance gate
No firmware is considered ready until:
- kernel/modules/userspace extensions are present;
- binary is static and executes on the router;
- memory/flash margins are measured;
- Telegram Desktop, Android, and iOS are tested;
- normal web, DNS, games, other messengers, wired WAN, and 4G are tested;
- fail-closed and WAN-isolation tests pass.
