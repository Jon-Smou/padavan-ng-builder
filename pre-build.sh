#!/usr/bin/env bash
set -euo pipefail

PADAVAN_DIR="${PADAVAN_DIR:-padavan-ng}"
KCFG="$PADAVAN_DIR/trunk/configs/boards/ZYXEL/KN-START/kernel-3.4.x.config"
ZAPRET2_DIR="$PADAVAN_DIR/trunk/user/zapret/zapret2"
NFQWS2_PATCH="patches/001-tls-reasm-fastpath.patch"
STRATEGY_SYNC="patches/sync_nfqws2_strategy.py"
BUILD_CONFIG="configs.build/keenetic-start.config"

source upstream.lock
: "${ZAPRET2_VERSION:=$ZAPRET2_VERSION}"
: "${NFQWS2_VERSION:=$NFQWS2_VERSION}"
: "${NFQWS2_REF:=$NFQWS2_REF}"

[[ -f "$KCFG" ]] || { echo "ERROR: KN-START kernel config not found"; exit 1; }
[[ -f "$ZAPRET2_DIR/Makefile" ]] || { echo "ERROR: Zapret2 Makefile not found"; exit 1; }
grep -q 'KN-START' "$PADAVAN_DIR/trunk/configs/boards/ZYXEL/KN-START/board.h" || { echo "ERROR: not the KN-START board"; exit 1; }
grep -q '^CONFIG_FIRMWARE_PRODUCT_ID="KN-START"$' "$BUILD_CONFIG" || { echo "ERROR: build config is not KN-START"; exit 1; }
grep -q '^CONFIG_FIRMWARE_INCLUDE_ZAPRET2=y$' "$BUILD_CONFIG" || { echo "ERROR: ZAPRET2 must be enabled"; exit 1; }
for off in CONFIG_FIRMWARE_ENABLE_USB CONFIG_FIRMWARE_ENABLE_IPV6 CONFIG_FIRMWARE_INCLUDE_DOH CONFIG_FIRMWARE_INCLUDE_STUBBY CONFIG_FIRMWARE_INCLUDE_TG_WS_PROXY_RS CONFIG_FIRMWARE_INCLUDE_OPENSSL_11; do
  if grep -q "^$off=y$" "$BUILD_CONFIG"; then echo "ERROR: $off must stay disabled on 4 MB KN-START"; exit 1; fi
done

grep -q '^CONFIG_NETFILTER_ADVANCED=y$' "$KCFG" || { echo "ERROR: NETFILTER_ADVANCED is required"; exit 1; }
sed -i \
  -e 's/^# CONFIG_NETFILTER_NETLINK_QUEUE is not set$/CONFIG_NETFILTER_NETLINK_QUEUE=m/' \
  -e 's/^# CONFIG_NETFILTER_XT_TARGET_NFQUEUE is not set$/CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m/' \
  "$KCFG"
grep -q '^CONFIG_NETFILTER_NETLINK_QUEUE=m$' "$KCFG" || { echo "ERROR: NFQUEUE netlink module was not enabled"; exit 1; }
grep -q '^CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m$' "$KCFG" || { echo "ERROR: iptables NFQUEUE target was not enabled"; exit 1; }

# Pin zapret2 (provides the nfqws2 binary) and keep TLS verification on.
sed -i "s/^SRC_VER = .*/SRC_VER = $ZAPRET2_VERSION/" "$ZAPRET2_DIR/Makefile"
sed -i 's/ --no-check-certificate//g' "$ZAPRET2_DIR/Makefile"
grep -q "^SRC_VER = $ZAPRET2_VERSION$" "$ZAPRET2_DIR/Makefile" || { echo "ERROR: could not pin zapret2 v$ZAPRET2_VERSION"; exit 1; }

# nfqws2-keenetic fastpath workaround (zapret.sh passes --fastpath-workaround=auto).
[[ -s "$NFQWS2_PATCH" ]] || { echo "ERROR: fastpath patch missing"; exit 1; }
mkdir -p "$ZAPRET2_DIR/patches"
install -m 0644 "$NFQWS2_PATCH" "$ZAPRET2_DIR/patches/001-tls-reasm-fastpath.patch"
grep -q 'fastpath-workaround' "$PADAVAN_DIR/trunk/user/zapret/zapret.sh" || { echo "ERROR: source zapret.sh lacks fastpath support"; exit 1; }

# Sync default strategy (strategy9) and all referenced blobs from nfqws2-keenetic.
NFQWS2_CONF_TMP="$(mktemp)"
curl --fail --silent --show-error --location --retry 5 --retry-all-errors --retry-delay 3 --connect-timeout 15 --max-time 120 \
  -o "$NFQWS2_CONF_TMP" "https://raw.githubusercontent.com/nfqws/nfqws2-keenetic/$NFQWS2_REF/etc/nfqws2/nfqws2.conf"
BLOB_DIR="$PADAVAN_DIR/trunk/user/zapret/config/strategy2/blobs"
STRATEGY9_PATH="$PADAVAN_DIR/trunk/user/zapret/config/strategy2/strategy9"
rm -rf "$BLOB_DIR"
python3 "$STRATEGY_SYNC" --conf "$NFQWS2_CONF_TMP" --nfqws2-ref "$NFQWS2_REF" --nfqws2-version "$NFQWS2_VERSION" \
  --strategy-out "$STRATEGY9_PATH" --blobs-dir "$BLOB_DIR"
rm -f "$NFQWS2_CONF_TMP"
nblobs="$(find "$BLOB_DIR" -type f -name '*.bin' | wc -l)"
echo "Synced blobs: $nblobs"; ls -la "$BLOB_DIR"
[[ "$nblobs" -eq 6 ]] || { echo "ERROR: expected 6 nfqws2-keenetic blobs, got $nblobs"; exit 1; }
grep -q 'lua-desync=circular' "$STRATEGY9_PATH" || { echo "ERROR: strategy9 is not the circular nfqws2-keenetic profile"; exit 1; }
echo "KN-START: NFQUEUE enabled; zapret2 v$ZAPRET2_VERSION; nfqws2-keenetic v$NFQWS2_VERSION ($NFQWS2_REF) strategy + 6 blobs synced."
