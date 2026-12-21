#!/usr/bin/env bash
set -euo pipefail

KCFG="padavan-ng/trunk/configs/boards/TPLINK/TL_C5-V4/kernel-3.4.x.config"

if [[ ! -f "$KCFG" ]]; then
    echo "ERROR: Archer C5 v4 kernel config not found: $KCFG"
    exit 1
fi

grep -q '^CONFIG_NETFILTER_ADVANCED=y$' "$KCFG" || {
    echo "ERROR: NETFILTER_ADVANCED is not enabled; refusing an incomplete NFQUEUE build."
    exit 1
}

sed -i \
    -e 's/^# CONFIG_NETFILTER_NETLINK_QUEUE is not set$/CONFIG_NETFILTER_NETLINK_QUEUE=m/' \
    -e 's/^# CONFIG_NETFILTER_XT_TARGET_NFQUEUE is not set$/CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m/' \
    "$KCFG"

grep -q '^CONFIG_NETFILTER_NETLINK_QUEUE=m$' "$KCFG"
grep -q '^CONFIG_NETFILTER_XT_TARGET_NFQUEUE=m$' "$KCFG"

echo "Archer C5 v4: NFQUEUE kernel modules enabled."
