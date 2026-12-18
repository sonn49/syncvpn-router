#!/bin/sh
# Offline. Run Xray's config validator with only the GeoIP asset shipped by the installer.
set -e
base=$(CDPATH='' cd "$(dirname "$0")/.." && pwd)
d=$(mktemp -d)
sed '/^detect_platform$/,$d' "$base/syncvpn.sh" > "$d/func"
. "$d/func"
trap 'rm -rf "$d"' EXIT
CONF=$d RUN=$d XCONF=$d/new PLATFORM=openwrt FW_BACKEND=nft ASSET=$d
XBIN=${XRAY_BIN:-$(command -v xray)}
[ -x "$XBIN" ] || exit 1
mkdir "$XCONF"
curl() { return 1; }
echo full > "$CONF/edition"
# Minimal GeoIPList containing only RU (1.2.3.4/32).
printf '\012\016\012\002RU\022\010\012\004\001\002\003\004\020\040' > "$d/$GEO_FILE"
cat > "$d/uris" <<'DATA'
vless://11111111-1111-1111-1111-111111111111@de.example:443?security=tls&type=ws#Web
vless://11111111-1111-1111-1111-111111111111@de.example:443?security=tls&type=xhttp#XHTTP
vless://11111111-1111-1111-1111-111111111111@de.example:443?security=tls&type=grpc&serviceName=test#grpc
hy2://abc+/def=@fi.example:443?sni=fi.example&obfs=salamander&obfs-password=test
trojan://abc@example.com:443?type=httpupgrade&sni=example.com
ss://YWVzLTI1Ni1nY206c3NwYXNz@1.2.3.4:8388#Shadowsocks
DATA
for fw in tproxy redirect tun; do
    echo "$fw" > "$CONF/fw_mode"
    if [ "$fw" = tun ]; then PLATFORM=mikrotik DNS_PORT=53; fi
    for mode in all full list; do
        echo "$mode" > "$CONF/mode"
        echo example.com > "$CONF/blocked.lst"
        parse_universal_uris "$d/uris" "$XCONF" &&
            describe_outbounds "$XCONF" &&
            user_rules_into "$XCONF" &&
            test_config "$XCONF" || exit 1
        if [ "$fw/$mode" = tun/list ]; then
            jq -e 'any(.routing.rules[]; .inboundTag == ["tun-in"] and .outboundTag == "direct")' "$XCONF/config.json" >/dev/null
        fi
        echo "ok Xray $fw $mode"
    done
done
