#!/usr/bin/env bash
set -euo pipefail

KCFG="padavan-ng/trunk/configs/boards/TPLINK/TL_C5-V4/kernel-3.4.x.config"
ZAPRET2_DIR="padavan-ng/trunk/user/zapret/zapret2"
NFQWS2_PATCH="patches/001-tls-reasm-fastpath.patch"

if [[ ! -f "$KCFG" ]]; then
    echo "ERROR: Archer C5 v4 kernel config not found: $KCFG"
    exit 1
fi

if ! grep -q '^CONFIG_NETFILTER_ADVANCED=y$' "$KCFG"; then
    echo "ERROR: NETFILTER_ADVANCED is not enabled; refusing an incomplete NFQUEUE build."
    exit 1
fi

sed -i \
    -e 's/^# CONFIG_NETFILTER_NETLINK_QUEUE is not set$/CONFIG_NETFILTER_NETLINK_QUEUE=m/' \
    -e 's/^# CONFIG_NETFILTER_XT_TARGET_NFQUEUE is not set$/CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m/' \
    "$KCFG"

if ! grep -q '^CONFIG_NETFILTER_NETLINK_QUEUE=m$' "$KCFG"; then
    echo "ERROR: NETFILTER_NETLINK_QUEUE=m was not applied."
    exit 1
fi

if ! grep -q '^CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m$' "$KCFG"; then
    echo "ERROR: NETFILTER_XT_TARGET_NFQUEUE=m was not applied."
    exit 1
fi

if [[ ! -f "$ZAPRET2_DIR/Makefile" ]]; then
    echo "ERROR: Padavan zapret2 Makefile not found: $ZAPRET2_DIR/Makefile"
    exit 1
fi

ZAPRET2_VERSION="${ZAPRET2_VERSION:-1.0.9}"
if [[ ! "$ZAPRET2_VERSION" =~ ^[0-9]+([.][0-9]+)*$ ]]; then
    echo "ERROR: invalid zapret2 version: $ZAPRET2_VERSION"
    exit 1
fi
sed -i "s/^SRC_VER = .*/SRC_VER = $ZAPRET2_VERSION/" "$ZAPRET2_DIR/Makefile"
# Keep TLS certificate verification enabled for the upstream source archive.
sed -i 's/ --no-check-certificate//g' "$ZAPRET2_DIR/Makefile"
if grep -q -- '--no-check-certificate' "$ZAPRET2_DIR/Makefile"; then
    echo "ERROR: insecure TLS verification bypass remains in zapret2 Makefile."
    exit 1
fi
grep -q "^SRC_VER = $ZAPRET2_VERSION$" "$ZAPRET2_DIR/Makefile" || {
    echo "ERROR: could not pin zapret2 v$ZAPRET2_VERSION"
    exit 1
}

if [[ ! -s "$NFQWS2_PATCH" ]]; then
    echo "ERROR: nfqws2-keenetic fastpath patch not found: $NFQWS2_PATCH"
    exit 1
fi

install -m 0644 "$NFQWS2_PATCH" "$ZAPRET2_DIR/patches/001-tls-reasm-fastpath.patch"

# Runtime blobs referenced by the nfqws2-keenetic TCP/QUIC profile.
# Pin the upstream source revision for reproducible firmware builds.
BLOB_REV="${NFQWS2_REF:-65bf522639ab2bf7e295cdbac47b59177ba92805}"
if [[ ! "$BLOB_REV" =~ ^[0-9a-f]{40}$ ]]; then
    echo "ERROR: NFQWS2_REF must be an immutable 40-character commit SHA."
    exit 1
fi
BLOB_DIR="padavan-ng/trunk/user/zapret/config/strategy2/blobs"
mkdir -p "$BLOB_DIR"

while IFS=: read -r blob expected_size; do
    blob_path="$BLOB_DIR/$blob"
    tmp_path="$blob_path.tmp"
    url="https://raw.githubusercontent.com/nfqws/nfqws2-keenetic/$BLOB_REV/etc/nfqws2/blobs/$blob"

    if [[ -s "$blob_path" ]] && [[ "$(stat -c %s "$blob_path")" == "$expected_size" ]]; then
        continue
    fi

    rm -f "$tmp_path"
    wget -q --tries=5 --timeout=30 -O "$tmp_path" "$url"
    actual_size="$(stat -c %s "$tmp_path")"
    if [[ "$actual_size" != "$expected_size" ]]; then
        echo "ERROR: invalid NFQWS2 blob $blob (expected $expected_size bytes, got $actual_size)"
        exit 1
    fi
    mv "$tmp_path" "$blob_path"
done <<'BLOBS'
quic_initial.bin:1200
tls_clienthello.bin:681
tls_clienthello2.bin:661
stun2.bin:120
zero64.bin:64
BLOBS


# TG WS Proxy for Archer C5 v4 (MIPS little-endian).
# Build from the tagged source in this firmware workflow; no standalone TGWS release assets.
TGWS_VERSION="${TGWS_VERSION:-2.3.4}"
if [[ ! "$TGWS_VERSION" =~ ^[0-9]+([.][0-9]+)*$ ]]; then
    echo "ERROR: invalid TG WS Proxy version: $TGWS_VERSION"
    exit 1
fi
TGWS_TMP="$(mktemp -d)"
trap 'rm -rf "$TGWS_TMP"' EXIT
git clone --depth 1 --branch "v${TGWS_VERSION}" https://github.com/Jon-Smou/tg-ws-keenetic.git "$TGWS_TMP/src"
SRC_VERSION="$(sed -n 's/^version = "\([^"]*\)"/\1/p' "$TGWS_TMP/src/Cargo.toml" | head -n1)"
[[ "$SRC_VERSION" == "$TGWS_VERSION" ]] || {
    echo "ERROR: TG WS source version mismatch (expected $TGWS_VERSION, got $SRC_VERSION)"
    exit 1
}

export TGWS_ARCH=mipsel
export QEMU_CPU=24Kc
export RUSTFLAGS='-C target-feature=+crt-static -C link-self-contained=no -C link-arg=-lgcc'
export SOURCE_DATE_EPOCH
SOURCE_DATE_EPOCH="$(git -C "$TGWS_TMP/src" log -1 --format=%ct)"
cd "$TGWS_TMP/src"
cross +nightly-2026-09-01 build --locked --release --target mipsel-unknown-linux-musl
cross +nightly-2026-09-01 run --locked --release --target mipsel-unknown-linux-musl -- --version
TGWS_BIN="target/mipsel-unknown-linux-musl/release/tgwsproxy"
[[ -s "$TGWS_BIN" ]] || { echo "ERROR: TG WS binary missing after source build"; exit 1; }
if readelf -l "$TGWS_BIN" | grep -q 'INTERP'; then
    echo "ERROR: TG WS binary is dynamically linked (ELF interpreter present)"
    exit 1
fi
if readelf -d "$TGWS_BIN" | grep -q 'NEEDED'; then
    echo "ERROR: TG WS binary has dynamic library dependencies"
    exit 1
fi
mkdir -p "$GITHUB_WORKSPACE/padavan-ng/trunk/user/tgwsproxy"
cat > "$GITHUB_WORKSPACE/padavan-ng/trunk/user/tgwsproxy/Makefile" <<'TGWS_MAKE'
all:
	@test -s tgwsproxy || { echo "TG WS Proxy binary missing; run pre-build.sh first."; exit 1; }
	@chmod 0755 tgwsproxy

romfs:
	$(ROMFSINST) -p +x tgwsproxy /usr/sbin/tgwsproxy
	$(ROMFSINST) -p +x tgwsproxy.sh /usr/bin/tgwsproxy.sh

clean:
	@true
TGWS_MAKE
install -m 0755 "$TGWS_BIN" "$GITHUB_WORKSPACE/padavan-ng/trunk/user/tgwsproxy/tgwsproxy"
if ! grep -q '^dir_y[[:space:]]*+= tgwsproxy' "$GITHUB_WORKSPACE/padavan-ng/trunk/user/Makefile"; then
    sed -i '/^ifneq (,$(filter y,$(CONFIG_FIRMWARE_INCLUDE_ZAPRET)/i dir_y += tgwsproxy' "$GITHUB_WORKSPACE/padavan-ng/trunk/user/Makefile"
fi
cd "$GITHUB_WORKSPACE"
echo "TG WS Proxy ${TGWS_VERSION}: built from source for MIPSel and staged in Padavan."
echo "Archer C5 v4: zapret2 v${ZAPRET2_VERSION}, NFQWS2 ${NFQWS2_VERSION:-pinned}, fastpath workaround and verified runtime blobs enabled."
