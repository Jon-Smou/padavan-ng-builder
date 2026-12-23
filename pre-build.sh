#!/usr/bin/env bash
set -euo pipefail

KCFG="padavan-ng/trunk/configs/boards/ZYXEL/KN-START/kernel-3.4.x.config"
ZAPRET2_MAKEFILE="padavan-ng/trunk/user/zapret/zapret2/Makefile"
BLOB_DIR="padavan-ng/trunk/user/zapret/config/strategy2/blobs"
BLOB_REV="65bf522639ab2bf7e295cdbac47b59177ba92805"

[[ -f "$KCFG" ]] || { echo "ERROR: KN-START kernel config not found"; exit 1; }
[[ -f "$ZAPRET2_MAKEFILE" ]] || { echo "ERROR: Zapret2 Makefile not found"; exit 1; }
grep -q '^CONFIG_NETFILTER_ADVANCED=y$' "$KCFG" || { echo "ERROR: NETFILTER_ADVANCED is required"; exit 1; }
grep -q '^SRC_VER = 1.0.9$' "$ZAPRET2_MAKEFILE" || { echo "ERROR: unexpected Zapret2 source version"; exit 1; }

# Enable the two kernel components required by iptables NFQUEUE.
sed -i \
  -e 's/^# CONFIG_NETFILTER_NETLINK_QUEUE is not set$/CONFIG_NETFILTER_NETLINK_QUEUE=m/' \
  -e 's/^# CONFIG_NETFILTER_XT_TARGET_NFQUEUE is not set$/CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m/' \
  "$KCFG"

grep -q '^CONFIG_NETFILTER_NETLINK_QUEUE=m$' "$KCFG" || { echo "ERROR: NFQUEUE netlink module was not enabled"; exit 1; }
grep -q '^CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m$' "$KCFG" || { echo "ERROR: iptables NFQUEUE target was not enabled"; exit 1; }

# Runtime payloads used by the bundled Zapret2 strategy profiles.
mkdir -p "$BLOB_DIR"
while IFS=: read -r blob expected_size; do
  target="$BLOB_DIR/$blob"
  tmp="$target.tmp"
  url="https://raw.githubusercontent.com/nfqws/nfqws2-keenetic/$BLOB_REV/etc/nfqws2/blobs/$blob"
  if [[ -s "$target" ]] && [[ "$(stat -c %s "$target")" == "$expected_size" ]]; then
    continue
  fi
  rm -f "$tmp"
  wget -q --tries=5 --timeout=30 -O "$tmp" "$url"
  actual_size="$(stat -c %s "$tmp")"
  [[ "$actual_size" == "$expected_size" ]] || { echo "ERROR: wrong size for $blob: $actual_size"; exit 1; }
  mv "$tmp" "$target"
done <<'BLOBS'
quic_initial.bin:1200
tls_clienthello.bin:681
tls_clienthello2.bin:661
stun2.bin:120
zero64.bin:64
BLOBS

echo "KN-START: NFQUEUE kernel modules enabled; Zapret2 runtime blobs prepared."
