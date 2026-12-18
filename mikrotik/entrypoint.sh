#!/bin/sh
set -eu

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export SYNCVPN_CONTAINER=mikrotik
CONF=/etc/syncvpn
XCONF=$CONF/xray
RUN=/tmp/syncvpn
UI_DIR=/usr/local/share/syncvpn-ui
UI_PORT="${UI_PORT:-8710}"
VPN_MTU="${VPN_MTU:-1400}"
TUN_DEV="${TUN_DEV:-tun0}"
TUN_IP="198.18.0.1/30"
SOCKS_PORT=10870

mkdir -p "$CONF" "$XCONF" "$RUN" "$UI_DIR" /var/run /var/log /etc/crontabs
touch "$CONF/.mikrotik"

if [ ! -c /dev/net/tun ]; then
    mkdir -p /dev/net
    mknod /dev/net/tun c 10 200 2>/dev/null || true
    chmod 666 /dev/net/tun 2>/dev/null || true
fi

[ -n "${REF:-}" ] && printf '%s\n' "$REF" > "$CONF/ref"
[ -n "${MODE:-}" ] && [ ! -s "$CONF/mode" ] && printf '%s\n' "$MODE" > "$CONF/mode"
[ -n "${EDITION:-}" ] && [ ! -s "$CONF/edition" ] && printf '%s\n' "$EDITION" > "$CONF/edition"
echo /usr/local/bin/xray > "$CONF/xray_path"
echo "MikroTik-Container" > "$CONF/model"

setup_ui() {
    cat > "$UI_DIR/api.cgi" <<'EOF'
#!/bin/sh
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export SYNCVPN_CONTAINER=mikrotik
exec /usr/local/bin/syncvpn cgi
EOF
    chmod 755 "$UI_DIR/api.cgi"
    cat > "$CONF/lighttpd.conf" <<EOF
server.bind = "0.0.0.0"
server.document-root = "$UI_DIR"
server.port = $UI_PORT
server.pid-file = "/var/run/syncvpn-ui.pid"
server.errorlog = "/tmp/syncvpn-ui.log"
server.modules = ( "mod_cgi" )
server.max-request-size = 512
server.tag = "syncvpn"
index-file.names = ( "index.html" )
cgi.assign = ( ".cgi" => "" )
mimetype.assign = ( ".html" => "text/html; charset=utf-8" )
EOF
    [ -f /var/run/syncvpn-ui.pid ] && kill -0 "$(cat /var/run/syncvpn-ui.pid 2>/dev/null)" 2>/dev/null && return 0
    lighttpd -f "$CONF/lighttpd.conf" || echo "SyncVPN: не удалось запустить веб-панель" >&2
}

setup_tun_routing() {
    sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || true
    sysctl -w net.ipv4.conf.all.rp_filter=0 >/dev/null 2>&1 || true
    sysctl -w net.ipv4.conf.default.rp_filter=0 >/dev/null 2>&1 || true
    sysctl -w "net.ipv4.conf.$TUN_DEV.rp_filter=0" >/dev/null 2>&1 || true

    ip -4 rule del fwmark 0x5356 lookup 156 2>/dev/null || true
    ip -4 route flush table 156 2>/dev/null || true
    ip -4 route replace default dev "$TUN_DEV" table 156
    ip -4 rule add fwmark 0x5356 lookup 156 pref 156

    iptables -t mangle -N SYNCVPN_TUN 2>/dev/null || iptables -t mangle -F SYNCVPN_TUN
    for c in 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 224.0.0.0/4 240.0.0.0/4; do
        iptables -t mangle -A SYNCVPN_TUN -d "$c" -j RETURN
    done
    iptables -t mangle -A SYNCVPN_TUN -j MARK --set-mark 0x5356
    iptables -t mangle -C PREROUTING -i eth0 -j SYNCVPN_TUN 2>/dev/null ||
        iptables -t mangle -A PREROUTING -i eth0 -j SYNCVPN_TUN
    iptables -t nat -C POSTROUTING -o "$TUN_DEV" -j MASQUERADE 2>/dev/null ||
        iptables -t nat -A POSTROUTING -o "$TUN_DEV" -j MASQUERADE
}

start_tun2socks() {
    cat > "$RUN/hev-socks5-tunnel.yml" <<EOF
tunnel:
  name: $TUN_DEV
  mtu: $VPN_MTU
  ipv4: 198.18.0.1
socks5:
  port: $SOCKS_PORT
  address: 127.0.0.1
  udp: 'udp'
misc:
  log-level: warn
EOF
    /usr/local/bin/hev-socks5-tunnel "$RUN/hev-socks5-tunnel.yml" &
    HEV_PID=$!
    i=0
    while [ "$i" -lt 20 ]; do
        ip link show "$TUN_DEV" >/dev/null 2>&1 && break
        sleep 1; i=$((i + 1))
    done
    ip addr replace "$TUN_IP" dev "$TUN_DEV"
    ip link set dev "$TUN_DEV" mtu "$VPN_MTU" up
    setup_tun_routing
}

setup_ui
if [ ! -s "$CONF/sub_url" ]; then
    touch "$CONF/pending"
    if [ -n "${SUB_URL:-}" ]; then
        /usr/local/bin/syncvpn install "$SUB_URL" || echo "SyncVPN: проверьте ключ в панели" >&2
    fi
fi
/usr/local/bin/syncvpn cron-install >/dev/null 2>&1 || true

if [ -s "$XCONF/config.json" ] && [ ! -f "$CONF/pending" ] && [ ! -f "$CONF/off" ]; then
    if ! pidof xray >/dev/null 2>&1; then
        env XRAY_LOCATION_ASSET="$CONF" $(/usr/local/bin/syncvpn go-env) /usr/local/bin/xray run -c "$XCONF/config.json" &
        XRAY_PID=$!
        sleep 2
    fi
    start_tun2socks
fi

crond -b -L /dev/null 2>/dev/null || true

trap 'kill ${HEV_PID:-} ${XRAY_PID:-} 2>/dev/null || true; exit 0' TERM INT
while :; do
    if [ -s "$XCONF/config.json" ] && [ ! -f "$CONF/pending" ] && [ ! -f "$CONF/off" ] && [ ! -d "$RUN/lock" ]; then
        if ! pidof xray >/dev/null 2>&1; then
            env XRAY_LOCATION_ASSET="$CONF" $(/usr/local/bin/syncvpn go-env) /usr/local/bin/xray run -c "$XCONF/config.json" &
            XRAY_PID=$!
            sleep 2
        fi
        if [ -z "${HEV_PID:-}" ] || ! kill -0 "$HEV_PID" 2>/dev/null; then
            start_tun2socks
        elif ! /usr/local/bin/syncvpn fw-ready; then
            setup_tun_routing
        fi
    fi
    sleep 5
done
