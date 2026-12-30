#!/usr/bin/env bash
set -euo pipefail

PADAVAN_DIR="${PADAVAN_DIR:-padavan-ng}"
KCFG_LINK="$PADAVAN_DIR/trunk/configs/boards/ZYXEL/KN-4G3/kernel-3.4.x.config"
ZAPRET2_DIR="$PADAVAN_DIR/trunk/user/zapret/zapret2"
NFQWS2_PATCH="patches/001-tls-reasm-fastpath.patch"
PATCH_SCRIPT="patches/patch_tg_ws_proxy_rs.py"
NETWORK_VERIFY="patches/verify_tg_proxy_networks.py"
BUILD_CONFIG="configs.build/keenetic-4g3.config"

if [[ ! -f "$KCFG_LINK" ]]; then
    echo "ERROR: Keenetic 4G III (KN-4G3) kernel config not found: $KCFG_LINK"
    exit 1
fi
# Resolve symlink (ZYXEL/KN-4G3/kernel-3.4.x.config -> ../KN-OMNI/kernel-3.4.x.config)
# so sed -i edits the target without replacing the symlink.
KCFG="$(readlink -f "$KCFG_LINK")"

if ! grep -q '^CONFIG_NETFILTER_ADVANCED=y$' "$KCFG"; then
    echo "ERROR: NETFILTER_ADVANCED is not enabled; refusing an incomplete netfilter build."
    exit 1
fi

# NFQUEUE is required by NFQWS2.
sed -i \
    -e 's/^# CONFIG_NETFILTER_NETLINK_QUEUE is not set$/CONFIG_NETFILTER_NETLINK_QUEUE=m/' \
    -e 's/^# CONFIG_NETFILTER_XT_TARGET_NFQUEUE is not set$/CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m/' \
    "$KCFG"

for option in CONFIG_NETFILTER_NETLINK_QUEUE=m CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m; do
    grep -q "^$option$" "$KCFG" || {
        echo "ERROR: required NFQUEUE kernel option missing: $option"
        exit 1
    }
done

# Enable only the kernel pieces required for IPv4/IPv6 TPROXY. EXPERIMENTAL
# unlocks these legacy kernel options; it does not enable unrelated features.
set_kcfg() {
    local key="$1"
    local value="$2"
    if grep -q "^# $key is not set$" "$KCFG"; then
        sed -i "s|^# $key is not set$|$key=$value|" "$KCFG"
    elif grep -q "^$key=" "$KCFG"; then
        sed -i "s|^$key=.*$|$key=$value|" "$KCFG"
    else
        printf '%s=%s\n' "$key" "$value" >> "$KCFG"
    fi
}

set_kcfg CONFIG_EXPERIMENTAL y
set_kcfg CONFIG_NETFILTER_TPROXY m
set_kcfg CONFIG_NETFILTER_XT_TARGET_TPROXY m
set_kcfg CONFIG_NETFILTER_XT_TARGET_CONNMARK m
set_kcfg CONFIG_NETFILTER_XT_MATCH_CONNMARK m
set_kcfg CONFIG_IP_SET m
set_kcfg CONFIG_IP_SET_HASH_NET m
set_kcfg CONFIG_NETFILTER_XT_SET m
set_kcfg CONFIG_IP_NF_MANGLE m
set_kcfg CONFIG_IP6_NF_MANGLE m

for option in \
    CONFIG_EXPERIMENTAL=y \
    CONFIG_NETFILTER_ADVANCED=y \
    CONFIG_NETFILTER_XTABLES=y \
    CONFIG_IP_NF_IPTABLES=y \
    CONFIG_IP6_NF_IPTABLES=y \
    CONFIG_NETFILTER_TPROXY=m \
    CONFIG_NETFILTER_XT_TARGET_TPROXY=m \
    CONFIG_NETFILTER_XT_TARGET_CONNMARK=m \
    CONFIG_NETFILTER_XT_MATCH_CONNMARK=m \
    CONFIG_NETFILTER_NETLINK=m \
    CONFIG_IP_SET=m \
    CONFIG_IP_SET_HASH_NET=m \
    CONFIG_NETFILTER_XT_SET=m \
    CONFIG_NETFILTER_XT_MATCH_CONNTRACK=y \
    CONFIG_NETFILTER_XT_TARGET_MARK=m \
    CONFIG_NETFILTER_XT_MATCH_MARK=y \
    CONFIG_IP_NF_MANGLE=m \
    CONFIG_IP6_NF_MANGLE=m \
    CONFIG_IPV6=y \
    CONFIG_IP_MULTIPLE_TABLES=y \
    CONFIG_IPV6_MULTIPLE_TABLES=y; do
    grep -q "^$option$" "$KCFG" || {
        echo "ERROR: required TPROXY kernel option missing: $option"
        exit 1
    }
done

for option in \
    CONFIG_FIRMWARE_INCLUDE_TPROXY=y \
    CONFIG_FIRMWARE_INCLUDE_IPSET=y \
    CONFIG_FIRMWARE_INCLUDE_TG_WS_PROXY_RS=y \
    CONFIG_FIRMWARE_INCLUDE_ZAPRET2=y; do
    grep -q "^$option$" "$BUILD_CONFIG" || {
        echo "ERROR: required KN-4G3 build option missing: $option"
        exit 1
    }
done

# Guard the cross-component hooks that keep TPROXY, NFQWS2 and HNAT coherent.
TG_ADAPTER="$PADAVAN_DIR/trunk/user/tg-ws-proxy-rs/tg-ws-proxy-rs.sh"
ZAPRET_SCRIPT="$PADAVAN_DIR/trunk/user/zapret/zapret.sh"
FIREWALL_SOURCE="$PADAVAN_DIR/trunk/user/rc/firewall_ex.c"
NETWORK_SOURCE="$PADAVAN_DIR/trunk/user/rc/net.c"
SHUTDOWN_SOURCE="$PADAVAN_DIR/trunk/user/rc/rc.c"
WEBUI_SOURCE="$PADAVAN_DIR/trunk/user/www/n56u_ribbon_fixed/Advanced_Services_TgProxy.asp"
ZAPRET_WEBUI_SOURCE="$PADAVAN_DIR/trunk/user/www/n56u_ribbon_fixed/Advanced_Services_Zapret.asp"
STATE_WEBUI_SOURCE="$PADAVAN_DIR/trunk/user/www/n56u_ribbon_fixed/state.js"
HTTPD_VARIABLES="$PADAVAN_DIR/trunk/user/httpd/variables.c"

for file in "$TG_ADAPTER" "$ZAPRET_SCRIPT" "$FIREWALL_SOURCE" "$NETWORK_SOURCE" "$SHUTDOWN_SOURCE" "$WEBUI_SOURCE" "$ZAPRET_WEBUI_SOURCE" "$STATE_WEBUI_SOURCE" "$HTTPD_VARIABLES"; do
    [[ -s "$file" ]] || { echo "ERROR: required Padavan integration file missing: $file"; exit 1; }
done

sh -n "$TG_ADAPTER"

# The Telegram Rust proxy has its own Services tab, separate from NFQWS2.
grep -q "init_itoggle('tg_rust_enable')" "$WEBUI_SOURCE" || {
    echo "ERROR: standalone Rust Telegram proxy toggle is missing from its web UI"
    exit 1
}
grep -q 'name="tg_rust_enable"' "$WEBUI_SOURCE" || {
    echo "ERROR: Rust Telegram proxy NVRAM controls are missing from its standalone page"
    exit 1
}
if grep -q 'tg_rust_cf_disable_tls\|tg_rust_fail_closed' "$WEBUI_SOURCE"; then
    echo "ERROR: extra proxy toggles must be removed from the simplified Telegram proxy page"
    exit 1
fi
if grep -q 'command -v' "$TG_ADAPTER"; then
    echo "ERROR: adapter must not use BusyBox-incompatible command -v"
    exit 1
fi
grep -q -- '--cf-disable-tls' "$TG_ADAPTER" || {
    echo "ERROR: adapter does not pass the working plaintext WebSocket flag"
    exit 1
}
if grep -q "init_itoggle('tg_rust_enable')" "$ZAPRET_WEBUI_SOURCE" || grep -q 'name="tg_rust_enable"' "$ZAPRET_WEBUI_SOURCE"; then
    echo "ERROR: Rust Telegram proxy toggle must not remain embedded in the NFQWS2 page"
    exit 1
fi
grep -q '"Telegram Proxy"' "$STATE_WEBUI_SOURCE" || {
    echo "ERROR: standalone Telegram Proxy Services menu entry is missing"
    exit 1
}
grep -q 'Advanced_Services_TgProxy.asp' "$STATE_WEBUI_SOURCE" || {
    echo "ERROR: Telegram Proxy menu target is missing"
    exit 1
}
DEFAULTS_SOURCE="$PADAVAN_DIR/trunk/user/shared/defaults.c"
[[ -s "$DEFAULTS_SOURCE" ]] || { echo "ERROR: Padavan defaults table missing: $DEFAULTS_SOURCE"; exit 1; }
# The proxy toggle must restart the firewall (reload HW-NAT + apply TPROXY),
# not Zapret: after a factory reset zapret_enable=0 and restart_zapret is a no-op.
grep -q '"tg_rust_enable", "", NULL, EVM_RESTART_FIREWALL' "$HTTPD_VARIABLES" || {
    echo "ERROR: Rust Telegram proxy toggle is not registered with EVM_RESTART_FIREWALL"
    exit 1
}
if grep -q '"tg_rust_enable", "", NULL, EVM_RESTART_ZAPRET' "$HTTPD_VARIABLES"; then
    echo "ERROR: Rust Telegram proxy toggle still depends on the Zapret restart event"
    exit 1
fi
# It must live outside #if defined(APP_ZAPRET) in variables_LANHostConfig[].
awk '
    /^	struct variable variables_LANHostConfig\[\]/ { in_lan = 1 }
    in_lan && /^	struct variable / && !/variables_LANHostConfig\[\]/ { in_lan = 0 }
    /^#if/ { depth++; if ($0 ~ /APP_ZAPRET/) zap = depth }
    /^#endif/ { if (zap == depth) zap = 0; depth-- }
    /"tg_rust_enable"/ { found = 1; if (!in_lan) bad_table = 1; if (zap) bad_guard = 1 }
    END { exit (found && !bad_table && !bad_guard) ? 0 : 1 }
' "$HTTPD_VARIABLES" || {
    echo "ERROR: tg_rust_enable must be in variables_LANHostConfig[] outside APP_ZAPRET"
    exit 1
}
grep -q '{ "tg_rust_enable", "0" },' "$DEFAULTS_SOURCE" || {
    echo "ERROR: factory defaults do not set tg_rust_enable=0"
    exit 1
}
grep -q 'nvram set tg_rust_enable=0' "$TG_ADAPTER" || {
    echo "ERROR: Rust Telegram proxy safe default OFF is missing"
    exit 1
}

# Regression guard: Telegram DC TCP must never bypass the fail-closed
# forwarding guards merely because a destination port resembles DNS/DoT.
if grep -Eq 'TG_WSPROXY_RS_DROP(_STATIC)? -p tcp --dport (53|853) -j RETURN' "$TG_ADAPTER"; then
    echo "ERROR: Telegram DC traffic has a DNS/DoT port bypass in fail-closed guards"
    exit 1
fi
grep -q 'TG_WSPROXY_RS_DROP_STATIC -p tcp -d' "$TG_ADAPTER" || {
    echo "ERROR: IPv4 static Telegram fail-closed guard is missing"
    exit 1
}
grep -q 'ip6tables -C TG_WSPROXY_RS_DROP_STATIC -p tcp -d' "$TG_ADAPTER" || {
    echo "ERROR: IPv6 static Telegram fail-closed guard is missing"
    exit 1
}
grep -q 'TG_WSPROXY_RS_DROP -p tcp -m set --match-set "$SET4" dst -j DROP' "$TG_ADAPTER" || {
    echo "ERROR: IPv4 Telegram IPSet fail-closed guard is missing"
    exit 1
}
grep -q 'TG_WSPROXY_RS_DROP -p tcp -m set --match-set "$SET6" dst -j DROP' "$TG_ADAPTER" || {
    echo "ERROR: IPv6 Telegram IPSet fail-closed guard is missing"
    exit 1
}

grep -q -- '--outbound-mark "$OUT_MARK"' "$TG_ADAPTER" || {
    echo "ERROR: Rust proxy outbound mark is not configured"
    exit 1
}
grep -q '0x02000000/0x02000000 -j RETURN' "$ZAPRET_SCRIPT" || {
    echo "ERROR: Zapret2 does not exempt Rust proxy outbound sockets"
    exit 1
}
grep -q 'tg-ws-proxy-rs.sh apply' "$ZAPRET_SCRIPT" || {
    echo "ERROR: Zapret restart hook for Rust TPROXY is missing"
    exit 1
}
grep -q 'tg-ws-proxy-rs.sh apply' "$FIREWALL_SOURCE" || {
    echo "ERROR: Padavan firewall rebuild hook for Rust TPROXY is missing"
    exit 1
}
grep -q 'nvram_match("tg_rust_enable", "1")' "$FIREWALL_SOURCE" || {
    echo "ERROR: HW-NAT is not disabled before Rust TPROXY activation"
    exit 1
}
grep -q '!nvram_match("tg_rust_enable", "1")' "$FIREWALL_SOURCE" || {
    echo "ERROR: user's HW-NAT mode is not restored after Rust TPROXY shutdown"
    exit 1
}
if [[ "$(grep -c 'reload_nat_modules();' "$FIREWALL_SOURCE")" -lt 2 ]]; then
    echo "ERROR: expected pre-enable and post-disable HW-NAT reload hooks"
    exit 1
fi
grep -q 'tg_rust_enable' "$NETWORK_SOURCE" || {
    echo "ERROR: hardware NAT is not gated by Rust tunnel state"
    exit 1
}
grep -q 'ERROR: Hardware NAT offload bits remain active while Telegram TPROXY is enabled' "$NETWORK_SOURCE" || {
    echo "ERROR: Padavan does not detect residual HW-NAT offload bits"
    exit 1
}
grep -q 'HW-NAT state unsafe; Telegram remains on direct WAN' "$TG_ADAPTER" || {
    echo "ERROR: Rust adapter does not fail safe when HW-NAT offload is active"
    exit 1
}
grep -q 'notify_rc_and_wait(RCN_RESTART_FIREWALL, 15)' "$SHUTDOWN_SOURCE" || {
    echo "ERROR: NAT reload command does not wait for the firewall/HW-NAT event"
    exit 1
}
grep -q 'ln -sf rc restart_nat_modules' "$PADAVAN_DIR/trunk/user/rc/Makefile" || {
    echo "ERROR: restart_nat_modules command symlink is missing"
    exit 1
}
if [[ "$(grep -c '/sbin/restart_nat_modules' "$TG_ADAPTER")" -lt 2 ]]; then
    echo "ERROR: Rust adapter must reload NAT modules on enable and disable"
    exit 1
fi
grep -q 'tg-ws-proxy-rs.sh stop' "$SHUTDOWN_SOURCE" || {
    echo "ERROR: Rust proxy shutdown hook is missing"
    exit 1
}

grep -q 'STRATEGY_SELECTOR=' "$ZAPRET_SCRIPT" || {
    echo "ERROR: Zapret STRATEGY_SELECTOR default profile fix is missing"
    exit 1
}

# L860-GL (XMM7560) support must be present in the pinned sources.
for f in "$PADAVAN_DIR/trunk/user/scripts/l860-modem.sh" "$PADAVAN_DIR/trunk/user/scripts/l860-metrics.sh" \
         "$PADAVAN_DIR/trunk/user/www/n56u_ribbon_fixed/Advanced_Modem_L860.asp" \
         "$PADAVAN_DIR/trunk/user/comgt-0.32/scripts/devices/L860_at.scr"; do
    [[ -s "$f" ]] || { echo "ERROR: L860-GL support file missing: $f"; exit 1; }
done
grep -q 'L860-GL (XMM7560)' "$PADAVAN_DIR/trunk/user/www/n56u_ribbon_fixed/Advanced_Modem_others.asp" || {
    echo "ERROR: L860-GL (XMM7560) option missing from USB modem dropdown"
    exit 1
}
for opt in CONFIG_USB_NET_CDC_NCM CONFIG_USB_ACM; do
    grep -Eq "^${opt}=[ym]$" "$KCFG" || { echo "ERROR: kernel option $opt (required by L860-GL) is not enabled"; exit 1; }
done

if [[ ! -f "$ZAPRET2_DIR/Makefile" ]]; then
    echo "ERROR: Padavan zapret2 Makefile not found: $ZAPRET2_DIR/Makefile"
    exit 1
fi

if [[ -f upstream.lock ]]; then
    LOCK_ZAPRET2_VERSION="$(awk -F= '/^ZAPRET2_VERSION=/{print $2}' upstream.lock)"
    LOCK_NFQWS2_VERSION="$(awk -F= '/^NFQWS2_VERSION=/{print $2}' upstream.lock)"
    LOCK_NFQWS2_REF="$(awk -F= '/^NFQWS2_REF=/{print $2}' upstream.lock)"
fi
ZAPRET2_VERSION="${ZAPRET2_VERSION:-${LOCK_ZAPRET2_VERSION:-1.0.9}}"
NFQWS2_VERSION="${NFQWS2_VERSION:-${LOCK_NFQWS2_VERSION:-1.6.2}}"
NFQWS2_REF="${NFQWS2_REF:-${LOCK_NFQWS2_REF:-65bf522639ab2bf7e295cdbac47b59177ba92805}}"

[[ "$ZAPRET2_VERSION" =~ ^[0-9]+([.][0-9]+)*$ ]] || {
    echo "ERROR: invalid zapret2 version: $ZAPRET2_VERSION"
    exit 1
}
[[ "$NFQWS2_VERSION" =~ ^[0-9]+([.][0-9]+)*$ ]] || {
    echo "ERROR: invalid nfqws2 version: $NFQWS2_VERSION"
    exit 1
}
[[ "$NFQWS2_REF" =~ ^[0-9a-f]{40}$ ]] || {
    echo "ERROR: NFQWS2_REF must be an immutable 40-character commit SHA: $NFQWS2_REF"
    exit 1
}

sed -i "s/^SRC_VER = .*/SRC_VER = $ZAPRET2_VERSION/" "$ZAPRET2_DIR/Makefile"
sed -i 's/ --no-check-certificate//g' "$ZAPRET2_DIR/Makefile"
if grep -q -- '--no-check-certificate' "$ZAPRET2_DIR/Makefile"; then
    echo "ERROR: insecure TLS verification bypass remains in zapret2 Makefile"
    exit 1
fi
if ! grep -q "^SRC_VER = $ZAPRET2_VERSION$" "$ZAPRET2_DIR/Makefile"; then
    echo "ERROR: could not pin Padavan zapret2 to v$ZAPRET2_VERSION"
    exit 1
fi

if [[ ! -s "$NFQWS2_PATCH" ]]; then
    echo "ERROR: nfqws2-keenetic fastpath patch not found: $NFQWS2_PATCH"
    exit 1
fi

install -m 0644 "$NFQWS2_PATCH" "$ZAPRET2_DIR/patches/001-tls-reasm-fastpath.patch"

# Sync default strategy parameters (strategy9) and all referenced runtime blobs
# from nfqws/nfqws2-keenetic at the pinned immutable commit NFQWS2_REF.
STRATEGY_SYNC="patches/sync_nfqws2_strategy.py"
if [[ ! -s "$STRATEGY_SYNC" ]]; then
    echo "ERROR: NFQWS2 strategy sync script missing: $STRATEGY_SYNC"
    exit 1
fi
python3 -m py_compile "$STRATEGY_SYNC"

NFQWS2_CONF_TMP="$(mktemp)"
NFQWS2_CONF_URL="https://raw.githubusercontent.com/nfqws/nfqws2-keenetic/$NFQWS2_REF/etc/nfqws2/nfqws2.conf"
if ! curl --fail --silent --show-error --location --retry 5 --retry-all-errors --retry-delay 3     --connect-timeout 15 --max-time 120 -o "$NFQWS2_CONF_TMP" "$NFQWS2_CONF_URL"; then
    echo "ERROR: failed to download nfqws2.conf from $NFQWS2_CONF_URL"
    exit 1
fi
BLOB_DIR="$PADAVAN_DIR/trunk/user/zapret/config/strategy2/blobs"
STRATEGY9_PATH="$PADAVAN_DIR/trunk/user/zapret/config/strategy2/strategy9"
python3 "$STRATEGY_SYNC"     --conf "$NFQWS2_CONF_TMP"     --nfqws2-ref "$NFQWS2_REF"     --nfqws2-version "$NFQWS2_VERSION"     --strategy-out "$STRATEGY9_PATH"     --blobs-dir "$BLOB_DIR"
rm -f "$NFQWS2_CONF_TMP"
echo "Synced zapret2 v$ZAPRET2_VERSION and nfqws2-keenetic v$NFQWS2_VERSION ($NFQWS2_REF) strategy + blobs."

# Build a Padavan-compatible Rust daemon from an immutable upstream revision.
# The upstream nftables backend is bypassed by a small, tested source patch;
# Padavan owns all iptables and policy-routing rules.
TG_REPO="https://github.com/valnesfjord/tg-ws-proxy-rs.git"
TG_TAG="v2.9.1"
TG_COMMIT="fb764f716504a876b72adb38abd7bacbc117c590"
TG_SRC="tg-ws-proxy-rs-src"
PATCH_SCRIPT="patches/patch_tg_ws_proxy_rs.py"
NETWORK_VERIFY="patches/verify_tg_proxy_networks.py"

if [[ ! -s "$NETWORK_VERIFY" ]]; then
    echo "ERROR: Telegram network verifier missing: $NETWORK_VERIFY"
    exit 1
fi

if [[ ! -s "$PATCH_SCRIPT" ]]; then
    echo "ERROR: Rust proxy compatibility patch missing: $PATCH_SCRIPT"
    exit 1
fi

python3 -m py_compile "$PATCH_SCRIPT" "$NETWORK_VERIFY"

rm -rf "$TG_SRC"
git clone --depth 1 --branch "$TG_TAG" "$TG_REPO" "$TG_SRC"
actual_commit="$(git -C "$TG_SRC" rev-parse HEAD)"
if [[ "$actual_commit" != "$TG_COMMIT" ]]; then
    echo "ERROR: unexpected tg-ws-proxy-rs source commit: $actual_commit"
    exit 1
fi

sh -n "$PADAVAN_DIR/trunk/user/tg-ws-proxy-rs/tg-ws-proxy-rs.sh"
python3 "$NETWORK_VERIFY" "$TG_SRC" "$PADAVAN_DIR/trunk/user/tg-ws-proxy-rs/tg-ws-proxy-rs.sh"
python3 "$PATCH_SCRIPT" "$TG_SRC"
(
    cd "$TG_SRC"
    cargo +nightly test --locked
    cargo +nightly install cross --locked
    export PATH="$HOME/.cargo/bin:$PATH"
    RUSTFLAGS="-C target-feature=+crt-static -C link-self-contained=no" \
        cross +nightly build --locked --release --bin tg-ws-proxy \
        --target mipsel-unknown-linux-musl -Z build-std=std,panic_abort
)

# UPX 4.2.4 is intentional: UPX 5.x requires memfd_create (Linux >= 3.17),
# which is unavailable on the Archer's 3.4.112 kernel.
UPX_TMP="$(mktemp -d)"
UPX_URL="https://github.com/upx/upx/releases/download/v4.2.4/upx-4.2.4-amd64_linux.tar.xz"
if ! curl --fail --location --retry 5 --retry-all-errors --retry-delay 3 \
    --connect-timeout 15 --max-time 120 -o "$UPX_TMP/upx.tar.xz" "$UPX_URL"; then
    echo "ERROR: failed to download the pinned UPX 4.2.4 archive"
    exit 1
fi
[[ "$(stat -c %s "$UPX_TMP/upx.tar.xz")" == "590272" ]] || {
    echo "ERROR: unexpected UPX 4.2.4 archive size"
    exit 1
}
tar -xJf "$UPX_TMP/upx.tar.xz" -C "$UPX_TMP"
UPX_BIN="$(find "$UPX_TMP" -type f -name upx | head -n 1)"
[[ -n "$UPX_BIN" ]] || { echo "ERROR: UPX executable not found"; exit 1; }
mkdir -p "$HOME/.cargo/bin"
install -m 0755 "$UPX_BIN" "$HOME/.cargo/bin/upx"
export PATH="$HOME/.cargo/bin:$PATH"
upx --version | grep -q "4.2.4" || { echo "ERROR: wrong UPX version"; exit 1; }

TG_BIN="$TG_SRC/target/mipsel-unknown-linux-musl/release/tg-ws-proxy"
[[ -s "$TG_BIN" ]] || { echo "ERROR: MIPS Rust binary not built"; exit 1; }
file "$TG_BIN" | grep -qi "MIPS" || { echo "ERROR: Rust binary is not MIPS"; exit 1; }
if readelf -d "$TG_BIN" 2>/dev/null | grep -q "NEEDED"; then
    echo "ERROR: Rust binary is not fully static"
    exit 1
fi

upx --ultra-brute --lzma "$TG_BIN"
upx -t "$TG_BIN"
qemu-mipsel-static "$TG_BIN" --version

TG_PACKAGE="$PADAVAN_DIR/trunk/user/tg-ws-proxy-rs"
mkdir -p "$TG_PACKAGE"
install -m 0755 "$TG_BIN" "$TG_PACKAGE/tg-ws-proxy-rs"
binary_sha256="$(sha256sum "$TG_PACKAGE/tg-ws-proxy-rs" | awk '{print $1}')"
binary_size="$(stat -c %s "$TG_PACKAGE/tg-ws-proxy-rs")"
echo "Rust proxy binary: $binary_size bytes, SHA-256 $binary_sha256"
printf 'upstream_tag=%s\nupstream_commit=%s\nbinary_sha256=%s\nbinary_size=%s\n' \
    "$TG_TAG" "$TG_COMMIT" "$binary_sha256" "$binary_size" > "$TG_PACKAGE/buildinfo"

echo "Keenetic 4G III (KN-4G3): NFQUEUE, NFQWS2, TPROXY and pinned MIPS Rust proxy prepared."
