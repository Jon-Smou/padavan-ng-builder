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

if ! grep -q '^SRC_VER = 1.0.9$' "$ZAPRET2_DIR/Makefile"; then
    echo "ERROR: expected Padavan zapret2 v1.0.9 source recipe."
    exit 1
fi

if [[ ! -s "$NFQWS2_PATCH" ]]; then
    echo "ERROR: nfqws2-keenetic fastpath patch not found: $NFQWS2_PATCH"
    exit 1
fi

install -m 0644 "$NFQWS2_PATCH" "$ZAPRET2_DIR/patches/001-tls-reasm-fastpath.patch"

echo "Archer C5 v4: NFQUEUE kernel modules and nfqws2 fastpath workaround enabled."
