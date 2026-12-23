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

grep -q '^CONFIG_NETFILTER_NETLINK_QUEUE=m$' "$KCFG" || { echo "ERROR: NETFILTER_NETLINK_QUEUE=m was not applied."; exit 1; }
grep -q '^CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m$' "$KCFG" || { echo "ERROR: CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m was not applied."; exit 1; }

[[ -f "$ZAPRET2_DIR/Makefile" ]] || { echo "ERROR: Padavan zapret2 Makefile not found."; exit 1; }
ZAPRET2_VERSION="${ZAPRET2_VERSION:-1.0.9}"
[[ "$ZAPRET2_VERSION" =~ ^[0-9]+([.][0-9]+)*$ ]] || { echo "ERROR: invalid zapret2 version: $ZAPRET2_VERSION"; exit 1; }
sed -i "s/^SRC_VER = .*/SRC_VER = $ZAPRET2_VERSION/" "$ZAPRET2_DIR/Makefile"
sed -i 's/ --no-check-certificate//g' "$ZAPRET2_DIR/Makefile"
! grep -q -- '--no-check-certificate' "$ZAPRET2_DIR/Makefile" || { echo "ERROR: insecure TLS verification bypass remains."; exit 1; }
grep -q "^SRC_VER = $ZAPRET2_VERSION$" "$ZAPRET2_DIR/Makefile" || { echo "ERROR: could not pin zapret2 v$ZAPRET2_VERSION"; exit 1; }

[[ -s "$NFQWS2_PATCH" ]] || { echo "ERROR: NFQWS2 integration patch not found: $NFQWS2_PATCH"; exit 1; }
install -m 0644 "$NFQWS2_PATCH" "$ZAPRET2_DIR/patches/001-tls-reasm-fastpath.patch"

# Fetch only the runtime blobs required by the pinned NFQWS2-Keenetic revision.
BLOB_REV="${NFQWS2_REF:-65bf522639ab2bf7e295cdbac47b59177ba92805}"
[[ "$BLOB_REV" =~ ^[0-9a-f]{40}$ ]] || { echo "ERROR: NFQWS2_REF must be an immutable 40-character commit SHA."; exit 1; }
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
    [[ "$actual_size" == "$expected_size" ]] || { echo "ERROR: invalid NFQWS2 blob $blob (expected $expected_size bytes, got $actual_size)"; exit 1; }
    mv "$tmp_path" "$blob_path"
done <<'BLOBS'
quic_initial.bin:1200
tls_clienthello.bin:681
tls_clienthello2.bin:661
stun2.bin:120
zero64.bin:64
BLOBS

echo "Archer C5 v4: zapret2 v$ZAPRET2_VERSION + NFQWS2 revision $BLOB_REV prepared."
