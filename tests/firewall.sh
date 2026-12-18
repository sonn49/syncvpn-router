#!/bin/sh
# Linux only. Run as root on a test runner. Never install rules on the host network.
set -e
base=$(CDPATH='' cd "$(dirname "$0")/.." && pwd)
export base
exec unshare --net -- sh -es <<'ISOLATED'
tmp=$(mktemp -d)
sed '/^detect_platform$/,$d' "$base/syncvpn.sh" > "$tmp/functions"
. "$tmp/functions"
trap 'rm -rf "$tmp"' EXIT
CONF=$tmp RUN=$tmp XCONF=$tmp/new PLATFORM=merlin
modprobe() { :; }
hw_offload_warn() { :; }
ip link set lo up
ip link add br0 type dummy
ip link set br0 up
ip addr add 192.168.10.1/24 dev br0
ip -6 addr add 2001:db8:1::1/64 dev br0
echo br0 > "$CONF/lan_if"
printf '00:11:22:33:44:55\n192.168.10.50\n' > "$CONF/only.list"
echo 192.168.10.128/25 > "$CONF/skip.list"
for backend in nft ipt; do
    FW_BACKEND=$backend
    rm -f "$CONF/fw_mode"
    if [ "$backend" = nft ]; then
        nft_has_fib && nft_has_reject && fw_probe_nft_redirect || exit 1
    else
        fw_probe_ipt_redirect || exit 1
    fi
    [ "$(fw_mode build)" = tproxy ] || { echo "failed $backend TPROXY probe" >&2; exit 1; }
    for mode in redirect tproxy; do
        echo "$mode" > "$CONF/fw_mode"
        for devices in all only; do
            echo "$devices" > "$CONF/devmode"
            fw_up && fw_ready || exit 1
            fw_up && fw_ready || exit 1
            fw_down
            if fw_ready || rule_ready || route_ready; then exit 1; fi
            echo "ok $backend $mode $devices"
        done
    done
done
ISOLATED
