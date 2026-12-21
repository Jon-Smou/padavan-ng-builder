#!/usr/bin/env bash
set -euo pipefail

KCFG="padavan-ng/trunk/configs/boards/ZYXEL/KN-4G3/kernel-3.4.x.config"
ZAPRET2_DIR="padavan-ng/trunk/user/zapret/zapret2"
NFQWS2_PATCH="patches/001-tls-reasm-fastpath.patch"

if [[ ! -f "$KCFG" ]]; then
    echo "ERROR: Keenetic 4G III KN-4G3 kernel config not found: $KCFG"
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

if ! grep -q '^SRC_VER = 1.0.9$' "$ZAPRET2_DIR/Makefile"; then
    echo "ERROR: expected Padavan zapret2 v1.0.9 source recipe."
    exit 1
fi

if [[ ! -s "$NFQWS2_PATCH" ]]; then
    echo "ERROR: nfqws2-keenetic fastpath patch not found: $NFQWS2_PATCH"
    exit 1
fi

install -m 0644 "$NFQWS2_PATCH" "$ZAPRET2_DIR/patches/001-tls-reasm-fastpath.patch"

# Runtime blobs referenced by the nfqws2-keenetic TCP/QUIC profile.
# Pin the upstream source revision for reproducible firmware builds.
BLOB_REV="65bf522639ab2bf7e295cdbac47b59177ba92805"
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

echo "Keenetic 4G III KN-4G3: NFQUEUE, NFQWS2 fastpath workaround and runtime blobs enabled."
