#!/bin/sh

SV_VERSION=3.0.4
FW_BACKEND=nft
KEENETIC_MODE=""
INIT_SYS=""
BASE_URL="${SYNCVPN_BASE_URL:-https://syncvpn.net/dl/router}"
XRAY_VERSION=26.10.31
MARK=0x5356
TABLE=156
LEGACY_TABLE=5356
TPROXY_PORT=12701
REDIRECT_PORT=12702
DNS_PORT=12753
SOCKS_PORT=10871
TUN_SOCKS_PORT=10870
SRV_PORT_BASE=10900
API_PORT=10872
METRICS_PORT=10873
UI_PORT=8710
GEO_FILE=syncvpn-geoip.dat
HOTPLUG_IFACE=/etc/hotplug.d/iface/95-syncvpn
HOTPLUG_FW=/etc/hotplug.d/firewall/95-syncvpn
BUNDLE_MAGIC='#syncvpn-router 1'
PING_URL_DEFAULT=https://cp.cloudflare.com/generate_204
TRIAL_URL_BASE="${SYNCVPN_TRIAL_URL:-https://t.me/SyncVPN_robot}"
PARTNER_URL_BASE="${SYNCVPN_PARTNER_URL:-https://syncvpn.net/p}"
LUCI_FILES="luci-syncvpn.js:/www/luci-static/resources/view/syncvpn.js luci-menu.json:/usr/share/luci/menu.d/luci-app-syncvpn.json luci-acl.json:/usr/share/rpcd/acl.d/luci-app-syncvpn.json"
LITE_RAM_KB=180000
MIN_RAM_KB=90000
POOL_HOLD=86400
BLOCKED_LIST_URLS="https://raw.githubusercontent.com/itdoginfo/allow-domains/main/Russia/inside-raw.lst https://cdn.jsdelivr.net/gh/itdoginfo/allow-domains@main/Russia/inside-raw.lst"
LIST_MODE_IPS='["91.108.4.0/22","91.108.8.0/22","91.108.12.0/22","91.108.16.0/22","91.108.20.0/22","91.108.56.0/22","95.161.64.0/20","149.154.160.0/20","185.76.151.0/24"]'
KEENETIC_FILES="02_dns.json 03_syncvpn_socks.json 04_outbounds.json 05_routing.json 06_policy.json"
SETTINGS="mode devmode pick pick_down pick_missing no_fallback journal hy2_compat direct.list proxy.list via.list block.list skip.list only.list lan_if fw_mode"
GOMEM_MARK='# syncvpn: GOMEMLIMIT'
HOOK_MARK='# syncvpn-router'

say() { echo "SyncVPN: $*"; }
warn() { echo "SyncVPN: $*" >&2; logger -t syncvpn "$*" 2>/dev/null || :; }
die() { warn "$*"; exit 1; }
fail() { warn "$*"; printf '%s\n' "$*" > "$CONF/update_error"; ev "$*"; }

ev() {
    local f="$RUN/events.log"
    printf '%s %s\n' "$(date +%s)" "$*" >> "$f" 2>/dev/null
    [ "$(wc -l < "$f" 2>/dev/null || echo 0)" -gt 400 ] 2>/dev/null && { tail -n 300 "$f" > "$f.n" && mv -f "$f.n" "$f"; }
    return 0
}

take_lock() {
    local dir=$1 p
    if ! mkdir "$dir" 2>/dev/null; then
        for p in "$dir"/pid.*; do
            [ -f "$p" ] || { [ "$(age "$dir")" -gt 300 ] || return 1; break; }
            kill -0 "${p##*.}" 2>/dev/null && return 1
            rm -f "$p" 2>/dev/null || return 1
        done
        rmdir "$dir" 2>/dev/null && mkdir "$dir" 2>/dev/null || return 1
    fi
    touch "$dir/pid.$$" || { rmdir "$dir" 2>/dev/null; return 1; }
}

drop_lock() {
    rm -f "$1/pid.$$" 2>/dev/null && rmdir "$1" 2>/dev/null
}

lock() {
    local i=0
    [ "$LOCKED" = 1 ] && return 0
    while ! take_lock "$RUN/lock"; do
        i=$((i + 1))
        [ $i -gt 120 ] && { warn "занято другим действием — попробуйте через минуту"; return 1; }
        sleep 1
    done
    LOCKED=1
    LOCK_OWNER=$$
}

lock_busy() {
    local p
    [ -d "$RUN/lock" ] || return 1
    for p in "$RUN/lock"/pid.*; do
        [ -f "$p" ] && kill -0 "${p##*.}" 2>/dev/null && return 0
    done
    return 1
}

unlock() {
    if [ "$LOCKED" = 1 ] && [ "${LOCK_OWNER:-$$}" = "$$" ]; then
        drop_lock "$RUN/lock"
    fi
    LOCKED=""
    return 0
}

trap 'unlock' EXIT

read_int() {
    local v
    [ -r "$1" ] || { echo "${2:-0}"; return; }
    read -r v < "$1" 2>/dev/null || { echo "${2:-0}"; return; }
    case "$v" in ''|*[!0-9]*) echo "${2:-0}" ;; *) echo "$v" ;; esac
}

uptime_s() { awk '{print int($1); ok=1} END {if (!ok) exit 1}' /proc/uptime 2>/dev/null || date +%s; }
mark_mono() { uptime_s > "$1"; }

mono_age() {
    local t now d
    [ -s "$1" ] || { echo 999999999; return; }
    t=$(read_int "$1" "")
    [ -n "$t" ] || { echo 999999999; return; }
    now=$(uptime_s)
    d=$((now - t))
    if [ "$d" -lt 0 ]; then echo 999999999; else echo "$d"; fi
}

put() {
    local tmp="$2.tmp.$$"
    if cmp -s "$1" "$2" 2>/dev/null; then rm -f "$1"; return 0; fi
    cp "$1" "$tmp" && { [ ! -x "$1" ] || chmod 755 "$tmp"; } && mv -f "$tmp" "$2" && rm -f "$1" || { rm -f "$tmp" "$1"; return 1; }
}

age() {
    local t now d
    t=$(date -r "$1" +%s 2>/dev/null || stat -c %Y "$1" 2>/dev/null) || { echo 999999999; return; }
    case "$t" in ''|*[!0-9]*) echo 999999999; return ;; esac
    now=$(date +%s)
    d=$((now - t))
    if [ "$d" -lt 0 ]; then echo 999999999; else echo "$d"; fi
}

clock_ok() {
    local y
    y=$(date +%Y 2>/dev/null)
    case "$y" in ''|*[!0-9]*) return 1 ;; esac
    [ "$y" -ge 2025 ]
}

run_bounded() {
    local secs=$1 pid i=0
    shift
    if command -v timeout >/dev/null 2>&1; then
        timeout "$secs" "$@" >/dev/null 2>&1
        return $?
    fi
    "$@" >/dev/null 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null && [ "$i" -lt "$secs" ]; do
        sleep 1; i=$((i + 1))
    done
    if kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || :
        sleep 1
        kill -9 "$pid" 2>/dev/null || :
        return 124
    fi
    wait "$pid" 2>/dev/null
}

ensure_clock() {
    clock_ok && return 0
    if command -v ntpd >/dev/null 2>&1; then
        run_bounded 10 ntpd -n -q -p pool.ntp.org || run_bounded 10 ntpd -n -q -p 1.ru.pool.ntp.org || :
    elif command -v ntpclient >/dev/null 2>&1; then
        run_bounded 10 ntpclient -s -h pool.ntp.org || :
    fi
    clock_ok || warn "системное время роутера не синхронизировано ($(date 2>/dev/null)) — TLS/VPN могут не работать"
}

updated_file() { if [ -f "$CONF/updated" ] && [ -s "$RUN/updated" ]; then echo "$RUN/updated"; else echo "$CONF/updated"; fi; }
subinfo_file() { if [ -s "$RUN/subinfo" ]; then echo "$RUN/subinfo"; else echo "$CONF/subinfo"; fi; }
servers_file() { if [ -s "$CONF/live.servers" ]; then echo "$CONF/live.servers"; else echo "$CONF/server/.servers"; fi; }

valid_sub_url() {
    [ -n "$1" ] || return 1
    printf '%s\n' "$1" | awk 'NR == 1 && /^https:\/\/[A-Za-z0-9.-]+(:[0-9]+)?\/[A-Za-z0-9._~\/%+=?&:@,#-]+$/ { ok = 1 } END { exit !(NR == 1 && ok) }'
}

valid_proxy_uri() {
    [ -n "$1" ] || return 1
    printf '%s\n' "$1" | awk 'NR == 1 && tolower($0) ~ /^(vless|hysteria2|hy2|trojan|ss|vmess):\/\// && !/[[:cntrl:]]/ && length($0) >= 12 { ok = 1 } END { exit !(NR == 1 && ok) }'
}

valid_remote_source() {
    valid_sub_url "$1" || valid_proxy_uri "$1"
}

valid_source() {
    valid_remote_source "$1" || { [ -f "$1" ] && [ -s "$1" ]; }
}

valid_ref() {
    [ -n "$1" ] || return 1
    printf '%s\n' "$1" | awk 'NR == 1 && length >= 3 && length <= 64 && /^[A-Za-z0-9_-]+$/ && $0 != "ref_" { ok = 1 } END { exit !(NR == 1 && ok) }'
}

trial_url() {
    local r
    r=$(cat "$CONF/ref" 2>/dev/null | tr -d '\r\n')
    if [ -n "$r" ] && valid_ref "$r"; then
        case "$r" in
            ref_*) echo "${TRIAL_URL_BASE}?start=${r}" ;;
            *)     echo "${PARTNER_URL_BASE}/${r}" ;;
        esac
    else
        echo "${TRIAL_URL_BASE}?start=s_router__m_ui"
    fi
}

valid_cgi_host() {
    [ -n "$1" ] || return 1
    printf '%s\n' "$1" | awk '
        function ipv4(s,   a, n, i) {
            if (s !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) return 0
            n = split(s, a, ".")
            if (n != 4) return 0
            for (i = 1; i <= 4; i++) if (length(a[i]) > 3 || a[i] + 0 > 255) return 0
            return 1
        }
        function ipv6(s,   a, n, i, d, parts) {
            if (s !~ /^[0-9a-f:]+$/ || index(s, ":") == 0 || index(s, ":::") > 0) return 0
            d = split(s, parts, "::")
            if (d > 2) return 0
            n = split(s, a, ":")
            if (d == 1 && n != 8) return 0
            if (d == 2 && n > 8) return 0
            for (i = 1; i <= n; i++) if (a[i] != "" && (length(a[i]) > 4 || a[i] !~ /^[0-9a-f]+$/)) return 0
            return 1
        }
        function port_ok(p) { return (p ~ /^[0-9]+$/ && length(p) <= 5 && p + 0 >= 1 && p + 0 <= 65535) }
        NR == 1 {
            raw = tolower($0)
            if (substr(raw, 1, 1) == "[") {
                rb = index(raw, "]")
                if (rb < 3) next
                h = substr(raw, 2, rb - 2)
                rest = substr(raw, rb + 1)
                if (rest != "" && (substr(rest, 1, 1) != ":" || !port_ok(substr(rest, 2)))) next
                if (ipv6(h)) ok = 1
                next
            }
            c = index(raw, ":")
            if (c > 0) {
                h = substr(raw, 1, c - 1); p = substr(raw, c + 1)
                if (!port_ok(p)) next
            } else {
                h = raw
            }
            if (ipv4(h) || h == "localhost" || h == "my.keenetic.net" \
                || h == "router.asus.com" || h == "asusrouter.com" || h == "openwrt.lan" \
                || h ~ /^[a-z0-9-]+\.(lan|local|home\.arpa)$/ \
                || h ~ /^[a-z0-9-]+\.(keenetic\.(pro|link|io|name|net)|netcraze\.(pro|link))$/) ok = 1
        }
        END { exit !(NR == 1 && ok) }'
}

ping_url() {
    local u
    u=$(jq -r '.ping_url // empty' "$(subinfo_file)" 2>/dev/null)
    case "$u" in http://*|https://*) echo "$u" ;; *) echo "$PING_URL_DEFAULT" ;; esac
}

xray_up() {
    local p
    if ! is_xkeen_mode; then [ -n "$(owned_xray_pids)" ]; return; fi
    for p in $(pidof xray 2>/dev/null); do
        [ "$(awk '{print $3}' "/proc/$p/stat" 2>/dev/null)" != Z ] && return 0
    done
    return 1
}

port_open() {
    cat /proc/net/tcp /proc/net/tcp6 2>/dev/null | awk -v p="$(printf ':%04X' "$1")" '$4 == "0A" && $2 ~ (p "$") { ok=1; exit } END { exit !ok }'
}

udp_open() {
    cat /proc/net/udp /proc/net/udp6 2>/dev/null | awk -v p="$(printf ':%04X' "$1")" '$4 == "07" && $2 ~ (p "$") { ok=1; exit } END { exit !ok }'
}

via_vpn() {
    [ ! -f "$CONF/off" ] && [ ! -f "$CONF/pending" ] && xray_up && port_open "$SOCKS_PORT"
}

fetch() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 1 --retry-max-time 30 --connect-timeout 10 -m 75 -o "$2" "$1" && return 0
        via_vpn && curl -fsSL --connect-timeout 10 -m 75 --socks5-hostname "127.0.0.1:$SOCKS_PORT" -o "$2" "$1"
    else
        wget -q -T 60 -O "$2" "$1"
    fi
}

wait_core() {
    local i=0 max=${1:-30}
    sleep 2
    while [ "$i" -lt "$max" ]; do
        xray_up && port_open "$SOCKS_PORT" && { sleep 2; xray_up && return 0; }
        sleep 1; i=$((i + 1))
    done
    return 1
}

version_lt() {
    [ "$1" = "$2" ] && return 1
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | head -n1)" = "$1" ]
}

sums_ok() {
    local want
    want=$(awk -v n="$2" '$2==n {print $1}' "$RUN/SHA256SUMS" 2>/dev/null)
    [ -n "$want" ] && [ "$want" = "$(sha256sum "$1" 2>/dev/null | awk '{print $1}')" ]
}

sums_check() {
    sums_ok "$1" "$2" || die "$2: не совпала контрольная сумма (sha256)"
}

fetch_sums() {
    fetch "$BASE_URL/SHA256SUMS" "$RUN/SHA256SUMS" || die "нет связи с $BASE_URL"
}

is_xkeen_mode() {
    [ "$PLATFORM" = keenetic ] && [ "$KEENETIC_MODE" = xkeen ]
}

bundle_target() {
    if is_xkeen_mode; then echo keenetic; else echo openwrt; fi
}

can_manage_devices() {
    ! is_xkeen_mode && [ "$PLATFORM" != mikrotik ]
}

detect_platform() {
    FW_BACKEND=nft
    KEENETIC_MODE=""
    INIT_SYS=""
    if [ -f /etc/syncvpn/.mikrotik ] || [ "${SYNCVPN_CONTAINER:-}" = mikrotik ]; then
        PLATFORM=mikrotik
        CONF=/etc/syncvpn
        XCONF=$CONF/xray
        ASSET=$CONF
        BIN=/usr/local/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=$RUN
        JOURNAL=$RUN/access.log
        CRONTAB=/etc/crontabs/root
        UI_DIR=/usr/local/share/syncvpn-ui
        DNS_PORT=53
        FW_BACKEND=tun
        INIT_SYS=container
    elif [ -f /etc/openwrt_release ]; then
        PLATFORM=openwrt
        CONF=/etc/syncvpn
        XCONF=$CONF/xray
        ASSET=$CONF
        BIN=/usr/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=$RUN
        JOURNAL=$RUN/access.log
        CRONTAB=/etc/crontabs/root
        UI_DIR=/www/syncvpn-ui
        if command -v fw4 >/dev/null 2>&1 || { command -v nft >/dev/null 2>&1 && ! [ -x /sbin/fw3 ]; }; then
            FW_BACKEND=nft
        else
            FW_BACKEND=ipt
        fi
    elif [ -d /opt/etc/ndm ] || [ -x /opt/sbin/xkeen ]; then
        PLATFORM=keenetic
        CONF=/opt/etc/syncvpn
        BIN=/opt/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=/opt/tmp/syncvpn
        JOURNAL=$RUN/access.log
        CRONTAB=/opt/var/spool/cron/crontabs/root
        UI_DIR=/opt/share/syncvpn-ui
        KEENETIC_MODE=$(cat "$CONF/keenetic_mode" 2>/dev/null || :)
        if [ -z "$KEENETIC_MODE" ]; then
            if [ -x /opt/sbin/xkeen ] && [ -x /opt/etc/init.d/S05xkeen ]; then
                KEENETIC_MODE=xkeen
            else
                KEENETIC_MODE=standalone
            fi
        fi
        if [ "$KEENETIC_MODE" = xkeen ]; then
            XCONF=/opt/etc/xray/configs
            ASSET=/opt/etc/xray/dat
        else
            XCONF=$CONF/xray
            ASSET=$CONF
        fi
        FW_BACKEND=ipt
        if command -v nft >/dev/null 2>&1 && ! command -v iptables >/dev/null 2>&1; then FW_BACKEND=nft; fi
    elif [ -d /jffs ] && command -v nvram >/dev/null 2>&1 && { command -v cru >/dev/null 2>&1 || [ -d /jffs/scripts ]; }; then
        PLATFORM=merlin
        CONF=/opt/etc/syncvpn
        XCONF=$CONF/xray
        ASSET=$CONF
        BIN=/opt/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=/opt/tmp/syncvpn
        JOURNAL=$RUN/access.log
        CRONTAB=""
        UI_DIR=/opt/share/syncvpn-ui
        FW_BACKEND=ipt
    elif [ -d /etc/storage ] && command -v nvram >/dev/null 2>&1 && [ -d /opt ]; then
        PLATFORM=padavan
        CONF=/opt/etc/syncvpn
        XCONF=$CONF/xray
        ASSET=$CONF
        BIN=/opt/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=/opt/tmp/syncvpn
        JOURNAL=$RUN/access.log
        CRONTAB=/opt/var/spool/cron/crontabs/root
        UI_DIR=/opt/share/syncvpn-ui
        FW_BACKEND=ipt
    elif [ "$(uname -s 2>/dev/null)" = Linux ]; then
        PLATFORM=linux
        CONF=/etc/syncvpn
        XCONF=$CONF/xray
        ASSET=$CONF
        BIN=/usr/local/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=$RUN
        JOURNAL=$RUN/access.log
        if [ -f /etc/alpine-release ]; then CRONTAB=/etc/crontabs/root
        else CRONTAB=/etc/cron.d/syncvpn; fi
        UI_DIR=/usr/local/share/syncvpn-ui
        if command -v nft >/dev/null 2>&1; then FW_BACKEND=nft; else FW_BACKEND=ipt; fi
        if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then INIT_SYS=systemd
        elif command -v rc-service >/dev/null 2>&1; then INIT_SYS=openrc
        else INIT_SYS=direct; fi
    else
        die "платформа не поддерживается (нужен OpenWrt, Keenetic, Asuswrt-Merlin, Padavan или Linux)"
    fi

    local private_dir
    for private_dir in "$CONF" "$RUN" "$DL"; do
        [ ! -L "$private_dir" ] && mkdir -p "$private_dir" && chmod 700 "$private_dir" || die "не удалось защитить $private_dir"
    done
    for _p in /opt/sbin /opt/bin /usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin; do
        [ -d "$_p" ] || continue
        case ":$PATH:" in *":$_p:"*) ;; *) PATH="${PATH:+$PATH:}$_p" ;; esac
    done
    export PATH

    if [ "$DL" != "$RUN" ] && [ -f "$DL/events.log" ]; then
        cat "$DL/events.log" >> "$RUN/events.log" 2>/dev/null && rm -f "$DL/events.log"
        for _f in ping.json check; do [ -f "$DL/$_f" ] && { [ -f "$RUN/$_f" ] || mv -f "$DL/$_f" "$RUN/$_f"; }; done
    fi
    XBIN=$(xray_path)
}

xray_path() {
    if is_xkeen_mode; then echo /opt/sbin/xray; return; fi
    if [ -f "$CONF/xray_path" ]; then cat "$CONF/xray_path"; return; fi
    case "$PLATFORM" in
        keenetic|merlin|padavan|linux) echo "$CONF/bin/xray" ;;
        mikrotik) echo /usr/local/bin/xray ;;
        *) echo /usr/bin/xray ;;
    esac
}

detect_arch() {
    local a=""
    if [ "$PLATFORM" = openwrt ]; then
        . /etc/openwrt_release 2>/dev/null
        a=$DISTRIB_ARCH
    elif command -v opkg >/dev/null 2>&1; then
        a=$(opkg print-architecture 2>/dev/null | awk '$1=="arch" && $2!="all" && $2!="noarch" {print $2}' | tail -n1)
    fi
    [ -n "$a" ] || a=$(uname -m)
    case "$a" in
        mipsel*|mipsle*) echo mipsle-sf ;;
        mips64*) die "архитектура $a пока не поддерживается" ;;
        mips*) echo mips-sf ;;
        aarch64*|arm64*) echo arm64 ;;
        arm_arm1176*|armv6*) echo armv6 ;;
        arm_arm926*|arm_xscale*|armv5*) echo armv5 ;;
        arm*) echo armv7 ;;
        x86_64*|amd64*) echo amd64 ;;
        i386*|i686*|x86*) echo 386 ;;
        riscv64*) echo riscv64 ;;
        *) die "неизвестная архитектура $a" ;;
    esac
}

lan_ifaces() {
    local saved d
    saved=$(tr '\n,' '  ' 2>/dev/null < "$CONF/lan_if" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/[[:space:]]\+/ /g')
    if [ -n "$saved" ]; then echo "$saved"; return 0; fi
    case "$PLATFORM" in
        openwrt) echo br-lan ;;
        keenetic) echo br0 ;;
        merlin|padavan)
            d=$(nvram get lan_ifname 2>/dev/null)
            echo "${d:-br0}" ;;
        linux)
            local wan
            wan=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
            d=$(ip -4 route show 2>/dev/null | awk -v w="$wan" '$1 ~ /^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[01])\.)/ && $2 == "dev" && $3 != "" && $3 != w && $3 !~ /^(docker|veth|tun|lo)/ {print $3; exit}')
            echo "${d:-br0}" ;;
        mikrotik) echo eth0 ;;
    esac
}

lan_ip() {
    local ifs i ip
    if [ "$PLATFORM" = openwrt ]; then
        ip=$(uci -q get network.lan.ipaddr 2>/dev/null | awk '{print $1}' | cut -d/ -f1)
        [ -n "$ip" ] && { echo "$ip"; return 0; }
    elif [ "$PLATFORM" = merlin ] || [ "$PLATFORM" = padavan ]; then
        ip=$(nvram get lan_ipaddr 2>/dev/null)
        [ -n "$ip" ] && { echo "$ip"; return 0; }
    fi
    ifs=$(lan_ifaces)
    for i in $ifs; do
        ip=$(ip -4 addr show "$i" 2>/dev/null | awk '/inet / {split($2, a, "/"); print a[1]; exit}')
        [ -n "$ip" ] && { echo "$ip"; return 0; }
    done
    return 1
}

hwid() {
    local m h r model i
    [ -s "$CONF/hwid" ] && { cat "$CONF/hwid"; return; }
    if [ "$PLATFORM" = openwrt ] && [ -f /etc/config/netshift ]; then
        h=$(uci -q show netshift 2>/dev/null | sed -n "s/^netshift\.[^.]*\.subscription_hwid='\(.*\)'$/\1/p" | head -n1)
        if [ -z "$h" ]; then
            if [ -f /sys/class/net/eth0/address ]; then m=$(cat /sys/class/net/eth0/address)
            else m=$(cat /sys/class/net/br-lan/address 2>/dev/null || :); fi
            model=$(cat /tmp/sysinfo/model 2>/dev/null || :)
            r=$(printf '%s-%s' "$m" "${model:-OpenWrt Router}" | md5sum | cut -c1-16)
            h="$(echo "$r" | cut -c1-4)-$(echo "$r" | cut -c5-8)-$(echo "$r" | cut -c9-12)-$(echo "$r" | cut -c13-16)"
        fi
        echo "$h"; return
    fi
    for i in $(lan_ifaces) br-lan br0 eth0 end0 enp1s0; do
        m=$(cat "/sys/class/net/$i/address" 2>/dev/null || :)
        [ -n "$m" ] && [ "$m" != "00:00:00:00:00:00" ] && { echo "$m" | tr -d ':' | tr 'abcdef' 'ABCDEF'; return; }
    done
    if [ -r /etc/machine-id ]; then
        cut -c1-16 /etc/machine-id | tr 'abcdef' 'ABCDEF'
        return
    fi
    die "не найден MAC LAN-интерфейса"
}

mem_kb() { awk '/^MemTotal:/ {print $2; ok=1} END {if (!ok) print 0}' /proc/meminfo 2>/dev/null || echo 0; }

edition_set() {
    local e
    e=$(cat "$CONF/edition" 2>/dev/null || :)
    case "$e" in full|lite) echo "$e" ;; *) echo auto ;; esac
}

edition() {
    local e kb
    e=$(edition_set)
    [ "$e" != auto ] && { echo "$e"; return; }
    kb=$(mem_kb)
    if [ "${kb:-0}" -lt $LITE_RAM_KB ]; then echo lite; else echo full; fi
}

check_memory() {
    local kb
    kb=$(mem_kb)
    [ "${kb:-0}" -ge $MIN_RAM_KB ] && return 0
    [ "$SYNCVPN_FORCE" = 1 ] && { warn "памяти $(( ${kb:-0} / 1024 )) МБ — ставлю по SYNCVPN_FORCE=1"; return 0; }
    die "у роутера $(( ${kb:-0} / 1024 )) МБ памяти, нужно от 128 МБ (обойти: SYNCVPN_FORCE=1)"
}

go_env() {
    local kb
    kb=$(mem_kb)
    if [ "$(edition)" = lite ]; then
        echo "GOMEMLIMIT=$(awk -v k="${kb:-131072}" 'BEGIN { m = int(k / 5120); print (m < 24 ? 24 : m) }')MiB GOGC=50"
    else
        echo "GOMEMLIMIT=$(awk -v k="${kb:-262144}" 'BEGIN { m = int(k / 2048); print (m < 64 ? 64 : m) }')MiB"
    fi
}

device_info() {
    local info
    case "$PLATFORM" in
        openwrt)
            . /etc/openwrt_release 2>/dev/null
            DEV_OS="OpenWrt"
            DEV_OS_VER="${DISTRIB_RELEASE:-unknown}"
            DEV_MODEL=$(cat /tmp/sysinfo/model 2>/dev/null || :) ;;
        keenetic)
            info=$(ndmc -c 'show version' 2>/dev/null)
            DEV_OS="Keenetic OS"
            DEV_OS_VER=$(echo "$info" | awk '/title:/ {print $2}')
            DEV_MODEL=$(echo "$info" | awk -F': ' '/model:/ {print $2}') ;;
        merlin)
            DEV_OS="Asuswrt-Merlin"
            DEV_OS_VER=$(nvram get buildno 2>/dev/null)
            DEV_MODEL=$(nvram get productid 2>/dev/null) ;;
        padavan)
            DEV_OS="Padavan"
            DEV_OS_VER=$(nvram get firmver_sub 2>/dev/null)
            DEV_MODEL=$(nvram get productid 2>/dev/null) ;;
        mikrotik)
            DEV_OS="MikroTik RouterOS"
            DEV_OS_VER="7"
            DEV_MODEL="MikroTik-Container" ;;
        *)
            DEV_OS="Linux"
            DEV_OS_VER=$(uname -r 2>/dev/null)
            DEV_MODEL=$(cat /sys/firmware/devicetree/base/model 2>/dev/null | tr -d '\0')
            [ -n "$DEV_MODEL" ] || DEV_MODEL=$(hostname 2>/dev/null) ;;
    esac
    DEV_MODEL=$(echo "${DEV_MODEL:-router}" | tr ' ()' '---' | tr -cd 'A-Za-z0-9._-')
}

xray_version() {
    local m k v e
    [ -x "$XBIN" ] || return 1
    m=$(date -r "$XBIN" +%s 2>/dev/null)
    if [ -n "$m" ] && [ -f "$RUN/xray_ver" ] && read -r k v e < "$RUN/xray_ver" && [ "$k" = "$XBIN:$m" ] && [ -n "$v" ] && [ -n "$e" ]; then
        echo "$v"; return 0
    fi
    set -- $("$XBIN" version 2>/dev/null | head -n1)
    v=$2
    case "$*" in *syncvpn-lite*) e=lite ;; *) e=full ;; esac
    [ -n "$v" ] && [ -n "$m" ] && echo "$XBIN:$m $v $e" > "$RUN/xray_ver"
    echo "$v"
}

core_edition() {
    xray_version >/dev/null || return 1
    awk '{print $3}' "$RUN/xray_ver" 2>/dev/null
}

PKG_CMD="opkg install"
pkg_add() {
    if command -v apk >/dev/null 2>&1; then
        PKG_CMD="apk add"
        [ -n "$PKG_UPDATED" ] || { apk update >/dev/null 2>&1; PKG_UPDATED=1; }
        apk add "$@" >/dev/null 2>&1
    elif command -v opkg >/dev/null 2>&1; then
        PKG_CMD="opkg install"
        [ -n "$PKG_UPDATED" ] || { opkg update >/dev/null 2>&1; PKG_UPDATED=1; }
        opkg install "$@" >/dev/null 2>&1
    elif command -v apt-get >/dev/null 2>&1; then
        PKG_CMD="apt-get install -y"
        [ -n "$PKG_UPDATED" ] || { apt-get update -qq >/dev/null 2>&1; PKG_UPDATED=1; }
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@" >/dev/null 2>&1
    else
        return 1
    fi
}

pkg_cleanup() {
    # Не очищаем общий кэш пакетов хоста.
    PKG_UPDATED=""
    return 0
}

ip_ok() {
    ip rule list >/dev/null 2>&1 || return 1
    # iproute2 возвращает ошибку для ещё не созданной таблицы.
    ip -4 route show table main >/dev/null 2>&1
}

ensure_packages() {
    local need="" p
    [ "$PLATFORM" = mikrotik ] && return 0
    case "$PLATFORM" in
        keenetic|merlin|padavan)
            [ "$PLATFORM" = merlin ] && [ "$(nvram get jffs2_scripts 2>/dev/null)" != 1 ] && \
                die "включите JFFS custom scripts: Веб-интерфейс ASUS → Администрирование → Система → Enable JFFS custom scripts → Применить"
            command -v opkg >/dev/null 2>&1 || die "нужен Entware (opkg)"
            for p in curl jq; do
                command -v "$p" >/dev/null 2>&1 || need="$need $p"
            done
            if ! is_xkeen_mode; then
                command -v iptables >/dev/null 2>&1 || need="$need iptables"
                ip_ok || need="$need ip-full"
            fi
            [ -n "$need" ] && { say "ставлю пакеты:$need"; pkg_add $need || die "не поставились пакеты:$need"; }
            return 0 ;;
        linux)
            ip_ok || need="$need iproute2"
            if command -v apt-get >/dev/null 2>&1; then
                command -v cron >/dev/null 2>&1 || need="$need cron"
                command -v pidof >/dev/null 2>&1 || need="$need sysvinit-utils"
            fi
            for p in curl jq; do
                command -v "$p" >/dev/null 2>&1 || need="$need $p"
            done
            if [ "$FW_BACKEND" = nft ]; then
                command -v nft >/dev/null 2>&1 || need="$need nftables"
            else
                command -v iptables >/dev/null 2>&1 || need="$need iptables"
            fi
            [ -n "$need" ] && { say "ставлю пакеты:$need"; pkg_add $need || die "не поставились пакеты:$need"; }
            return 0 ;;
    esac

    command -v curl >/dev/null 2>&1 || need="$need curl"
    command -v jq >/dev/null 2>&1 || need="$need jq"
    if [ "$FW_BACKEND" = nft ]; then
        fw_probe_nft_tproxy || need="$need kmod-nft-tproxy"
        ip_ok || need="$need ip-full"
    else
        command -v iptables >/dev/null 2>&1 || need="$need iptables"
        fw_probe_ipt_tproxy || need="$need iptables-mod-tproxy kmod-ipt-tproxy"
        ip_ok || need="$need ip-full"
    fi
    if [ -n "$need" ]; then
        say "ставлю пакеты:$need"
        pkg_add $need || warn "часть пакетов не поставилась ($need) — проверю доступный режим перехвата"
    fi
    command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || die "нужны curl и jq ($PKG_CMD curl jq)"
    [ "$(edition)" = lite ] && lite_packages
    pkg_cleanup
}

lite_packages() {
    local need="" sw
    [ "$PLATFORM" = openwrt ] || return 0
    sw=$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null)
    grep -q ' loop$' /proc/devices 2>/dev/null || modprobe loop 2>/dev/null
    grep -q ' loop$' /proc/devices 2>/dev/null || need="$need kmod-loop"
    if [ "$sw" = 0 ] && [ ! -x /etc/init.d/zram ]; then need="$need zram-swap"; fi
    if [ -n "$need" ]; then
        say "лёгкий режим: ставлю$need"
        if pkg_add $need; then
            for p in $need; do echo "$p" >> "$CONF/added_pkgs"; done
        else warn "не поставилось:$need — работаю без них"; fi
    fi
    grep -q ' loop$' /proc/devices 2>/dev/null || modprobe loop 2>/dev/null
    if [ -x /etc/init.d/zram ] && [ "$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null)" = 0 ]; then
        if grep -qxF zram-swap "$CONF/added_pkgs" 2>/dev/null; then
            /etc/init.d/zram enable 2>/dev/null; /etc/init.d/zram start >/dev/null 2>&1
        fi
    fi
    [ "$sw" = 0 ] && [ "$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null)" != 0 ] && ev "лёгкий режим: включён zram-swap"
    return 0
}

loop_ok() {
    grep -q ' loop$' /proc/devices 2>/dev/null || modprobe loop 2>/dev/null
    grep -q ' loop$' /proc/devices 2>/dev/null && grep -q squashfs /proc/filesystems 2>/dev/null
}

core_mount() {
    if ! awk -v m="$2" '$2 == m { f = 1 } END { exit !f }' /proc/mounts; then
        mkdir -p "$2" && mount -t squashfs -o loop,ro "$1" "$2" 2>/dev/null || { rmdir "$2" 2>/dev/null; return 1; }
    fi
    [ -x "$2/xray" ] || { umount "$2" 2>/dev/null; rmdir "$2" 2>/dev/null; return 1; }
    echo "$2/xray"
}

core_drop_old() {
    local mp f
    for mp in $(awk '$3 == "squashfs" {print $2}' /proc/mounts | grep "^$RUN/core-"); do
        [ "$mp/xray" = "$XBIN" ] && continue
        umount -l "$mp" 2>/dev/null; rmdir "$mp" 2>/dev/null
    done
    for f in "$CONF"/xray-*.sqfs "$RUN"/xray-*.sqfs; do
        [ -f "$f" ] && [ "$f" != "$(cat "$CONF/xray_sqfs" 2>/dev/null)" ] && rm -f "$f"
    done
    [ "$XBIN" != "$RUN/xray" ] && rm -f "$RUN/xray"
    [ "$XBIN" != "$CONF/xray-core" ] && rm -f "$CONF/xray-core"
    if [ "$1" = /usr/bin/xray ] && [ "$XBIN" != /usr/bin/xray ] && [ -f "$CONF/xray_ours" ]; then
        rm -f /usr/bin/xray "$CONF/xray_ours"
    fi
    return 0
}

install_core_sqfs() {
    local img x fsz
    say "качаю ядро Xray $XRAY_VERSION (лёгкое, squashfs)…"
    fetch "$BASE_URL/$1.sqfs" "$DL/xray.sqfs.new" || { rm -f "$DL/xray.sqfs.new"; return 1; }
    sums_ok "$DL/xray.sqfs.new" "$1.sqfs" || { rm -f "$DL/xray.sqfs.new"; warn "$1.sqfs: ошибка sha256"; return 1; }
    fsz=$(wc -c < "$DL/xray.sqfs.new" 2>/dev/null); case "$fsz" in ''|*[!0-9]*) fsz=0 ;; esac
    if [ "${2:-0}" -gt $((fsz / 1024 + 1024)) ]; then img=$CONF/xray-$XRAY_VERSION.sqfs
    else img=$RUN/xray-$XRAY_VERSION.sqfs; fi
    put "$DL/xray.sqfs.new" "$img" || return 1
    if ! x=$(core_mount "$img" "$RUN/core-$XRAY_VERSION") || ! "$x" version >/dev/null 2>&1; then
        umount "$RUN/core-$XRAY_VERSION" 2>/dev/null; rmdir "$RUN/core-$XRAY_VERSION" 2>/dev/null; rm -f "$img"
        return 1
    fi
    echo "$x" > "$CONF/xray_path"; echo "$img" > "$CONF/xray_sqfs"
    XBIN=$x; rm -f "$RUN/xray_ver"
    core_drop_old "$3"
    say "ядро: $(xray_version) ($(core_edition)) → $img"
}

try_download_xray() {
    local arch=$1 ed=$2 name
    if [ "$ed" = lite ]; then name="xray-lite-$XRAY_VERSION-$arch"; else name="xray-$XRAY_VERSION-$arch"; fi
    say "качаю ядро Xray $XRAY_VERSION ($arch, $ed)…"
    fetch "$BASE_URL/$name.gz" "$DL/xray.gz" || return 1
    sums_ok "$DL/xray.gz" "$name.gz" || { rm -f "$DL/xray.gz"; return 1; }
    gzip -dc "$DL/xray.gz" > "$DL/xray.new" && chmod 755 "$DL/xray.new" || { rm -f "$DL/xray.gz" "$DL/xray.new"; return 1; }
    rm -f "$DL/xray.gz"
    "$DL/xray.new" version >/dev/null 2>&1 || { rm -f "$DL/xray.new"; return 2; }
    return 0
}

install_xray() {
    local ed cur ced arch name dst free_kb old_kb avail_kb sz fsz was rc
    ed=$(edition)
    cur=$(xray_version || :); ced=$(core_edition || :)
    if [ "$PLATFORM" = openwrt ] && [ "$(xray_path)" = /usr/bin/xray ] && [ ! -f "$CONF/xray_ours" ]; then cur=""; fi
    if [ -n "$cur" ] && [ "$ced" = "$ed" ] && ! version_lt "$cur" "$XRAY_VERSION"; then return 0; fi
    arch=$(detect_arch) || return 1
    if [ "$ed" = lite ]; then name="xray-lite-$XRAY_VERSION-$arch"; else name="xray-$XRAY_VERSION-$arch"; fi
    fetch_sums || return 1
    if [ "$PLATFORM" = openwrt ]; then
        was=$(cat "$CONF/xray_path" 2>/dev/null || :)
        free_kb=$(df -Pk /usr/bin 2>/dev/null | awk 'END {print $4}')
        case "$free_kb" in ''|*[!0-9]*) free_kb=0 ;; esac
        old_kb=0
        if [ -f "$CONF/xray_ours" ] && [ -f /usr/bin/xray ]; then
            fsz=$(wc -c < /usr/bin/xray 2>/dev/null); case "$fsz" in ''|*[!0-9]*) fsz=0 ;; esac
            old_kb=$((fsz / 1024))
        fi
        avail_kb=$((free_kb + old_kb))
        if [ "$ed" = lite ] && [ "$avail_kb" -lt 36864 ] && grep -q "  $name.sqfs\$" "$RUN/SHA256SUMS" && loop_ok; then
            install_core_sqfs "$name" "$avail_kb" "$was" && return 0
            warn "squashfs не подключился — ставлю ядро файлом"
        fi
    fi
    rc=0; try_download_xray "$arch" "$ed" || rc=$?
    if [ "$rc" -eq 2 ] && [ "$arch" = armv7 ]; then
        warn "armv7 не запустился — пробую armv5"
        rc=0; try_download_xray armv5 "$ed" || rc=$?
    fi
    [ "$rc" -eq 0 ] || { warn "не удалось скачать или запустить ядро Xray ($arch)"; return 1; }

    case "$PLATFORM" in
        openwrt)
            fsz=$(wc -c < "$DL/xray.new" 2>/dev/null); case "$fsz" in ''|*[!0-9]*) fsz=0 ;; esac
            sz=$((fsz / 1024 + 4096))
            if [ "${avail_kb:-0}" -le "$sz" ]; then dst=$RUN/xray
            elif [ -e /usr/bin/xray ] && [ ! -f "$CONF/xray_ours" ]; then dst=$CONF/bin/xray
            else dst=/usr/bin/xray; fi ;;
        keenetic|merlin|padavan|linux)
            if is_xkeen_mode; then dst=/opt/sbin/xray
            else dst=$CONF/bin/xray; fi ;;
        mikrotik) dst=/usr/local/bin/xray ;;
    esac

    mkdir -p "$(dirname "$dst")"
    if [ "$dst" = "$RUN/xray" ]; then
        mv -f "$DL/xray.new" "$dst" || { rm -f "$DL/xray.new"; return 1; }
    else
        cp "$DL/xray.new" "$dst.tmp.$$" && chmod 755 "$dst.tmp.$$" && mv -f "$dst.tmp.$$" "$dst" && rm -f "$DL/xray.new" \
            || { rm -f "$dst.tmp.$$" "$DL/xray.new"; return 1; }
    fi
    XBIN=$dst; rm -f "$RUN/xray_ver"
    if [ "$PLATFORM" = openwrt ]; then
        echo "$dst" > "$CONF/xray_path"; rm -f "$CONF/xray_sqfs"
        core_drop_old "$was"
        [ "$dst" = /usr/bin/xray ] && touch "$CONF/xray_ours" || rm -f "$CONF/xray_ours"
    elif ! is_xkeen_mode; then
        echo "$dst" > "$CONF/xray_path"
    fi
    say "ядро: $(xray_version) ($(core_edition)) → $dst"
}

install_geo() {
    local f="$ASSET/$GEO_FILE"
    if [ -s "$f" ] && [ "$(age "$f")" -lt 604800 ] && [ "$1" != force ]; then return 0; fi
    fetch_sums
    fetch "$BASE_URL/$GEO_FILE" "$RUN/geo.dat" || { [ -s "$f" ] && return 0; die "не скачался $GEO_FILE"; }
    sums_check "$RUN/geo.dat" "$GEO_FILE"
    mkdir -p "$ASSET" && put "$RUN/geo.dat" "$f"
}

xkeen_installed() {
    [ -x /opt/sbin/xkeen ] && [ -f /opt/sbin/.xkeen/import.sh ] && [ -x /opt/etc/init.d/S05xkeen ]
}

install_xkeen() {
    local d="$DL/xkeen" u ok="" sd
    say "ставлю XKeen…"
    command -v tar >/dev/null 2>&1 || opkg install tar >/dev/null 2>&1
    fetch_sums
    rm -rf "$d" && mkdir -p "$d/x"
    for u in "$BASE_URL/xkeen.tar.gz" https://github.com/jameszeroX/XKeen/releases/latest/download/xkeen.tar.gz; do
        fetch "$u" "$d/xkeen.tar.gz" 2>/dev/null && sums_ok "$d/xkeen.tar.gz" xkeen.tar.gz \
            && tar -tzf "$d/xkeen.tar.gz" >/dev/null 2>&1 && { ok=1; break; }
    done
    [ -n "$ok" ] || return 1
    tar -xzf "$d/xkeen.tar.gz" -C "$d/x" || return 1
    [ -f "$d/x/xkeen" ] || return 1
    if [ -d "$d/x/_xkeen" ]; then sd="$d/x/_xkeen"; else sd="$d/x/.xkeen"; fi
    [ -d "$sd" ] || return 1
    mv -f "$d/x/xkeen" /opt/sbin/xkeen && rm -rf /opt/sbin/.xkeen /opt/sbin/_xkeen && mv "$sd" /opt/sbin/.xkeen
    chmod +x /opt/sbin/xkeen
    printf '1\n1\n1\n' | XKEEN_FOREGROUND=1 /opt/sbin/xkeen -io >"$RUN/xkeen-install.log" 2>&1
    rm -rf "$d"
    xkeen_installed
}

hosts_tsv() {
    case "$PLATFORM" in
        openwrt)
            [ -s /tmp/dhcp.leases ] && awk '{ print $3 "\t" ($4 == "*" ? "" : $4) "\t" $2 }' /tmp/dhcp.leases ;;
        keenetic)
            if [ "$(age "$RUN/hosts.tsv")" -gt 600 ]; then
                if ndmc -c 'show ip hotspot' 2>/dev/null | awk '
                    function out() { if (ip != "") print ip "\t" (nm != "" ? nm : hn) "\t" mac; ip = ""; nm = ""; hn = ""; mac = "" }
                    /^ *host:/ || /^ *host *$/ { out() }
                    /^ *mac:/ { mac = $2 } /^ *ip:/ { ip = $2 }
                    /^ *hostname:/ { $1 = ""; sub(/^ /, ""); hn = $0 } /^ *name:/ { $1 = ""; sub(/^ /, ""); nm = $0 }
                    END { out() }' > "$RUN/hosts.tsv.$$" 2>/dev/null; then
                    mv -f "$RUN/hosts.tsv.$$" "$RUN/hosts.tsv"
                else
                    rm -f "$RUN/hosts.tsv.$$"
                fi
            fi
            cat "$RUN/hosts.tsv" 2>/dev/null ;;
        merlin|padavan)
            if [ -s /var/lib/misc/dnsmasq.leases ]; then
                awk '{ print $3 "\t" ($4 == "*" ? "" : $4) "\t" $2 }' /var/lib/misc/dnsmasq.leases
            elif [ -s /tmp/dnsmasq.leases ]; then
                awk '{ print $3 "\t" ($4 == "*" ? "" : $4) "\t" $2 }' /tmp/dnsmasq.leases
            elif [ -r /proc/net/arp ]; then
                awk 'NR > 1 && $3 != "0x0" && $4 != "00:00:00:00:00:00" { print $1 "\t\t" tolower($4) }' /proc/net/arp
            fi ;;
        linux)
            if [ -s /var/lib/misc/dnsmasq.leases ]; then
                awk '{ print $3 "\t" ($4 == "*" ? "" : $4) "\t" $2 }' /var/lib/misc/dnsmasq.leases
            else
                ip -4 neigh show 2>/dev/null | awk '$5 ~ /^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/ { print $1 "\t\t" tolower($5) }'
            fi ;;
    esac
    return 0
}

fw_mode_set() {
    local m
    m=$(cat "$CONF/fw_mode" 2>/dev/null || :)
    case "$m" in tproxy|redirect) echo "$m" ;; *) echo auto ;; esac
}

fw_probe_nft_tproxy() {
    modprobe nft_tproxy 2>/dev/null || :
    modprobe nft_fib_inet 2>/dev/null || :
    modprobe nft_nat 2>/dev/null || :
    modprobe nft_reject_inet 2>/dev/null || :
    nft -f - >/dev/null 2>&1 <<EOF
add table inet syncvpn_probe
delete table inet syncvpn_probe
table inet syncvpn_probe {
    chain pre {
        type filter hook prerouting priority mangle; policy accept;
        fib daddr type local return
        meta nfproto ipv4 meta l4proto tcp tproxy ip to 127.0.0.1:1
    }
    chain nat {
        type nat hook prerouting priority dstnat; policy accept;
        meta nfproto ipv4 udp dport 53 redirect to :12753
    }
    chain sv_forward {
        type filter hook forward priority filter; policy accept;
        meta nfproto ipv6 reject with icmpv6 type admin-prohibited
    }
}
delete table inet syncvpn_probe
EOF
}

fw_probe_nft_redirect() {
    modprobe nft_nat 2>/dev/null || :
    nft -f - >/dev/null 2>&1 <<EOF
add table inet syncvpn_probe
delete table inet syncvpn_probe
table inet syncvpn_probe {
    chain nat {
        type nat hook prerouting priority dstnat; policy accept;
        meta nfproto ipv4 tcp dport 1 redirect to :12702
        meta nfproto ipv4 udp dport 53 redirect to :12753
    }
}
delete table inet syncvpn_probe
EOF
}

nft_has_fib() {
    modprobe nft_fib_inet 2>/dev/null || :
    nft -f - >/dev/null 2>&1 <<EOF
add table inet syncvpn_probe
delete table inet syncvpn_probe
table inet syncvpn_probe {
    chain pre { type filter hook prerouting priority mangle; policy accept; fib daddr type local return; }
}
delete table inet syncvpn_probe
EOF
}

nft_has_reject() {
    modprobe nft_reject_inet 2>/dev/null || :
    nft -f - >/dev/null 2>&1 <<EOF
add table inet syncvpn_probe
delete table inet syncvpn_probe
table inet syncvpn_probe {
    chain sv_forward { type filter hook forward priority filter; policy accept; meta nfproto ipv6 reject with icmpv6 type admin-prohibited; }
}
delete table inet syncvpn_probe
EOF
}

fw_probe_ipt_tproxy() {
    command -v iptables >/dev/null 2>&1 || return 1
    modprobe xt_TPROXY 2>/dev/null || :
    modprobe nf_tproxy_ipv4 2>/dev/null || :
    modprobe nf_tproxy_core 2>/dev/null || :
    iptables -t mangle -N SYNCVPN_PROBE 2>/dev/null || iptables -t mangle -F SYNCVPN_PROBE 2>/dev/null
    iptables -t mangle -A SYNCVPN_PROBE -p tcp -j TPROXY --on-port 1 --on-ip 127.0.0.1 --tproxy-mark "$MARK" >/dev/null 2>&1
    local rc=$?
    iptables -t mangle -F SYNCVPN_PROBE 2>/dev/null || :
    iptables -t mangle -X SYNCVPN_PROBE 2>/dev/null || :
    return $rc
}

fw_probe_ipt_redirect() {
    command -v iptables >/dev/null 2>&1 || return 1
    iptables -t nat -N SYNCVPN_PROBE 2>/dev/null || iptables -t nat -F SYNCVPN_PROBE 2>/dev/null
    iptables -t nat -A SYNCVPN_PROBE -p tcp -j REDIRECT --to-ports "$REDIRECT_PORT" >/dev/null 2>&1
    local rc=$?
    iptables -t nat -F SYNCVPN_PROBE 2>/dev/null || :
    iptables -t nat -X SYNCVPN_PROBE 2>/dev/null || :
    return $rc
}

tproxy_ok() {
    if [ "$FW_BACKEND" = nft ]; then fw_probe_nft_tproxy; else fw_probe_ipt_tproxy; fi
}

fw_mode() {
    local m
    is_xkeen_mode && { echo xkeen; return 0; }
    [ "$PLATFORM" = mikrotik ] && { echo tun; return 0; }
    m=$(fw_mode_set)
    [ "$m" != auto ] && { echo "$m"; return 0; }
    if [ "$1" != build ] && [ -f "$CONF/pending" ]; then echo auto; return 0; fi
    # При загрузке и откате порты должны совпадать с активным конфигом.
    # Новые возможности ядра применяем при следующей сборке этого конфига.
    if [ "$1" != build ] && [ -s "$XCONF/config.json" ]; then
        if [ -s "$RUN/fw_live" ] && [ ! "$XCONF/config.json" -nt "$RUN/fw_live" ]; then
            cat "$RUN/fw_live"; return 0
        fi
        m=$(jq -r '.inbounds[]? | select(.tag=="tproxy-in") | .streamSettings.sockopt.tproxy // empty' "$XCONF/config.json" 2>/dev/null | head -n1)
        case "$m" in
            tproxy|redirect)
                echo "$m" > "$RUN/fw_live.$$" && mv -f "$RUN/fw_live.$$" "$RUN/fw_live"
                echo "$m"; return 0 ;;
        esac
    fi
    if ip_ok && tproxy_ok; then echo tproxy; else echo redirect; fi
}

flow_offload_on() {
    [ -n "$(hw_offload_warn)" ]
}

hw_offload_warn() {
    local w=""
    if [ "$PLATFORM" = openwrt ]; then
        if [ "$(uci -q get firewall.@defaults[0].flow_offloading 2>/dev/null)" = 1 ] \
            || [ "$(uci -q get firewall.@defaults[0].flow_offloading_hw 2>/dev/null)" = 1 ]; then
            w="включён Flow Offloading (LuCI → Сеть → Межсетевой экран → Разгрузка маршрутизации)"
        fi
        if [ -x /etc/init.d/bridger ] && /etc/init.d/bridger running >/dev/null 2>&1; then
            w="${w:+$w; }активен bridger"
        fi
        if [ -r /sys/kernel/debug/ecm/front_end_ipv4_stop ] && [ "$(cat /sys/kernel/debug/ecm/front_end_ipv4_stop 2>/dev/null)" = 0 ]; then
            w="${w:+$w; }активно аппаратное ускорение ECM (выключите Network Acceleration в панели роутера)"
        fi
    elif [ "$PLATFORM" = merlin ]; then
        if [ "$(nvram get fc_disable 2>/dev/null)" != 1 ] && [ "$(nvram get fc_disable_force 2>/dev/null)" != 1 ]; then
            if command -v fcctl >/dev/null 2>&1 || [ -d /proc/fcache ]; then
                w="активен Broadcom Flow Cache/Runner — может пускать трафик мимо VPN (отключить: nvram set fc_disable_force=1; nvram set runner_disable_force=1; nvram commit && reboot)"
            fi
        fi
    fi
    [ -n "$w" ] && echo "$w"
    return 0
}

dev_elems() {
    local v
    if [ "$2" = ip ]; then
        v=$(sed 's/#.*//' "$1" 2>/dev/null | awk '{
            gsub(/^[ \t]+|[ \t]+$/, "")
            if ($0 !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)?$/) next
            n = split($0, b, "/")
            if (n == 2) {
                if (b[2] + 0 > 32) next
                split(b[1], a, ".")
                ip = ((a[1] * 256 + a[2]) * 256 + a[3]) * 256 + a[4]
                span = 1; for (j = 0; j < 32 - (b[2] + 0); j++) span *= 2
                net = ip - (ip % span)
                printf "%d.%d.%d.%d/%d\n", int(net / 16777216) % 256, int(net / 65536) % 256, int(net / 256) % 256, net % 256, b[2] + 0
            } else {
                print $0
            }
        }' | sort -u | tr '\n' ',' | sed 's/,$//')
    else
        v=$(sed 's/#.*//' "$1" 2>/dev/null | grep -oiE '([0-9a-f]{2}:){5}[0-9a-f]{2}' | tr 'A-F' 'a-f' | sort -u | tr '\n' ',' | sed 's/,$//')
    fi
    [ -n "$v" ] && echo "elements = { $v }"
    return 0
}

valid_devices() {
    [ -s "$1" ] || return 0
    awk '{
        sub(/#.*/, ""); gsub(/^[ \t]+|[ \t]+$/, "")
        if ($0 == "") next
        if (index($0, ":")) {
            if (split($0,a,":") != 6) exit 1
            for (i=1;i<=6;i++) if (a[i] !~ /^[0-9a-fA-F][0-9a-fA-F]$/) exit 1
        } else {
            n=split($0,b,"/")
            if (n>2 || (n==2 && (b[2] !~ /^[0-9]+$/ || length(b[2])>2 || b[2]+0>32))) exit 1
            if (split(b[1],a,"[.]") != 4) exit 1
            for (i=1;i<=4;i++) if (a[i] !~ /^[0-9]+$/ || a[i]+0>255 || length(a[i])>3) exit 1
            if (n==2) {
                ip = ((a[1] * 256 + a[2]) * 256 + a[3]) * 256 + a[4]
                span = 1; for (j = 0; j < 32 - (b[2] + 0); j++) span *= 2
                if (ip % span != 0) exit 1
            }
        }
    }' "$1"
}

rule_ready() { ip -4 rule list 2>/dev/null | grep -qE "fwmark $MARK lookup $TABLE([[:space:]]|$)"; }
route_ready() { ip -4 route show table "$TABLE" 2>/dev/null | grep -qE '^local (default|0\.0\.0\.0/0) dev lo([[:space:]]|$)'; }

proxy_listening() {
    is_xkeen_mode && { port_open "$SOCKS_PORT"; return; }
    if [ "$PLATFORM" = mikrotik ]; then
        port_open "$SOCKS_PORT" && port_open "$TUN_SOCKS_PORT" && port_open "$DNS_PORT" && udp_open "$DNS_PORT"
        return
    fi
    if [ "$(fw_mode)" = redirect ]; then
        port_open "$REDIRECT_PORT" && port_open "$DNS_PORT" && udp_open "$DNS_PORT"
    else
        port_open "$TPROXY_PORT" && udp_open "$TPROXY_PORT" && port_open "$DNS_PORT" && udp_open "$DNS_PORT"
    fi
}

fw_ready() {
    is_xkeen_mode && return 0
    if [ "$PLATFORM" = mikrotik ]; then
        ip link show "${TUN_DEV:-tun0}" >/dev/null 2>&1 &&
            ip -4 route show table "$TABLE" 2>/dev/null | grep -q "dev ${TUN_DEV:-tun0}" &&
            rule_ready
        return
    fi
    local mode ifs i
    mode=$(fw_mode)
    if [ "$FW_BACKEND" = nft ]; then
        nft list chain inet syncvpn dstnat 2>/dev/null | grep -q "redirect to :$DNS_PORT" || return 1
        if [ "$mode" = redirect ]; then
            nft list chain inet syncvpn dstnat 2>/dev/null | grep -q "redirect to :$REDIRECT_PORT"
        else
            nft list chain inet syncvpn prerouting 2>/dev/null | grep -q "tproxy ip to 127.0.0.1:$TPROXY_PORT" &&
                rule_ready && route_ready
        fi
    else
        iptables -t nat -S SYNCVPN_DNS 2>/dev/null | grep -q -- "--to-ports $DNS_PORT" || return 1
        iptables -t filter -C INPUT -j SYNCVPN_IN 2>/dev/null || return 1
        ifs=$(lan_ifaces)
        for i in $ifs; do
            iptables -t nat -C PREROUTING -i "$i" -j SYNCVPN_DNS_SEL 2>/dev/null || return 1
            iptables -t filter -C FORWARD -i "$i" -j SYNCVPN_FWD_SEL 2>/dev/null || return 1
            if ipv6_active; then
                ip6tables -t filter -C INPUT -j SYNCVPN_PORT6 2>/dev/null || return 1
                ip6tables -t filter -C FORWARD -i "$i" -j SYNCVPN_FWD6_SEL 2>/dev/null || return 1
                ip6tables -t filter -C INPUT -i "$i" -j SYNCVPN_IN6_SEL 2>/dev/null || return 1
            fi
            if [ "$mode" = redirect ]; then
                iptables -t nat -C PREROUTING -i "$i" -j SYNCVPN_TCP_SEL 2>/dev/null || return 1
            else
                iptables -t mangle -C PREROUTING -i "$i" -j SYNCVPN_SEL 2>/dev/null || return 1
            fi
        done
        if [ "$mode" = redirect ]; then
            iptables -t nat -S SYNCVPN_TCP 2>/dev/null | grep -q -- "--to-ports $REDIRECT_PORT"
        else
            iptables -t mangle -S SYNCVPN_TP 2>/dev/null | grep -q -- "--on-port $TPROXY_PORT" &&
                rule_ready && route_ready
        fi
    fi
}

fw_error() {
    warn "$1"; ev "$1"
    return 1
}

nft_if_expr() {
    local ifs=$1 out="" i c=0
    for i in $ifs; do
        c=$((c + 1))
        out="${out:+$out, }\"$i\""
    done
    if [ "$c" -le 1 ]; then echo "${out:-\"br-lan\"}"; else echo "{ $out }"; fi
}

fw_up_nft() {
    local mode=$1 ifs ifexpr dm sel sel6 only4_e onlymac_e pre_rule redir_rules quic_drop fib_line rej6_act rej4_act dot_act
    ifs=$(lan_ifaces)
    ifexpr=$(nft_if_expr "$ifs")
    dm=$(cat "$CONF/devmode" 2>/dev/null || echo all)
    only4_e=$(dev_elems "$CONF/only.list" ip)
    onlymac_e=$(dev_elems "$CONF/only.list" mac)
    if [ "$dm" = only ]; then
        sel="ip saddr != @only4 ether saddr != @onlymac return"
        if [ -n "$only4_e" ]; then sel6=""
        elif [ -n "$onlymac_e" ]; then sel6="ether saddr != @onlymac return"
        else sel6="return"; fi
    else
        sel="ip saddr @skip4 return
        ether saddr @skipmac return"
        sel6="ether saddr @skipmac return"
    fi

    fib_line="fib daddr type local return"
    rej6_act="reject with icmpv6 type admin-prohibited"
    rej4_act="reject with icmp type port-unreachable"
    dot_act="reject"
    if [ "$mode" = redirect ]; then
        nft_has_fib || fib_line=""
        if ! nft_has_reject; then
            rej6_act="drop"; rej4_act="drop"; dot_act="drop"
        fi
    fi

    if [ "$mode" = tproxy ]; then
        if ! route_ready; then
            ip -4 route add local 0.0.0.0/0 dev lo table "$TABLE" && route_ready ||
                { fw_error "нет локального маршрута в таблице $TABLE"; return 1; }
        fi
        if ! rule_ready; then
            ip -4 rule add fwmark "$MARK" lookup "$TABLE" pref "$TABLE" && rule_ready ||
                { fw_error "нет правила маршрута $TABLE"; return 1; }
        fi
        local _i=0
        while [ "$_i" -lt 16 ] && ip -4 rule del fwmark "$MARK" lookup "$LEGACY_TABLE" 2>/dev/null; do _i=$((_i + 1)); done
        ip -4 route del local 0.0.0.0/0 dev lo table "$LEGACY_TABLE" 2>/dev/null || :
        pre_rule="meta nfproto ipv4 meta l4proto { tcp, udp } meta mark set $MARK tproxy ip to 127.0.0.1:$TPROXY_PORT accept"
        redir_rules=""
        quic_drop=""
    else
        pre_rule=""
        redir_rules="$fib_line
        meta nfproto ipv4 ip daddr @bypass4 return
        meta nfproto ipv4 tcp dport 853 return
        meta nfproto ipv4 meta l4proto tcp redirect to :$REDIRECT_PORT"
        quic_drop="meta nfproto ipv4 udp dport 443 $rej4_act"
    fi

    nft -f - <<EOF || { fw_error "не удалось применить правила nftables"; return 1; }
add table inet syncvpn
delete table inet syncvpn
table inet syncvpn {
    set bypass4 {
        type ipv4_addr; flags interval
        elements = { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16,
                     172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/4, 240.0.0.0/4 }
    }
    set skip4 {
        type ipv4_addr; flags interval; auto-merge
        $(dev_elems "$CONF/skip.list" ip)
    }
    set skipmac {
        type ether_addr
        $(dev_elems "$CONF/skip.list" mac)
    }
    set only4 {
        type ipv4_addr; flags interval; auto-merge
        $only4_e
    }
    set onlymac {
        type ether_addr
        $onlymac_e
    }
    chain prerouting {
        type filter hook prerouting priority mangle; policy accept;
        iifname != $ifexpr return
        $sel
        meta nfproto ipv4 meta l4proto { tcp, udp } th dport 53 return
        meta nfproto ipv4 meta l4proto { tcp, udp } th dport 853 return
        $fib_line
        meta nfproto ipv4 ip daddr @bypass4 return
        $pre_rule
    }
    chain dstnat {
        type nat hook prerouting priority dstnat; policy accept;
        iifname != $ifexpr return
        $sel
        meta nfproto ipv4 meta l4proto { tcp, udp } th dport 53 redirect to :$DNS_PORT
        $redir_rules
    }
    chain input {
        type filter hook input priority filter - 1; policy accept;
        iifname != { $(echo "$ifs" | awk '{for(i=1;i<=NF;i++) printf "\"%s\", ", $i}')"lo" } meta l4proto { tcp, udp } th dport { $TPROXY_PORT, $DNS_PORT, $REDIRECT_PORT, $UI_PORT } drop
        iifname != $ifexpr return
        $sel6
        meta nfproto ipv6 meta l4proto { tcp, udp } th dport 53 $rej6_act
    }
    chain forward {
        type filter hook forward priority filter - 1; policy accept;
        iifname != $ifexpr return
        $sel
        meta nfproto ipv4 ip daddr @bypass4 return
        meta nfproto ipv4 meta l4proto { tcp, udp } th dport 853 $dot_act
        $quic_drop
        $sel6
        meta nfproto ipv6 meta l4proto { tcp, udp } th dport 853 $dot_act
        meta nfproto ipv6 ip6 daddr != { fc00::/7, fe80::/10 } $rej6_act
    }
}
EOF
}

ipv6_active() {
    [ -r /proc/net/if_inet6 ] && awk '$6 != "lo" {found=1} END {exit !found}' /proc/net/if_inet6
}

ipt_add_dev_match() {
    local table=$1 chain=$2 dm=$3 listf=$4 target=$5 v
    if [ "$dm" = only ]; then
        if [ ! -s "$listf" ]; then
            iptables -t "$table" -A "$chain" -j RETURN
            return
        fi
        sed 's/#.*//' "$listf" | awk '{gsub(/^[ \t]+|[ \t]+$/, ""); if ($0 != "") print}' | while read -r v; do
            case "$v" in
                *:*) iptables -t "$table" -A "$chain" -m mac --mac-source "$v" -j "$target" 2>/dev/null || { warn "iptables: не поддерживается фильтр по MAC ($v)"; exit 1; } ;;
                *) iptables -t "$table" -A "$chain" -s "$v" -j "$target" 2>/dev/null || exit 1 ;;
            esac
        done || return 1
        iptables -t "$table" -A "$chain" -j RETURN
    else
        if [ -s "$listf" ]; then
            sed 's/#.*//' "$listf" | awk '{gsub(/^[ \t]+|[ \t]+$/, ""); if ($0 != "") print}' | while read -r v; do
                case "$v" in
                    *:*) iptables -t "$table" -A "$chain" -m mac --mac-source "$v" -j RETURN 2>/dev/null || { warn "iptables: не поддерживается фильтр по MAC ($v)"; exit 1; } ;;
                    *) iptables -t "$table" -A "$chain" -s "$v" -j RETURN 2>/dev/null || exit 1 ;;
                esac
            done || return 1
        fi
        iptables -t "$table" -A "$chain" -j "$target"
    fi
}

ip6t_add_mac_match() {
    local chain=$1 dm=$2 listf=$3 target=$4 has_ip4=$5 v has_mac=0
    if [ "$dm" = only ]; then
        if [ "$has_ip4" = 1 ]; then
            ip6tables -t filter -A "$chain" -j "$target" 2>/dev/null || return 1
            return 0
        fi
        if [ -s "$listf" ]; then
            sed 's/#.*//' "$listf" | awk '{gsub(/^[ \t]+|[ \t]+$/, ""); if ($0 ~ /:/) print}' | while read -r v; do
                ip6tables -t filter -A "$chain" -m mac --mac-source "$v" -j "$target" 2>/dev/null || exit 1
            done || return 1
        fi
        ip6tables -t filter -A "$chain" -j RETURN 2>/dev/null || return 1
    else
        if [ -s "$listf" ]; then
            sed 's/#.*//' "$listf" | awk '{gsub(/^[ \t]+|[ \t]+$/, ""); if ($0 ~ /:/) print}' | while read -r v; do
                ip6tables -t filter -A "$chain" -m mac --mac-source "$v" -j RETURN 2>/dev/null || exit 1
            done || return 1 || return 1
        fi
        ip6tables -t filter -A "$chain" -j "$target" 2>/dev/null || return 1
    fi
}

ipt_del_jumps() {
    local tool=$1 table=$2 chain=$3 pat=$4 rule
    "$tool" -t "$table" -S "$chain" 2>/dev/null | grep -E -- "-j $pat([[:space:]]|\$)" | while read -r rule; do
        set -- $rule
        shift
        "$tool" -t "$table" -D "$@" 2>/dev/null || :
    done
}

fw_down_ipt() {
    local c
    ipt_del_jumps iptables mangle PREROUTING 'SYNCVPN_[A-Z0-9_]+'
    ipt_del_jumps iptables nat PREROUTING 'SYNCVPN_[A-Z0-9_]+'
    ipt_del_jumps iptables filter FORWARD 'SYNCVPN_[A-Z0-9_]+'
    ipt_del_jumps iptables filter INPUT 'SYNCVPN_[A-Z0-9_]+'
    for c in SYNCVPN_SEL SYNCVPN_TP; do
        iptables -t mangle -F "$c" 2>/dev/null || :
        iptables -t mangle -X "$c" 2>/dev/null || :
    done
    for c in SYNCVPN_DNS_SEL SYNCVPN_DNS SYNCVPN_TCP_SEL SYNCVPN_TCP; do
        iptables -t nat -F "$c" 2>/dev/null || :
        iptables -t nat -X "$c" 2>/dev/null || :
    done
    for c in SYNCVPN_FWD_SEL SYNCVPN_FWD SYNCVPN_IN; do
        iptables -t filter -F "$c" 2>/dev/null || :
        iptables -t filter -X "$c" 2>/dev/null || :
    done
    if command -v ip6tables >/dev/null 2>&1; then
        ipt_del_jumps ip6tables filter FORWARD 'SYNCVPN_[A-Z0-9_]+'
        ipt_del_jumps ip6tables filter INPUT 'SYNCVPN_[A-Z0-9_]+'
        for c in SYNCVPN_FWD6_SEL SYNCVPN_FWD6 SYNCVPN_IN6_SEL SYNCVPN_IN6 SYNCVPN_PORT6; do
            ip6tables -t filter -F "$c" 2>/dev/null || :
            ip6tables -t filter -X "$c" 2>/dev/null || :
        done
    fi
}

ipt_bypass_dst() {
    local net
    for net in 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 224.0.0.0/4 240.0.0.0/4; do
        iptables -t "$1" -A "$2" -d "$net" -j RETURN || return 1
    done
}

fw_up_ipt() {
    local mode=$1 ifs i dm listf has_ip4=0 p
    ifs=$(lan_ifaces)
    dm=$(cat "$CONF/devmode" 2>/dev/null || echo all)
    if [ "$dm" = only ]; then listf="$CONF/only.list"; else listf="$CONF/skip.list"; fi
    modprobe xt_mac 2>/dev/null || :

    fw_down_ipt
    if [ "$mode" = tproxy ]; then
        if ! route_ready; then
            ip -4 route add local 0.0.0.0/0 dev lo table "$TABLE" && route_ready ||
                { fw_error "нет локального маршрута в таблице $TABLE"; return 1; }
        fi
        if ! rule_ready; then
            ip -4 rule add fwmark "$MARK" lookup "$TABLE" pref "$TABLE" && rule_ready ||
                { fw_error "нет правила маршрута $TABLE"; return 1; }
        fi
        local _i=0
        while [ "$_i" -lt 16 ] && ip -4 rule del fwmark "$MARK" lookup "$LEGACY_TABLE" 2>/dev/null; do _i=$((_i + 1)); done
        ip -4 route del local 0.0.0.0/0 dev lo table "$LEGACY_TABLE" 2>/dev/null || :
        iptables -t mangle -N SYNCVPN_TP || return 1
        iptables -t mangle -N SYNCVPN_SEL || return 1
        iptables -t mangle -A SYNCVPN_TP -p tcp --dport 53 -j RETURN || return 1
        iptables -t mangle -A SYNCVPN_TP -p udp --dport 53 -j RETURN || return 1
        iptables -t mangle -A SYNCVPN_TP -p tcp --dport 853 -j RETURN || return 1
        iptables -t mangle -A SYNCVPN_TP -p udp --dport 853 -j RETURN || return 1
        ipt_bypass_dst mangle SYNCVPN_TP || return 1
        iptables -t mangle -A SYNCVPN_TP -m addrtype --dst-type LOCAL -j RETURN 2>/dev/null || :
        iptables -t mangle -A SYNCVPN_TP -p tcp -j TPROXY --on-port "$TPROXY_PORT" --on-ip 127.0.0.1 --tproxy-mark "$MARK" || return 1
        iptables -t mangle -A SYNCVPN_TP -p udp -j TPROXY --on-port "$TPROXY_PORT" --on-ip 127.0.0.1 --tproxy-mark "$MARK" || return 1
        ipt_add_dev_match mangle SYNCVPN_SEL "$dm" "$listf" SYNCVPN_TP || return 1
        for i in $ifs; do
            iptables -t mangle -A PREROUTING -i "$i" -j SYNCVPN_SEL || return 1
        done
    else
        iptables -t nat -N SYNCVPN_TCP || return 1
        iptables -t nat -N SYNCVPN_TCP_SEL || return 1
        iptables -t nat -A SYNCVPN_TCP -p tcp --dport 53 -j RETURN || return 1
        iptables -t nat -A SYNCVPN_TCP -p tcp --dport 853 -j RETURN || return 1
        ipt_bypass_dst nat SYNCVPN_TCP || return 1
        iptables -t nat -A SYNCVPN_TCP -m addrtype --dst-type LOCAL -j RETURN 2>/dev/null || :
        iptables -t nat -A SYNCVPN_TCP -p tcp -j REDIRECT --to-ports "$REDIRECT_PORT" || return 1
        ipt_add_dev_match nat SYNCVPN_TCP_SEL "$dm" "$listf" SYNCVPN_TCP || return 1
        for i in $ifs; do
            iptables -t nat -A PREROUTING -i "$i" -j SYNCVPN_TCP_SEL || return 1
        done
    fi

    iptables -t nat -N SYNCVPN_DNS || return 1
    iptables -t nat -N SYNCVPN_DNS_SEL || return 1
    iptables -t nat -A SYNCVPN_DNS -p udp --dport 53 -j REDIRECT --to-ports "$DNS_PORT" || return 1
    iptables -t nat -A SYNCVPN_DNS -p tcp --dport 53 -j REDIRECT --to-ports "$DNS_PORT" || return 1
    ipt_add_dev_match nat SYNCVPN_DNS_SEL "$dm" "$listf" SYNCVPN_DNS || return 1
    for i in $ifs; do
        iptables -t nat -A PREROUTING -i "$i" -j SYNCVPN_DNS_SEL || return 1
    done

    iptables -t filter -N SYNCVPN_IN || return 1
    iptables -t filter -A SYNCVPN_IN -i lo -j RETURN || return 1
    for i in $ifs; do
        iptables -t filter -A SYNCVPN_IN -i "$i" -j RETURN || return 1
    done
    for p in "$TPROXY_PORT" "$DNS_PORT" "$REDIRECT_PORT" "$UI_PORT"; do
        iptables -t filter -A SYNCVPN_IN -p tcp --dport "$p" -j DROP || return 1
        iptables -t filter -A SYNCVPN_IN -p udp --dport "$p" -j DROP || return 1
    done
    iptables -t filter -I INPUT 1 -j SYNCVPN_IN || return 1

    iptables -t filter -N SYNCVPN_FWD || return 1
    iptables -t filter -N SYNCVPN_FWD_SEL || return 1
    ipt_bypass_dst filter SYNCVPN_FWD || return 1
    if [ "$mode" = redirect ]; then
        iptables -t filter -A SYNCVPN_FWD -p udp --dport 443 -j REJECT --reject-with icmp-port-unreachable 2>/dev/null || \
            iptables -t filter -A SYNCVPN_FWD -p udp --dport 443 -j DROP || return 1
    fi
    iptables -t filter -A SYNCVPN_FWD -p tcp --dport 853 -j REJECT 2>/dev/null || iptables -t filter -A SYNCVPN_FWD -p tcp --dport 853 -j DROP || return 1
    iptables -t filter -A SYNCVPN_FWD -p udp --dport 853 -j REJECT 2>/dev/null || iptables -t filter -A SYNCVPN_FWD -p udp --dport 853 -j DROP || return 1
    ipt_add_dev_match filter SYNCVPN_FWD_SEL "$dm" "$listf" SYNCVPN_FWD || return 1
    for i in $ifs; do
        iptables -t filter -I FORWARD 1 -i "$i" -j SYNCVPN_FWD_SEL || return 1
    done

    if ipv6_active; then
        [ -s "$listf" ] && [ -n "$(dev_elems "$listf" ip)" ] && has_ip4=1
        ip6tables -t filter -N SYNCVPN_FWD6 2>/dev/null || ip6tables -t filter -F SYNCVPN_FWD6 || return 1
        ip6tables -t filter -N SYNCVPN_FWD6_SEL 2>/dev/null || ip6tables -t filter -F SYNCVPN_FWD6_SEL || return 1
        ip6tables -t filter -N SYNCVPN_IN6 2>/dev/null || ip6tables -t filter -F SYNCVPN_IN6 || return 1
        ip6tables -t filter -N SYNCVPN_IN6_SEL 2>/dev/null || ip6tables -t filter -F SYNCVPN_IN6_SEL || return 1
        ip6tables -t filter -N SYNCVPN_PORT6 || return 1
        ip6tables -t filter -A SYNCVPN_PORT6 -i lo -j RETURN || return 1
        for i in $ifs; do ip6tables -t filter -A SYNCVPN_PORT6 -i "$i" -j RETURN || return 1; done
        for p in "$TPROXY_PORT" "$DNS_PORT" "$REDIRECT_PORT" "$UI_PORT"; do
            ip6tables -t filter -A SYNCVPN_PORT6 -p tcp --dport "$p" -j DROP || return 1
            ip6tables -t filter -A SYNCVPN_PORT6 -p udp --dport "$p" -j DROP || return 1
        done
        ip6tables -t filter -I INPUT 1 -j SYNCVPN_PORT6 || return 1
        ip6tables -t filter -A SYNCVPN_FWD6 -d fc00::/7 -j RETURN || return 1
        ip6tables -t filter -A SYNCVPN_FWD6 -d fe80::/10 -j RETURN || return 1
        ip6tables -t filter -A SYNCVPN_FWD6 -j REJECT --reject-with icmp6-adm-prohibited 2>/dev/null || ip6tables -t filter -A SYNCVPN_FWD6 -j DROP || return 1
        ip6tables -t filter -A SYNCVPN_IN6 -p udp --dport 53 -j REJECT --reject-with icmp6-adm-prohibited 2>/dev/null || ip6tables -t filter -A SYNCVPN_IN6 -p udp --dport 53 -j DROP || return 1
        ip6tables -t filter -A SYNCVPN_IN6 -p tcp --dport 53 -j REJECT --reject-with icmp6-adm-prohibited 2>/dev/null || ip6tables -t filter -A SYNCVPN_IN6 -p tcp --dport 53 -j DROP || return 1
        ip6t_add_mac_match SYNCVPN_FWD6_SEL "$dm" "$listf" SYNCVPN_FWD6 "$has_ip4" || return 1
        ip6t_add_mac_match SYNCVPN_IN6_SEL "$dm" "$listf" SYNCVPN_IN6 "$has_ip4" || return 1
        for i in $ifs; do
            ip6tables -t filter -I FORWARD 1 -i "$i" -j SYNCVPN_FWD6_SEL 2>/dev/null || return 1
            ip6tables -t filter -I INPUT 1 -i "$i" -j SYNCVPN_IN6_SEL 2>/dev/null || return 1
        done
    fi
}

fw_up() {
    is_xkeen_mode && return 0
    [ "$PLATFORM" = mikrotik ] && return 0
    local mode w
    valid_devices "$CONF/skip.list" && valid_devices "$CONF/only.list" ||
        { fw_error "неверный IP, подсеть или MAC — настройки устройств не применены"; return 1; }
    mode=$(fw_mode)
    if [ "$PLATFORM" = linux ]; then
        if [ ! -s "$RUN/sysctl.prev" ]; then
            sysctl -n net.ipv4.ip_forward net.ipv4.conf.all.rp_filter > "$RUN/sysctl.prev" 2>/dev/null || return 1
        fi
        sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || return 1
        sysctl -w net.ipv4.conf.all.rp_filter=2 >/dev/null 2>&1 || return 1
    fi
    if [ "$FW_BACKEND" = nft ]; then
        fw_up_nft "$mode" || return 1
    else
        if ipv6_active && ! command -v ip6tables >/dev/null 2>&1; then
            fw_error "для активного IPv6 нужен ip6tables"
            return 1
        fi
        fw_up_ipt "$mode" || { fw_down_ipt; fw_error "не удалось установить все правила iptables"; return 1; }
    fi
    fw_ready || { fw_error "не удалось подтвердить перехват трафика ($FW_BACKEND/$mode)"; return 1; }
    w=$(hw_offload_warn)
    [ -n "$w" ] && warn "внимание: $w"
    return 0
}

fw_wait_up() {
    is_xkeen_mode && return 0
    [ "$PLATFORM" = mikrotik ] && return 0
    local i=0
    while [ "$i" -lt 30 ]; do
        [ ! -f "$CONF/off" ] && [ ! -f "$CONF/pending" ] || return 0
        if xray_up && proxy_listening; then
            fw_ready || fw_up
            return
        fi
        sleep 1; i=$((i + 1))
    done
    warn "Xray не открыл порты перехвата за 30 с — перехват не включаю"
    return 1
}

fw_down() {
    local t
    is_xkeen_mode && return 0
    [ "$PLATFORM" = mikrotik ] && return 0
    if [ "$FW_BACKEND" = nft ]; then
        nft delete table inet syncvpn 2>/dev/null || :
    else
        fw_down_ipt
    fi
    if [ "$PLATFORM" = linux ] && [ -s "$RUN/sysctl.prev" ]; then
        local forward rp
        forward=$(sed -n 1p "$RUN/sysctl.prev"); rp=$(sed -n 2p "$RUN/sysctl.prev")
        case "$forward:$rp" in [01]:[012])
            sysctl -w "net.ipv4.ip_forward=$forward" "net.ipv4.conf.all.rp_filter=$rp" >/dev/null 2>&1 && rm -f "$RUN/sysctl.prev" ;;
        esac
    fi
    for t in "$TABLE" "$LEGACY_TABLE"; do
        local _i=0
        while [ "$_i" -lt 16 ] && ip -4 rule del fwmark "$MARK" lookup "$t" 2>/dev/null; do _i=$((_i + 1)); done
        ip -4 route del local 0.0.0.0/0 dev lo table "$t" 2>/dev/null || :
    done
}

source_kind() {
    if [ -f "$CONF/pending" ] || [ ! -s "$CONF/sub_url" ]; then echo pending
    elif [ -s "$CONF/source_kind" ]; then cat "$CONF/source_kind"
    else echo syncvpn; fi
}

b64_decode() {
    local norm
    norm=$(awk '{ gsub(/[[:space:]]/, ""); gsub(/-/, "+"); gsub(/_/, "/"); s = s $0 }
         END { m = length(s) % 4; if (m == 2) s = s "=="; else if (m == 3) s = s "="; print s }')
    [ -n "$norm" ] || return 1
    if command -v jq >/dev/null 2>&1; then
        printf '%s\n' "$norm" | jq -Rr '@base64d' 2>/dev/null && return 0
    fi
    if command -v base64 >/dev/null 2>&1; then
        printf '%s\n' "$norm" | base64 -d 2>/dev/null && return 0
    fi
    if command -v openssl >/dev/null 2>&1; then
        printf '%s\n' "$norm" | openssl base64 -d -A 2>/dev/null && return 0
    fi
    return 1
}

uri_lines_to_tsv() {
    awk '
    function hexval(c,   i) {
        i = index("0123456789abcdef", tolower(c))
        return i > 0 ? i - 1 : -1
    }
    function urldec(s,   out, i, n, c, h1, h2) {
        out = ""; n = length(s); i = 1
        while (i <= n) {
            c = substr(s, i, 1)
            if (c == "%" && i + 2 <= n) {
                h1 = hexval(substr(s, i + 1, 1))
                h2 = hexval(substr(s, i + 2, 1))
                if (h1 >= 0 && h2 >= 0) {
                    out = out sprintf("%c", h1 * 16 + h2)
                    i += 3; continue
                }
            } else if (c == "+") {
                out = out "+"; i++; continue
            }
            out = out c; i++
        }
        return out
    }
    function clean(s) { gsub(/[\t\r\n]/, " ", s); return s }
    {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "")
        if ($0 == "" || substr($0, 1, 1) == "#") next
        p = index($0, "://")
        if (p < 2) next
        scheme = tolower(substr($0, 1, p - 1))
        if (scheme != "vless" && scheme != "hysteria2" && scheme != "hy2" && scheme != "trojan" && scheme != "ss" && scheme != "vmess") next
        rest = substr($0, p + 3)
        frag = ""
        hp = index(rest, "#")
        if (hp > 0) { frag = urldec(substr(rest, hp + 1)); rest = substr(rest, 1, hp - 1) }
        if (scheme == "vmess") {
            print "vmess\t" clean(rest) "\t\t\t\t" clean(frag)
            next
        }
        query = ""
        qp = index(rest, "?")
        if (qp > 0) { query = substr(rest, qp + 1); rest = substr(rest, 1, qp - 1) }
        at = 0
        for (k = length(rest); k >= 1; k--) if (substr(rest, k, 1) == "@") { at = k; break }
        if (at == 0) {
            if (scheme == "ss") { print "ssb64\t" clean(rest) "\t\t\t\t" clean(frag) }
            next
        }
        userinfo = urldec(substr(rest, 1, at - 1))
        hpstr = substr(rest, at + 1)
        sub(/\/.*$/, "", hpstr)
        host = ""; port = ""
        if (substr(hpstr, 1, 1) == "[") {
            rb = index(hpstr, "]")
            if (rb < 3) next
            host = substr(hpstr, 2, rb - 2)
            if (substr(hpstr, rb + 1, 1) == ":") port = substr(hpstr, rb + 2)
        } else {
            col = index(hpstr, ":")
            if (col < 2) next
            host = substr(hpstr, 1, col - 1)
            port = substr(hpstr, col + 1)
        }
        if (host == "" || port !~ /^[0-9]+$/ || port + 0 < 1 || port + 0 > 65535) next
        port = port + 0
        if (scheme == "hy2") scheme = "hysteria2"
        print scheme "\t" clean(userinfo) "\t" clean(host) "\t" port "\t" clean(query) "\t" clean(frag)
    }' "$1"
}

parse_universal_uris() {
    local src=$1 outdir=$2 tmp="$RUN/uni" us scheme uinfo host port query frag dec method pass
    us=$(printf '\037')
    rm -rf "$tmp" && mkdir -p "$tmp" || return 1
    uri_lines_to_tsv "$src" | tr '\t' "$us" > "$tmp/uris.usv"
    : > "$tmp/items.ndjson"
    while IFS="$us" read -r scheme uinfo host port query frag; do
        [ -n "$scheme" ] || continue
        if [ "$scheme" = vmess ]; then
            dec=$(printf '%s' "$uinfo" | b64_decode)
            [ -n "$dec" ] || continue
            printf '%s\n' "$dec" | jq -c --arg f "$frag" '
                select((.add // "") != "" and (.id // "") != "")
                | {scheme: "vmess", user: .id, host: .add, port: ((.port // 443) | tostring | tonumber? // 443),
                   name: (if ($f != "") then $f else (.ps // .add) end),
                   net: (.net // "tcp"), tls: (.tls // ""), sni: (.sni // .host // ""),
                   host_hdr: (.host // ""), path: (.path // ""), scy: (.scy // "auto"), aid: ((.aid // 0) | tostring | tonumber? // 0)}' \
                >> "$tmp/items.ndjson" 2>/dev/null || :
            continue
        fi
        if [ "$scheme" = ssb64 ]; then
            dec=$(printf '%s' "$uinfo" | b64_decode)
            [ -n "$dec" ] || continue
            case "$dec" in
                *@*:*)
                    uinfo=${dec%@*}
                    host=${dec##*@}
                    port=${host##*:}
                    host=${host%:*}
                    host=${host#\[}; host=${host%\]}
                    case "$port" in ''|*[!0-9]*) continue ;; esac
                    [ "$port" -ge 1 ] 2>/dev/null && [ "$port" -le 65535 ] || continue
                    scheme=ss ;;
                *) continue ;;
            esac
        fi
        if [ "$scheme" = ss ]; then
            case "$uinfo" in
                *:*) method=${uinfo%%:*}; pass=${uinfo#*:} ;;
                *) dec=$(printf '%s' "$uinfo" | b64_decode)
                   case "$dec" in *:*) method=${dec%%:*}; pass=${dec#*:} ;; *) continue ;; esac ;;
            esac
            jq -n -c --arg m "$method" --arg p "$pass" --arg h "$host" --argjson pt "$port" --arg n "${frag:-$host}" \
                '{scheme:"ss", method:$m, pass:$p, host:$h, port:$pt, name:$n}' >> "$tmp/items.ndjson" 2>/dev/null || :
            continue
        fi
        jq -n -c --arg sc "$scheme" --arg u "$uinfo" --arg h "$host" --argjson pt "$port" --arg q "$query" --arg n "${frag:-$host}" '
            def hexv: if . >= 48 and . <= 57 then . - 48 elif . >= 65 and . <= 70 then . - 55 elif . >= 97 and . <= 102 then . - 87 else -1 end;
            def udec: explode | reduce .[] as $c ({out:[], mode:0, h1:0};
                if .mode == 1 then ($c | hexv) as $v | if $v >= 0 then .h1 = $v | .mode = 2 else .out += [37, $c] | .mode = 0 end
                elif .mode == 2 then ($c | hexv) as $v | if $v >= 0 then .out += [.h1 * 16 + $v] | .mode = 0 else .out += [37, $c] | .mode = 0 end
                elif $c == 37 then .mode = 1
                elif $c == 43 then .out += [32]
                else .out += [$c] end) | .out | implode;
            ($q | split("&") | map(select(length > 0) | (index("=")) as $i
                | if $i then {key: (.[:$i] | ascii_downcase), value: (.[$i+1:] | udec)}
                  else {key: (. | ascii_downcase), value: ""} end) | from_entries) as $p
            | {scheme: $sc, user: $u, host: $h, port: $pt, name: $n, q: $p}' >> "$tmp/items.ndjson" 2>/dev/null || :
    done < "$tmp/uris.usv"

    [ -s "$tmp/items.ndjson" ] || return 1

    jq -s -c --arg ping "$PING_URL_DEFAULT" --arg geo "$GEO_FILE" \
        --argjson tport "$TPROXY_PORT" --argjson rport "$REDIRECT_PORT" --argjson sport "$SOCKS_PORT" \
        --arg target "$(bundle_target)" '
        def verify($q):
            ($q.pcs // $q.pinsha256 // $q.pinnedpeercertsha256 // "") as $pin
            | ($q.vcn // $q.verifypeercertbyname // "") as $name
            | if $pin == "" and $name == "" and
                 (($q.insecure // $q.allowinsecure // "0" | ascii_downcase) as $v | $v == "1" or $v == "true")
              then error("Xray не поддерживает insecure. Нужен проверяемый сертификат или его SHA-256 (pcs).")
              else (if $pin != "" then {pinnedPeerCertSha256:$pin} else {} end)
                 + (if $name != "" then {verifyPeerCertByName:$name} else {} end) end;
        def to_ob($tag):
            if .scheme == "vless" then
                (.q // {}) as $q
                | ($q.type // "tcp" | ascii_downcase) as $net
                | ($q.security // "none" | ascii_downcase) as $sec
                | ($q.sni // $q.host // .host) as $sni
                | {
                    tag: $tag, protocol: "vless",
                    settings: {vnext: [{address: .host, port: .port, users: [{
                        id: .user, encryption: ($q.encryption // "none"),
                        flow: ($q.flow // "")
                    }]}]},
                    streamSettings: (
                        {network: (if $net == "tcp" then "raw" else $net end), security: $sec}
                        + (if $sec == "reality" then {realitySettings: {
                            serverName: $sni, fingerprint: ($q.fp // "chrome"),
                            publicKey: ($q.pbk // ""), shortId: ($q.sid // ""), spiderX: ($q.spx // "/")
                          }}
                           elif $sec == "tls" then {tlsSettings: ({
                            serverName: $sni, fingerprint: ($q.fp // "chrome")
                          } + verify($q) + (if ($q.alpn // "") != "" then {alpn: ($q.alpn | split(","))} else {} end))}
                           else {} end)
                        + (if $net == "ws" then {wsSettings: {path: ($q.path // "/"), host: ($q.host // $sni)}}
                           elif $net == "xhttp" or $net == "splithttp" then {xhttpSettings: {path: ($q.path // "/"), host: ($q.host // $sni), mode: ($q.mode // "auto")}}
                           elif $net == "grpc" then {grpcSettings: {serviceName: ($q.servicename // "")}}
                           elif $net == "httpupgrade" then {httpupgradeSettings: {path: ($q.path // "/"), host: ($q.host // $sni)}}
                           else {} end)
                    )
                  }
            elif .scheme == "hysteria2" then
                (.q // {}) as $q
                | ($q.sni // .host) as $sni
                | {
                    tag: $tag, protocol: "hysteria",
                    settings: {version: 2, address: .host, port: .port},
                    streamSettings: (
                        {network: "hysteria",
                         hysteriaSettings: {version: 2, auth: .user},
                         security: "tls",
                         tlsSettings: ({
                            serverName: $sni,
                             alpn: ["h3"]
                         } + verify($q))}
                        + (if ($q.obfs // "") == "salamander" and ($q["obfs-password"] // "") != "" then
                            {finalmask: {udp: [{type: "salamander", settings: {password: $q["obfs-password"]}}]}}
                           else {} end)
                    )
                  }
            elif .scheme == "trojan" then
                (.q // {}) as $q
                | ($q.type // "tcp" | ascii_downcase) as $net
                | ($q.security // "tls" | ascii_downcase) as $sec
                | ($q.sni // $q.host // .host) as $sni
                | {
                    tag: $tag, protocol: "trojan",
                    settings: {servers: [{address: .host, port: .port, password: .user}]},
                    streamSettings: (
                        {network: (if $net == "tcp" then "raw" else $net end), security: $sec}
                        + (if $sec == "tls" then {tlsSettings: ({
                            serverName: $sni, fingerprint: ($q.fp // "chrome")
                          } + verify($q))} else {} end)
                        + (if $net == "ws" then {wsSettings: {path: ($q.path // "/"), host: ($q.host // $sni)}}
                           elif $net == "xhttp" or $net == "splithttp" then {xhttpSettings: {path: ($q.path // "/"), host: ($q.host // $sni), mode: ($q.mode // "auto")}}
                           elif $net == "httpupgrade" then {httpupgradeSettings: {path: ($q.path // "/"), host: ($q.host // $sni)}}
                           elif $net == "grpc" then {grpcSettings: {serviceName: ($q.servicename // "")}}
                           else {} end)
                    )
                  }
            elif .scheme == "ss" then
                {tag: $tag, protocol: "shadowsocks",
                 settings: {servers: [{address: .host, port: .port, method: .method, password: .pass}]}}
            elif .scheme == "vmess" then
                {tag: $tag, protocol: "vmess",
                 settings: {vnext: [{address: .host, port: .port, users: [{id: .user, alterId: (.aid // 0), security: (.scy // "auto")}]}]},
                 streamSettings: (
                    {network: (if (.net // "tcp") == "tcp" then "raw" else .net end), security: (if .tls == "tls" then "tls" else "none" end)}
                    + (if .tls == "tls" then {tlsSettings: {serverName: (if .sni != "" then .sni else .host end)}} else {} end)
                    + (if .net == "ws" then {wsSettings: {
                        path: (if (.path // "") != "" then .path else "/" end),
                        host: (if (.host_hdr // "") != "" then .host_hdr else .host end)
                      }} elif .net == "grpc" then {grpcSettings: {serviceName: .path}} else {} end)
                 )}
            else empty end;
        .[:60] as $items
        | (reduce range(0; ($items | length)) as $i ({out: [], seen: {}};
            ($items[$i]) as $it
            | (if ($it.name // "") != "" then $it.name else $it.host end) as $base
            | .seen as $taken
            | (first(range(1; 63) | (if . == 1 then $base else ($base + " #" + tostring) end)
                     | select(. != "auto" and ($taken[.] | not)))) as $uname
            | .seen[$uname] = true
            | .out += [{i: $i, tag: ("srv-" + (($i + 1) | tostring)), uname: $uname, item: $it}])) .out as $indexed
        | ($indexed | map(.tag as $t | .item | to_ob($t))) as $obs
        | ($indexed | map({tag: .tag, name: .uname, lte: false, host: .item.host})) as $srvs
        | ([$items[].host] | unique | map(select((index(":") == null) and ((split(".") | length == 4 and all(.[]; tonumber? != null)) | not)) | "full:" + .)) as $hdoms
        | {
            servers: $srvs,
            pool: ($indexed | map((.item.scheme) + ":" + .item.host)),
            dns: {
                queryStrategy: "UseIPv4",
                servers: (
                    [{address: "localhost", domains: ($hdoms + ["domain:ru", "domain:su", "domain:xn--p1ai", "domain:lan", "domain:local", "domain:arpa", "domain:home.arpa"]), skipFallback: true}]
                    + ["https://1.1.1.1/dns-query", "https://8.8.8.8/dns-query"]
                )
            },
            outbounds: ($obs + [{tag: "direct", protocol: "freedom"}, {tag: "block", protocol: "blackhole"}]),
            observatory: {subjectSelector: ["srv-"], probeURL: $ping, probeInterval: "60s", enableConcurrency: true},
            routing: {
                domainStrategy: "IPIfNonMatch",
                balancers: [{tag: "auto", selector: ["srv-"], strategy: {type: "leastPing"}}],
                rules: [
                    {type: "field", protocol: ["bittorrent"], outboundTag: "direct"},
                    {type: "field", ip: ["10.0.0.0/8","100.64.0.0/10","127.0.0.0/8","169.254.0.0/16","172.16.0.0/12","192.168.0.0/16","::1/128","fc00::/7","fe80::/10"], outboundTag: "direct"},
                    {type: "field", ip: [("ext:" + $geo + ":ru")], outboundTag: "direct"},
                    {type: "field", domain: ["domain:ru", "domain:su", "domain:xn--p1ai", "domain:lan", "domain:local"], outboundTag: "direct"},
                    {type: "field", network: "tcp,udp", balancerTag: "auto"}
                ]
            }
          }' "$tmp/items.ndjson" > "$tmp/built.json" 2>"$tmp/error" || {
              if grep -q 'Xray не поддерживает insecure' "$tmp/error"; then
                  warn "Xray не поддерживает insecure. Нужен проверяемый сертификат или его SHA-256 (pcs)."
              fi
              return 1
          }

    jq -c '.servers' "$tmp/built.json" > "$outdir/.servers" || return 1
    jq -r '.pool | join(" ")' "$tmp/built.json" > "$outdir/.pool" || return 1

    if is_xkeen_mode; then
        jq -c '{dns: .dns}' "$tmp/built.json" > "$outdir/02_dns.json" || return 1
        jq -c '{outbounds: .outbounds, observatory: .observatory}' "$tmp/built.json" > "$outdir/04_outbounds.json" || return 1
        jq -c '{routing: .routing}' "$tmp/built.json" > "$outdir/05_routing.json" || return 1
    else
        jq -c --argjson tport "$TPROXY_PORT" --argjson sport "$SOCKS_PORT" '{
            log: {loglevel: "warning"},
            dns: .dns,
            inbounds: [
                {tag: "tproxy-in", listen: "0.0.0.0", port: $tport, protocol: "tunnel",
                 settings: {allowedNetwork: "tcp,udp", followRedirect: true},
                 streamSettings: {sockopt: {tproxy: "tproxy"}},
                 sniffing: {enabled: true, destOverride: ["http", "tls", "quic"], routeOnly: false}},
                {tag: "socks-in", listen: "127.0.0.1", port: $sport, protocol: "socks",
                 settings: {udp: true, auth: "noauth"},
                 sniffing: {enabled: true, destOverride: ["http", "tls"], routeOnly: false}}
            ],
            outbounds: .outbounds,
            routing: .routing,
            observatory: .observatory
        }' "$tmp/built.json" > "$outdir/config.json" || return 1
    fi
    rm -rf "$tmp"
    return 0
}

fetch_bundle() {
    local url target ua_plat xv
    url=${NEW_URL:-$(cat "$CONF/sub_url" 2>/dev/null || :)}
    [ -n "$url" ] || die "нет ссылки подписки или ключа"
    device_info
    echo "$DEV_MODEL" > "$RUN/model.n" && put "$RUN/model.n" "$CONF/model"
    xv=$(xray_version)
    target=$(bundle_target)
    # Старые серверы ищут keenetic в любом поле UA, даже в host=.
    if is_xkeen_mode; then ua_plat="keenetic"
    elif [ "$PLATFORM" = keenetic ]; then ua_plat="openwrt; host=standalone"
    else ua_plat="openwrt; host=$PLATFORM"; fi
    rm -f "$RUN/bundle.txt" "$RUN/bundle.hdr" "$RUN/notice.n"
    : > "$RUN/notice.n"

    if valid_proxy_uri "$url"; then
        printf '%s\n' "$url" > "$RUN/bundle.txt"
    elif [ -f "$url" ]; then
        cp "$url" "$RUN/bundle.txt" || { fail "не удалось прочитать файл $url"; return 1; }
    else
        set -- -fsSL --connect-timeout 20 -m 90 -D "$RUN/bundle.hdr" \
            -A "SyncVPN-Router/$SV_VERSION ($ua_plat; xray ${xv:-0}; $(edition))" \
            -H "x-hwid: $(hwid)" -H "x-device-os: $DEV_OS" -H "x-ver-os: $DEV_OS_VER" \
            -H "x-device-model: $DEV_MODEL" -o "$RUN/bundle.txt"
        curl "$@" --retry 2 "$url" || { via_vpn && curl "$@" --socks5-hostname "127.0.0.1:$SOCKS_PORT" "$url" && ev "подписка скачана через VPN"; } \
            || { fail "подписка не скачалась (сеть или ключ)"; return 1; }
    fi

    rm -rf "$RUN/new" "$RUN/source" && mkdir -p "$RUN/new" || return 1

    if [ "$(head -n1 "$RUN/bundle.txt")" = "$BUNDLE_MAGIC" ]; then
        FETCHED_KIND=syncvpn
        [ "$(tail -n1 "$RUN/bundle.txt")" = "#end" ] || { fail "подписка пришла не целиком"; return 1; }
        grep -qx "#target $target" "$RUN/bundle.txt" || { fail "подписка для другой платформы ($target)"; return 1; }
        grep '^#notice ' "$RUN/bundle.txt" | cut -c9- > "$RUN/notice.n"
        if ! grep -q '^#file ' "$RUN/bundle.txt"; then
            while read -r n; do warn "$n"; done < "$RUN/notice.n"
            if [ -z "$NEW_URL" ]; then save_subinfo; put "$RUN/notice.n" "$CONF/notice"; fi
            return 3
        fi
        awk -v d="$RUN/new" -v p="$target" '
          /^#file / {
            if (NF != 2 || seen[$2]++ || (p == "openwrt" ? $2 != "config.json" :
                $2 !~ /^(02_dns|04_outbounds|05_routing)[.]json$/)) exit 1
            f=d "/" $2; next
          }
          /^#/{f=""; next} f{print > f}' "$RUN/bundle.txt" || { fail "неверный состав подписки"; return 1; }
        if [ "$target" = openwrt ]; then
            [ -s "$RUN/new/config.json" ]
        else
            [ -s "$RUN/new/04_outbounds.json" ] && [ -s "$RUN/new/05_routing.json" ]
        fi || { fail "подписка без обязательных файлов"; return 1; }
        grep '^#pool ' "$RUN/bundle.txt" | cut -c7- > "$RUN/new/.pool"
        grep '^#server ' "$RUN/bundle.txt" | cut -c9- | jq -s -c '
            [.[] | select((.tag | type) == "string" and (.tag | startswith("srv-"))
                and ((.tag | ltrimstr("srv-") | tonumber? // -1) as $n
                     | $n >= 1 and $n <= 99 and ($n | floor) == $n and ("srv-" + ($n | tostring)) == .tag))]' \
            > "$RUN/new/.servers" 2>/dev/null || { fail "неверный список серверов"; return 1; }
    else
        FETCHED_KIND=universal
        if ! grep -qE '^(vless|hysteria2|hy2|trojan|ss|vmess)://' "$RUN/bundle.txt"; then
            if b64_decode < "$RUN/bundle.txt" > "$RUN/bundle.dec" && grep -qE '^(vless|hysteria2|hy2|trojan|ss|vmess)://' "$RUN/bundle.dec"; then
                mv -f "$RUN/bundle.dec" "$RUN/bundle.txt"
            else
                rm -f "$RUN/bundle.dec"
            fi
        fi
        if ! parse_universal_uris "$RUN/bundle.txt" "$RUN/new"; then
            fail "не удалось разобрать ключ или подписку (нужна ссылка SyncVPN или vless/hy2/trojan/ss/vmess)"
            return 1
        fi
    fi

    describe_outbounds "$RUN/new" && cp -R "$RUN/new" "$RUN/source" || { fail "не удалось разобрать подписку"; return 1; }
    return 0
}

save_source() {
    local f dir="$CONF/server" diff=
    if [ ! -d "$dir" ] && [ -d "$CONF/server.old" ]; then mv "$CONF/server.old" "$dir" || return 1; fi
    rm -rf "$CONF/server.next" || return 1
    for f in config.json 02_dns.json 04_outbounds.json 05_routing.json .pool .servers .obmap; do
        [ -f "$RUN/source/$f" ] || [ -f "$dir/$f" ] || continue
        cmp -s "$RUN/source/$f" "$dir/$f" || { diff=1; break; }
    done
    [ -n "$diff" ] || return 0
    cp -R "$RUN/source" "$CONF/server.next" || return 1
}

commit_source() {
    local dir="$CONF/server"
    [ -d "$CONF/server.next" ] || return 0
    rm -rf "$CONF/server.old" || return 1
    if [ -d "$dir" ]; then mv "$dir" "$CONF/server.old" || return 1; fi
    mv "$CONF/server.next" "$dir" || { mv "$CONF/server.old" "$dir" 2>/dev/null; return 1; }
    rm -rf "$CONF/server.old"
}

subscription_saved() {
    local now
    commit_source || { fail "не сохранилась копия подписки"; return 1; }
    if [ -n "$NEW_URL" ]; then
        (umask 077; printf '%s\n' "$NEW_URL" > "$CONF/sub_url.new") && mv -f "$CONF/sub_url.new" "$CONF/sub_url" || return 1
    fi
    if [ -n "$FETCHED_KIND" ]; then
        printf '%s\n' "$FETCHED_KIND" > "$RUN/sk.n" && put "$RUN/sk.n" "$CONF/source_kind"
    fi
    rm -f "$CONF/pending"
    save_subinfo
    put "$RUN/notice.n" "$CONF/notice"
    now=$(date +%s)
    printf '%s\n' "$now" > "$RUN/updated.n" && mv -f "$RUN/updated.n" "$RUN/updated" || return 1
    if [ -n "$REPLACED" ] || [ -n "$NEW_URL" ] || [ ! -s "$CONF/updated" ] || [ "$(age "$CONF/updated")" -ge 86400 ]; then
        printf '%s\n' "$now" > "$RUN/updated.f" && put "$RUN/updated.f" "$CONF/updated" || return 1
    fi
    rm -f "$CONF/update_error"
}

save_subinfo() {
    if [ ! -s "$RUN/bundle.hdr" ]; then
        rm -f "$RUN/subinfo" "$CONF/subinfo"
        return 0
    fi
    tr -d '\r' < "$RUN/bundle.hdr" | awk '
        BEGIN { FS = ":" }
        /^HTTP\// { split("", h); next }
        NF > 1 { k = tolower($1); v = substr($0, length($1) + 2); sub(/^[ \t]+/, "", v); h[k] = v }
        END { for (k in h) print k "\t" h[k] }' > "$RUN/bundle.hdrs"
    if jq -R -s -c '
        def trim: if startswith(" ") then .[1:] | trim elif endswith(" ") then .[:-1] | trim else . end;
        split("\n") | map(select(length > 0) | split("\t") | {key: .[0], value: (.[1:] | join("\t"))}) | from_entries
        | . as $h
        | (($h["subscription-userinfo"] // "") | split(";") | map(trim | split("=") | select(length == 2)
            | {key: .[0], value: (.[1] | tonumber? // 0)}) | from_entries) as $u
        | {title: ($h["profile-title"] // ""), upload: ($u.upload // null), download: ($u.download // null),
           total: ($u.total // null), expire: ($u.expire // null),
           announce: ($h["announce"] // ""), support: ($h["support-url"] // ""), web: ($h["profile-web-page-url"] // ""),
           renew: ($h["sub-expire-button-link"] // $h["sub-info-button-link"] // ""),
           renew_text: ($h["sub-info-button-text"] // ""),
           hours: (($h["profile-update-interval"] // "1") | tonumber? // 1),
           ping_url: ($h["check-url-via-proxy"] // "")}' "$RUN/bundle.hdrs" > "$RUN/subinfo.n" 2>/dev/null \
        && [ -s "$RUN/subinfo.n" ]; then
        cp "$RUN/subinfo.n" "$RUN/subinfo.r" && mv -f "$RUN/subinfo.r" "$RUN/subinfo"
        if [ ! -s "$CONF/subinfo" ] || [ "$(age "$CONF/subinfo")" -ge 86400 ] \
            || ! jq -e -n --slurpfile a "$CONF/subinfo" --slurpfile b "$RUN/subinfo.n" \
                '($a[0] | del(.upload, .download)) == ($b[0] | del(.upload, .download))' >/dev/null 2>&1; then
            put "$RUN/subinfo.n" "$CONF/subinfo"
        else
            rm -f "$RUN/subinfo.n"
        fi
    else
        rm -f "$RUN/subinfo.n"
    fi
    rm -f "$RUN/bundle.hdrs"
}

describe_outbounds() {
    cat "$1"/*.json | jq -s -c '
        def host: (.settings // {}) | (.address // .server // .vnext[0].address // .servers[0].address // "");
        def proto: if .protocol == "hysteria" or .protocol == "hysteria2" then "hy2"
            elif .protocol == "vless" then
                ((.streamSettings // {}) as $s | if ($s.network // "tcp") == "xhttp" then "xhttp"
                 elif ($s.security // "") == "reality" then "reality" elif ($s.network // "tcp") == "ws" then "ws"
                 else "vless" end)
            else .protocol end;
        ([.[] | .outbounds[]?]) as $obs
        | ([.[] | .routing.rules[]?]) as $rules
        | ($obs | map({key: .tag, value: .}) | from_entries) as $by
        | ($obs | map(select(.tag) | {key: .tag, value:
            (if .protocol == "freedom" then {k: "direct"}
             elif .protocol == "blackhole" then {k: "block"}
             elif .protocol == "loopback" then
                (.settings.inboundTag as $in
                 | ([$rules[] | select(.inboundTag == [$in] and .network == "tcp,udp" and .outboundTag)] | .[0].outboundTag // "") as $x
                 | {k: "loop", exit: $x, host: (($by[$x] // {}) | host)})
             elif .protocol == "dns" then {k: "dns"}
             else {k: "vpn", host: host, p: proto} end)}) | from_entries)' > "$1/.obmap" 2>/dev/null || return 1
    jq -c --slurpfile m "$1/.obmap" 'map(. + {proto: ($m[0][.tag].p // "")})' "$1/.servers" > "$1/.servers.n" 2>/dev/null \
        && mv -f "$1/.servers.n" "$1/.servers" || return 1
}

list_to_json() {
    [ -f "$1" ] || { echo '[]'; return; }
    sed 's/#.*//; s/[[:space:]]//g' "$1" | awk -v want="$2" '
        function is_ipv4(s,   b, n, a, i) {
            n = split(s, b, "/")
            if (n > 2) return 0
            if (n == 2 && (b[2] !~ /^[0-9]+$/ || length(b[2]) > 2 || b[2] + 0 > 32)) return 0
            if (split(b[1], a, ".") != 4) return 0
            for (i = 1; i <= 4; i++) if (a[i] !~ /^[0-9]+$/ || length(a[i]) > 3 || a[i] + 0 > 255) return 0
            return 1
        }
        function is_ipv6(s,   b, n, h, d, parts, a, i) {
            n = split(s, b, "/")
            if (n > 2) return 0
            if (n == 2 && (b[2] !~ /^[0-9]+$/ || length(b[2]) > 3 || b[2] + 0 > 128)) return 0
            h = tolower(b[1])
            if (h !~ /^[0-9a-f:]+$/ || index(h, ":") == 0 || index(h, ":::") > 0) return 0
            d = split(h, parts, "::")
            if (d > 2) return 0
            n = split(h, a, ":")
            if (d == 1 && n != 8) return 0
            if (d == 2 && n > 8) return 0
            for (i = 1; i <= n; i++) if (a[i] != "" && (length(a[i]) > 4 || a[i] !~ /^[0-9a-f]+$/)) return 0
            return 1
        }
        $0 == "" { next }
        {
            pref = ($0 ~ /^(full|domain|keyword|regexp):/)
            ip = (!pref && (is_ipv4($0) || is_ipv6($0)))
        }
        want == "ip" && ip { print; next }
        want == "domain" && !ip {
            if (pref) print; else { sub(/^\./, ""); print "domain:" $0 }
        }' | sort -u | jq -Rsc 'split("\n") | map(select(length > 0))'
}

ensure_blocked_list() {
    local f="$CONF/blocked.lst" u
    [ -s "$f" ] && [ "$(age "$f")" -lt 86400 ] && return 0
    for u in $BLOCKED_LIST_URLS; do
        if curl -fsSL --connect-timeout 10 -m 30 -o "$RUN/blocked.lst" "$u" 2>/dev/null \
            && [ "$(wc -l < "$RUN/blocked.lst" 2>/dev/null || echo 0)" -gt 100 ] \
            && ! grep -qi '<html' "$RUN/blocked.lst" 2>/dev/null; then
            put "$RUN/blocked.lst" "$f" && return 0
        fi
        if via_vpn && curl -fsSL --connect-timeout 15 -m 60 --socks5-hostname "127.0.0.1:$SOCKS_PORT" -o "$RUN/blocked.lst" "$u" 2>/dev/null \
            && [ "$(wc -l < "$RUN/blocked.lst" 2>/dev/null || echo 0)" -gt 100 ] \
            && ! grep -qi '<html' "$RUN/blocked.lst" 2>/dev/null; then
            put "$RUN/blocked.lst" "$f" && return 0
        fi
    done
    rm -f "$RUN/blocked.lst"
    [ -s "$f" ] || warn "список заблокированных сайтов не скачался — через VPN пойдут только ваши сайты"
}

via_json() {
    [ -s "$CONF/via.list" ] || { echo '[]'; return; }
    sed 's/#.*//' "$CONF/via.list" | awk 'NF >= 2 { print $1 "\t" $2 }' | jq -R -s -c --slurpfile s "$1" '
        def pref: startswith("full:") or startswith("domain:") or startswith("keyword:") or startswith("regexp:");
        def isip: (pref | not) and ((split(".") | length == 4 and all(.[]; (split("/")[0] | tonumber? // -1) >= 0))
            or (index(":") != null));
        ($s[0] // []) as $srv
        | split("\n") | map(select(length > 0) | split("\t") | {site: .[0], host: .[1]})
        | map(. as $r | ($srv | map(select(.host == $r.host)) | (map(select(.lte | not)) + .) | .[0].tag // "") as $t
              | select($t != "") | {tag: $t, site: (.site | ltrimstr("."))})
        | group_by(.tag)
        | map({tag: .[0].tag,
               domain: [.[] | select(.site | isip | not) | if (.site | pref) then .site else "domain:" + .site end],
               ip: [.[] | select(.site | isip) | .site]})' 2>/dev/null
}

write_rules_jq() {
    cat > "$RUN/rules.jq" <<'JQ'
def r($k; $v; $extra): if ($v | length) > 0 then [{type: "field", ($k): $v} + $extra] else [] end;
def oct2($p; $lo; $hi): startswith($p) and ((split(".") | .[1]? | tonumber? // -1) as $n | $n >= $lo and $n <= $hi);
def is_priv: type == "string" and (endswith(":private") or startswith("10.") or startswith("127.") or startswith("192.168.") or startswith("169.254.") or oct2("172."; 16; 31) or oct2("100."; 64; 127) or ((startswith("fc") or startswith("fd")) and contains(":")) or startswith("fe80:") or . == "::1" or . == "::1/128");
if ($lists | length) != 9 or any($lists[]; type != "array") or (.routing.rules | type) != "array"
  then error("неполная конфигурация") else . end
| $lists as [$dd,$di,$pd,$pi,$kd,$ki,$bd,$bi,$via]
| if ($blk == "" and ($kd + $ki | length) > 0) then error("нет выхода для блокировки") else . end
| .routing.rules as $all
| (if $mode == "full" or $mode == "list" then $all | map(select((.outboundTag == "direct"
      and (.domain != null or (((.ip | type) == "array") and ((.ip | length) > 0) and (all(.ip[]; is_priv) | not)))) | not))
   else $all end) as $rules0
| ($rules0 | map(select(.balancerTag and (.inboundTag | not))) | last | .balancerTag) as $main
| ($rules0 | map(select(.inboundTag and .outboundTag and .network == "tcp,udp"
      and (.domain | not) and (.ip | not) and (.port | not) and (.protocol | not)))
      | map({key: .inboundTag[0], value: .outboundTag}) | from_entries) as $exit0
| ((.routing.balancers // []) | map(select(.tag == $main)) | .[0].selector[0] // "") as $b1out
| ($loops[$b1out] // "") as $b1in
| (if $pick != "" and $b1in != "" and $exit0[$b1in] != null then $pick else "" end) as $pk_loop
| (if $pick != "" and $pk_loop == "" then $pick else "" end) as $pk_dir
| (if $pk_loop != "" then $rules0 | map(
      if .inboundTag == [$b1in] and .outboundTag == $exit0[$b1in] then .outboundTag = $pk_loop
      elif .balancerTag == $main and (.inboundTag | not) then del(.balancerTag) + {outboundTag: $b1out}
      else . end)
   elif $pk_dir != "" then $rules0 | map(
      if .balancerTag == $main and (.inboundTag | not) then del(.balancerTag) + {outboundTag: $pk_dir}
      else . end)
   else $rules0 end) as $rules
| ($exit0 + (if $pk_loop == "" then {} else {($b1in): $pk_loop} end)) as $exit
| (if $pk_loop != "" then {outboundTag: $b1out} elif $pk_dir != "" then {outboundTag: $pk_dir} else {balancerTag: $main} end) as $to
| ($pd + $bd) as $pdom
| ($pi + $bi) as $pip
| ($client - ["socks-in", "dns-in"] | map(select(startswith("test-") | not))) as $lan
| if $mode == "list" and ($main == null or ($lan | length) == 0) then error("нет входов для режима list") else . end
| ($servers | map(select((.tag | ltrimstr("srv-") | tonumber? // 0) >= 1) | {type: "field", inboundTag: ["test-" + .tag], outboundTag: .tag})) as $tests
| (if $blk != "" then r("domain"; $kd; {outboundTag: $blk}) + r("ip"; $ki; {outboundTag: $blk}) else [] end
   + r("domain"; $dd; {outboundTag: "direct"}) + r("ip"; $di; {outboundTag: "direct"})
   + ($via | map(r("domain"; .domain; {outboundTag: .tag}) + r("ip"; .ip; {outboundTag: .tag})) | add // [])
   + (if $mode == "all" and ($loops | length) == 0 then r("domain"; $pd; $to) + r("ip"; $pi; $to) else [] end)) as $top
| (if $mode == "list" and $main and ($lan | length) > 0 then
      r("domain"; $pdom; {inboundTag: $lan} + $to)
      + r("ip"; $pip; {inboundTag: $lan} + $to)
      + [{type: "field", inboundTag: $lan, network: "tcp,udp", outboundTag: "direct"}]
   else [] end) as $listmode
| (if $mode == "all" and ($loops | length) > 0 then
     reduce $rules[] as $x ({out: [], seen: {}};
       reduce (($x.inboundTag // []) | map(select($exit[.] != null)))[] as $t (.;
           if .seen[$t] then . else
             .out += (r("domain"; $pd; {inboundTag: [$t], outboundTag: $exit[$t]})
                      + r("ip"; $pi; {inboundTag: [$t], outboundTag: $exit[$t]}))
             | .seen[$t] = true end)
       | .out += [$x]) | .out
   else $rules end) as $body
| .routing.rules = $tests + $top + $listmode + $body
| if has("inbounds") then
    .inbounds = (
        [.inbounds[] | select((.tag | startswith("test-") | not) and .tag != "dns-in" and .tag != "redirect-in")
         | select($fwmode != "tun" or .tag != "tproxy-in")
         | if $fwmode == "tun" and .tag == "socks-in" then ., (.tag = "tun-in" | .port = $tun_port) else . end
         | if .tag == "tproxy-in" and $fwmode == "redirect" then
             .port = $rport
             | (if (.settings | has("network")) then .settings.network = "tcp" else .settings.allowedNetwork = "tcp" end)
             | .streamSettings = {sockopt: {tproxy: "redirect"}}
           else . end]
        + [{tag: "dns-in", listen: "0.0.0.0", port: $dns_port, protocol: "dokodemo-door",
            settings: {address: "1.1.1.1", port: 53, network: "tcp,udp"}}]
        + ($servers | map(select((.tag | ltrimstr("srv-") | tonumber? // 0) >= 1) |
            {tag: ("test-" + .tag), listen: "127.0.0.1", port: ($base + (.tag | ltrimstr("srv-") | tonumber)),
             protocol: "socks", settings: {auth: "noauth", udp: false}})))
    | .outbounds = ((.outbounds // [])
        + (if any((.outbounds // [])[]; .tag == "dns-out") then [] else [{tag: "dns-out", protocol: "dns"}] end))
    | .routing.rules = ([{type: "field", inboundTag: ["dns-in"], outboundTag: "dns-out"}] + .routing.rules)
    | .dns = ((.dns // {servers: ["https://1.1.1.1/dns-query", "https://1.0.0.1/dns-query"], queryStrategy: "UseIPv4"})
        | .servers = ((.servers // ["https://1.1.1.1/dns-query", "https://1.0.0.1/dns-query"])
            + (if any((.servers // [])[]; type == "object" and .address == "localhost" and any((.domains // [])[]; . == "domain:lan")) then []
               else [{address: "localhost", domains: ["domain:lan", "domain:local", "domain:arpa", "domain:home.arpa"], skipFallback: true}] end)))
    | (if $lite then del(.api) else .api = {tag: "api", listen: ("127.0.0.1:" + ($api | tostring)), services: ["RoutingService"]} end)
    | .stats = {}
    | .metrics = {tag: "metrics", listen: ("127.0.0.1:" + ($metrics | tostring))}
    | .policy = ((.policy // {}) | .system = ((.system // {}) + {statsOutboundUplink: true, statsOutboundDownlink: true}))
  else . end
JQ
}

apply_user_rules() {
    local mode file servers loops pick blk fwm
    mode=$(cat "$CONF/mode" 2>/dev/null || echo all)
    fwm=$(fw_mode build)
    {
        for file in direct proxy block; do
            list_to_json "$CONF/$file.list" domain && list_to_json "$CONF/$file.list" ip || return 1
        done
        if [ "$mode" = list ]; then
            ensure_blocked_list >&2
            list_to_json "$CONF/blocked.lst" domain || return 1
            echo "$LIST_MODE_IPS"
        else
            echo '[]'; echo '[]'
        fi
        via_json "$3/.servers" || return 1
    } > "$RUN/lists.json" || return 1
    servers=$(test_servers "$3") || return 1
    if [ "$fwm" = tun ]; then
        # HEV передаёт LAN в SOCKS, отдельного TPROXY-входа в контейнере нет.
        set -- "$1" '["tun-in"]' "$3"
    fi
    loops=$(cat "$3"/*.json | jq -s -c '[.[] | .outbounds[]? | select(.protocol == "loopback")
        | {key: .tag, value: .settings.inboundTag}] | from_entries' 2>/dev/null) || return 1
    blk=$(jq -r '[to_entries[] | select(.value.k == "block") | .key] | .[0] // empty' "$3/.obmap" 2>/dev/null) || return 1
    pick=$(pick_tag "$3/.servers") || return 1
    jq -ec --slurpfile lists "$RUN/lists.json" --arg blk "$blk" \
        --argjson client "$2" --arg mode "$mode" --arg fwmode "$fwm" --argjson lite "$(lite_json)" \
        --argjson servers "$servers" --argjson loops "$loops" --arg pick "$pick" \
        --argjson base "$SRV_PORT_BASE" --argjson api "$API_PORT" --argjson tun_port "$TUN_SOCKS_PORT" \
        --argjson metrics "$METRICS_PORT" --argjson dns_port "$DNS_PORT" --argjson rport "$REDIRECT_PORT" \
        -f "$RUN/rules.jq" "$1" > "$1.u" \
        && mv -f "$1.u" "$1" || { warn "свои правила не применились (jq)"; rm -f "$1.u"; return 1; }
}

pick_tag() {
    local name host t
    [ -s "$CONF/pick" ] || return 0
    name=$(sed -n 1p "$CONF/pick"); host=$(sed -n 2p "$CONF/pick")
    t=$(jq -r --arg n "$name" --arg h "$host" \
        'map(select(if $h != "" then .host == $h else .name == $n end))
         | (map(select(.name == $n)) + .) | .[0].tag // empty' "$1" 2>/dev/null) || return 1
    if [ -n "$t" ]; then
        [ "$2" != raw ] && [ -f "$CONF/pick_down" ] && [ ! -f "$CONF/no_fallback" ] && return 0
        echo "$t"
    fi
}

sync_pick() {
    local tag old
    [ -s "$CONF/pick" ] || { rm -f "$CONF/pick_missing" "$CONF/pick_down"; return 0; }
    tag=$(pick_tag "$1" raw) || return 1
    old=$(sed -n 1p "$CONF/pick")
    if [ -z "$tag" ]; then
        [ -s "$CONF/pick_missing" ] || { ev "выбранного сервера «$old» больше нет — работает «Автовыбор»"; echo "$old" > "$CONF/pick_missing"; }
        rm -f "$CONF/pick_down" "$RUN/pick_fail"
        return 0
    fi
    rm -f "$CONF/pick_missing"
    jq -r --arg t "$tag" '.[] | select(.tag == $t) | .name,.host' "$1" > "$RUN/pick.n" &&
        [ -s "$RUN/pick.n" ] && put "$RUN/pick.n" "$CONF/pick"
}

lite_json() { if [ "$(core_edition)" = lite ]; then echo true; else echo false; fi; }

test_servers() {
    local s t
    s=$(jq -ec 'select(type == "array")' "$1/.servers" 2>/dev/null) || return 1
    if [ "$(edition)" = lite ]; then
        t=$(pick_tag "$1/.servers" raw) || return 1
        echo "$s" | jq -c --arg t "$t" 'map(select(.tag == $t))' 2>/dev/null
    else
        echo "$s"
    fi
}

tune_outbounds() {
    local cfg rt lite=false compat=false
    [ "$(edition)" = lite ] && lite=true
    [ -f "$CONF/hy2_compat" ] && compat=true
    if is_xkeen_mode; then cfg="$1/04_outbounds.json"; rt="$1/05_routing.json"; else cfg="$1/config.json"; rt=$cfg; fi
    jq -ec --slurpfile r "$rt" --argjson lite "$lite" --argjson compat "$compat" '
        ([$r[0].routing.rules[]? | .outboundTag // empty]) as $used
        | ([$r[0].routing.balancers[]? | .selector[]?]) as $bsel
        | .outbounds |= (map(select(($lite | not)
            or ((.tag // "") | startswith("srv-") | not)
            or (.tag as $t | any($used[]; . == $t))
            or (.tag as $t | any($bsel[]; . as $p | ($t // "") | startswith($p)))))
            | map(if ($compat | not) and .protocol == "hysteria" and (.streamSettings.finalmask.quicParams | type) == "object" then
                .streamSettings.finalmask.quicParams += {
                    disableChromeParrot: true, initStreamReceiveWindow: 262144, initConnectionReceiveWindow: 524288,
                    maxStreamReceiveWindow: (if $lite then 1048576 else 2097152 end),
                    maxConnectionReceiveWindow: (if $lite then 2097152 else 5242880 end)}
              else . end))' "$cfg" > "$cfg.l" && mv -f "$cfg.l" "$cfg"
}

strip_jsonc() {
    awk '
    BEGIN { blk = 0 }
    {
        line = $0; out = ""; i = 1; n = length(line); ins = 0
        while (i <= n) {
            c = substr(line, i, 1); c2 = substr(line, i, 2)
            if (blk) {
                if (c2 == "*/") { blk = 0; i += 2 } else i++
            } else if (ins) {
                if (c == "\\" && i < n) { out = out substr(line, i, 2); i += 2 }
                else { out = out c; if (c == "\"") ins = 0; i++ }
            } else if (c == "\"") {
                ins = 1; out = out c; i++
            } else if (c2 == "//") {
                break
            } else if (c2 == "/*") {
                blk = 1; i += 2
            } else {
                out = out c; i++
            }
        }
        print out
    }' "$@"
}

client_tags() {
    local f t
    if ! is_xkeen_mode; then
        jq -ec '[.inbounds[].tag]' "$1/config.json"
    else
        t=$(for f in "$XCONF"/*.json; do
                [ -f "$f" ] && grep -q '"inbounds"' "$f" 2>/dev/null && strip_jsonc "$f"
            done | jq -c -s '[.[] | .inbounds[]? | .tag] + ["socks-in"] | unique' 2>/dev/null)
        [ -n "$t" ] || return 1
        echo "$t"
    fi
}

keenetic_multiline() {
    local f
    is_xkeen_mode || return 0
    for f in "$1"/*.json; do
        [ -f "$f" ] || continue
        jq -e --tab . "$f" > "$f.m" 2>/dev/null && mv -f "$f.m" "$f" || return 1
    done
}

user_rules_into() {
    local f tags
    if is_xkeen_mode; then f="$1/05_routing.json"; else f="$1/config.json"; fi
    [ -s "$f" ] || return 1
    [ -f "$CONF/debug" ] && mv -f "$CONF/debug" "$CONF/journal"
    write_rules_jq || return 1
    tags=$(client_tags "$1") && apply_user_rules "$f" "$tags" "$1" || return 1
    tune_outbounds "$1" && keenetic_multiline "$1" || return 1
    if [ "$(core_edition)" = lite ] && jq -es 'any(.[] | .outbounds[]?; .streamSettings.network == "grpc")' "$1"/*.json >/dev/null; then
        warn "Для gRPC нужно полное ядро Xray. Выберите full или подписку без gRPC."
        return 1
    fi
    if ! is_xkeen_mode && [ -f "$CONF/journal" ]; then
        jq -c --arg a "$JOURNAL" '.log.access = $a | .log.dnsLog = false' "$f" > "$f.d" && mv -f "$f.d" "$f"
    fi
}

keenetic_socks_inbound() {
    local s xin xlog
    s=$(test_servers "$1") || return 1
    xin=$([ -f "$XCONF/03_inbounds.json" ] && strip_jsonc "$XCONF/03_inbounds.json" | jq -c '[.inbounds[]? | select(.tag and (.protocol == "tunnel" or .protocol == "dokodemo-door"))]' 2>/dev/null)
    [ -n "$xin" ] || xin='[]'
    xlog=null
    if [ -f "$CONF/journal" ]; then
        xlog=$([ -f "$XCONF/01_log.json" ] && strip_jsonc "$XCONF/01_log.json" | jq -c --arg a "$JOURNAL" '(.log // {}) + {access: $a, dnsLog: false}
            | if ((.loglevel // "") | ascii_downcase) == "none" then .loglevel = "warning" | .error = "none" else . end' 2>/dev/null)
        [ -n "$xlog" ] || xlog=$(jq -n -c --arg a "$JOURNAL" '{access: $a, loglevel: "warning", error: "none"}')
    fi
    jq -n --tab --argjson s "$s" --argjson xin "$xin" --argjson xlog "$xlog" --argjson port "$SOCKS_PORT" \
        --argjson base "$SRV_PORT_BASE" --argjson api "$API_PORT" --argjson metrics "$METRICS_PORT" --argjson lite "$(lite_json)" '
        (if $lite then {} else {api: {tag: "api", listen: ("127.0.0.1:" + ($api | tostring)), services: ["RoutingService"]}} end)
        + {stats: {}, metrics: {tag: "metrics", listen: ("127.0.0.1:" + ($metrics | tostring))},
         inbounds: (
           ($xin | map(((.settings.allowedNetwork // .settings.network // "tcp") | ascii_downcase) as $n
                | .sniffing = {enabled: true, routeOnly: false,
                    destOverride: ((if ($n | contains("tcp")) then ["http", "tls"] else [] end)
                                  + (if ($n | contains("udp")) then ["quic"] else [] end))}))
           + [{tag: "socks-in", listen: "127.0.0.1", port: $port, protocol: "socks",
               settings: {udp: true, auth: "noauth"}, sniffing: {enabled: true, destOverride: ["http", "tls"], routeOnly: false}}]
           + ($s | map(select((.tag | ltrimstr("srv-") | tonumber? // 0) >= 1) |
                       {tag: ("test-" + .tag), listen: "127.0.0.1", port: ($base + (.tag | ltrimstr("srv-") | tonumber)),
                        protocol: "socks", settings: {auth: "noauth", udp: false}})))}
        + (if $xlog then {log: $xlog} else {} end)'
}

keenetic_policy() {
    local p
    p=$([ -f "$CONF/xkeen-original/06_policy.json" ] && strip_jsonc "$CONF/xkeen-original/06_policy.json" \
        | jq --tab '.policy.system = ((.policy.system // {}) + {statsOutboundUplink: true, statsOutboundDownlink: true})' 2>/dev/null)
    if [ -n "$p" ]; then echo "$p"
    else echo '{"policy":{"levels":{"0":{"uplinkOnly":0,"downlinkOnly":0}},"system":{"statsOutboundUplink":true,"statsOutboundDownlink":true}}}'
    fi
}

backup_keenetic_once() {
    local f dir="$CONF/xkeen-original"
    mkdir -p "$dir" || return 1
    for f in $KEENETIC_FILES; do
        [ -f "$dir/$f" ] || [ -f "$dir/$f.none" ] && continue
        if [ "$f" = 03_syncvpn_socks.json ] && { [ -f "$dir/04_outbounds.json" ] || [ -f "$dir/04_outbounds.json.none" ]; } &&
            grep -q '"socks-in"' "$XCONF/$f" 2>/dev/null && grep -q "$SOCKS_PORT" "$XCONF/$f"; then
            touch "$dir/$f.none" || return 1
            continue
        fi
        if [ -f "$XCONF/$f" ]; then
            cp "$XCONF/$f" "$dir/$f.new" && mv -f "$dir/$f.new" "$dir/$f" || return 1
        else
            touch "$dir/$f.none" || return 1
        fi
    done
    return 0
}

restore_keenetic() {
    local f dir="$CONF/xkeen-original"
    for f in $KEENETIC_FILES; do
        if [ -f "$dir/$f" ]; then
            cp "$dir/$f" "$CONF/restore.tmp" && mv -f "$CONF/restore.tmp" "$XCONF/$f" || return 1
        elif [ -f "$dir/$f.none" ]; then
            rm -f "$XCONF/$f" || return 1
        fi
    done
    return 0
}

test_config() {
    local t rc
    if ! is_xkeen_mode; then
        env $(go_env) XRAY_LOCATION_ASSET="$ASSET" "$XBIN" run -test -c "$1/config.json" >"$RUN/test.log" 2>&1
    else
        t="$RUN/testdir"; rm -rf "$t" && mkdir -p "$t" || return 1
        backup_keenetic_once || return 1
        cp "$XCONF"/*.json "$t"/ 2>/dev/null || return 1
        keenetic_socks_inbound "$1" > "$1/03_syncvpn_socks.json" &&
            keenetic_policy > "$1/06_policy.json" && cp "$1"/*.json "$t"/ || return 1
        env $(go_env) XRAY_LOCATION_ASSET="$ASSET" "$XBIN" run -test -confdir "$t" >"$RUN/test.log" 2>&1
    fi
    rc=$?
    [ $rc -eq 0 ] || { warn "Xray не принял конфиг:"; tail -n 5 "$RUN/test.log" >&2; }
    return $rc
}

pool_only() {
    local f
    for f in "$@"; do [ -f "$XCONF/$f" ] || return 1; done
    ( cd "$XCONF" && cat "$@" ) > "$RUN/sig.live" && ( cd "$RUN/new" && cat "$@" ) > "$RUN/sig.new" || return 1
    jq -e -n --slurpfile a "$RUN/sig.live" --slurpfile b "$RUN/sig.new" '
        def host: (.settings // {}) | (.address // .server // .vnext[0].address // .servers[0].address // "");
        def pool: ((((.protocol // "") as $p | ["freedom", "blackhole", "loopback", "dns"] | any(. == $p))) | not)
            and ((.tag // "") | startswith("srv-") | not);
        def hosts: [.[] | .outbounds[]? | select(pool) | "full:" + host];
        def norm($ign): map(
            (if (.outbounds | type) == "array" then .outbounds |= map(if pool then {tag, protocol, quic: .streamSettings.finalmask.quicParams} else . end) else . end)
            | (if (.dns.servers | type) == "array" then .dns.servers |= map(
                if type == "object" and (.domains | type) == "array" then .domains = ((.domains - $ign) | unique) else . end)
               else . end));
        (($a | hosts) + ($b | hosts)) as $ign | ($a | norm($ign)) == ($b | norm($ign))' >/dev/null 2>&1
    f=$?; rm -f "$RUN/sig.live" "$RUN/sig.new"
    return $f
}

pool_due() {
    [ "$SV_POOL_NOW" = 1 ] && return 0
    case "$(date -u +%H)" in 00|01) return 0 ;; esac
    [ -f "$CONF/pool_held" ] && [ "$(age "$CONF/pool_held")" -ge "$POOL_HOLD" ]
}

restore_config() {
    local f
    rm -f "$RUN/fw_live"
    for f in $REPLACED; do
        if [ -f "$CONF/rollback/$f" ]; then mv -f "$CONF/rollback/$f" "$XCONF/$f" || return 1
        else rm -f "$XCONF/$f" || return 1; fi
    done
}

apply_files() {
    local f list diff=
    REPLACED=; applied=unchanged
    if ! is_xkeen_mode; then
        mkdir -p "$XCONF" || return 1
        list=config.json
    else
        list=$(cd "$RUN/new" && ls *.json) || return 1
    fi
    for f in $list; do cmp -s "$RUN/new/$f" "$XCONF/$f" || diff="$diff $f"; done
    [ -n "$diff" ] || return 0
    applied=config
    if [ "$1" != all ] && pool_only $list; then
        if ! pool_due; then
            [ -f "$CONF/pool_held" ] || { touch "$CONF/pool_held"; ev "«Автовыбор»: ноды пула обновлены в фоне — без перезапуска"; }
            applied=held
            return 0
        fi
        applied=pool
    fi
    rm -rf "$CONF/rollback" "$CONF/stage" && mkdir "$CONF/rollback" "$CONF/stage" || return 1
    for f in $diff; do
        cp "$RUN/new/$f" "$CONF/stage/$f" || return 1
        if [ -f "$XCONF/$f" ]; then cp "$XCONF/$f" "$CONF/rollback/$f" || return 1; fi
    done
    for f in $diff; do
        mv -f "$CONF/stage/$f" "$XCONF/$f" || { restore_config; return 1; }
        rm -f "$RUN/fw_live"
        REPLACED="$REPLACED $f"
    done
    return 0
}

record_live() {
    if [ "$applied" != held ]; then
        rm -f "$CONF/pool_held"
        put "$RUN/new/.pool" "$CONF/pool" && put "$RUN/new/.obmap" "$CONF/live.obmap" || return 1
    fi
    sync_pick "$RUN/new/.servers" && put "$RUN/new/.servers" "$CONF/live.servers" || return 1
    rm -rf "$CONF/rollback" "$CONF/stage"
}

hook_add() {
    local file=$1 line=$2
    mkdir -p "$(dirname "$file")"
    if [ ! -f "$file" ]; then
        printf '#!/bin/sh\n' > "$file"
        chmod 755 "$file"
    fi
    grep -qF "$HOOK_MARK" "$file" 2>/dev/null && sed -i "/$HOOK_MARK/d" "$file"
    # Не оставляем хук после завершающего exit 0.
    awk -v hook="$line  $HOOK_MARK" '
      !done && /^exit([ \t]+0)?[ \t]*$/ { print hook; done=1 }
      {print}
      END {if(!done) print hook}' "$file" > "$file.tmp.$$" &&
        mv -f "$file.tmp.$$" "$file" || return 1
    chmod 755 "$file"
}

hook_del() {
    [ -f "$1" ] && grep -qF "$HOOK_MARK" "$1" 2>/dev/null && sed -i "/$HOOK_MARK/d" "$1"
    return 0
}

owned_xray_pids() {
    local p
    for p in $(pidof xray xray-core 2>/dev/null); do
        tr '\000' '\n' < "/proc/$p/cmdline" 2>/dev/null | grep -Fxq "$XCONF/config.json" && echo "$p"
    done
    return 0
}

kill_xray() {
    local p i=0
    for p in $(owned_xray_pids); do
        kill "$p" 2>/dev/null || :
    done
    while [ "$i" -lt 5 ] && [ -n "$(owned_xray_pids)" ]; do
        sleep 1; i=$((i + 1))
    done
    for p in $(owned_xray_pids); do
        kill -9 "$p" 2>/dev/null || :
    done
}

write_hotplug() {
    local f=${1:-$HOTPLUG_IFACE}
    mkdir -p "$(dirname "$f")"
    cat > "$RUN/hotplug.n" <<EOF
#!/bin/sh
if [ "\$ACTION" = ifup ] && [ -x "$BIN" ]; then "$BIN" fw-ifup >/dev/null 2>&1 || :; fi
EOF
    chmod 755 "$RUN/hotplug.n" && put "$RUN/hotplug.n" "$f"

    if [ "$FW_BACKEND" = nft ] && command -v uci >/dev/null 2>&1; then
        cat > "$RUN/fw-inc.n" <<EOF
#!/bin/sh
[ -x "$BIN" ] && [ ! -f "$CONF/off" ] && [ ! -f "$CONF/pending" ] && "$BIN" fw-ifup >/dev/null 2>&1
exit 0
EOF
        chmod 755 "$RUN/fw-inc.n" && put "$RUN/fw-inc.n" "$CONF/fw-include.sh"
        uci -q set firewall.syncvpn=include
        uci -q set firewall.syncvpn.type=script
        uci -q set firewall.syncvpn.path="$CONF/fw-include.sh"
        uci -q set firewall.syncvpn.fw4_compatible=1
        uci -q commit firewall 2>/dev/null || :
    else
        mkdir -p "$(dirname "$HOTPLUG_FW")"
        cat > "$RUN/hotplug-fw.n" <<EOF
#!/bin/sh
if [ -x "$BIN" ]; then "$BIN" fw-ifup >/dev/null 2>&1 || :; fi
EOF
        chmod 755 "$RUN/hotplug-fw.n" && put "$RUN/hotplug-fw.n" "$HOTPLUG_FW"
    fi
}

write_init_openwrt() {
    local f=${1:-/etc/init.d/syncvpn}
    cat > "$f" <<'EOF'
#!/bin/sh /etc/rc.common
START=99
STOP=10
USE_PROCD=1

start_service() {
    [ -f /etc/syncvpn/off ] || [ -f /etc/syncvpn/pending ] && return 0
    /usr/bin/syncvpn ensure-core || return 1
    [ -s /etc/syncvpn/xray/config.json ] || return 1
    procd_open_instance xray
    procd_set_param command "$(cat /etc/syncvpn/xray_path 2>/dev/null || echo /usr/bin/xray)" run -c /etc/syncvpn/xray/config.json
    procd_set_param env XRAY_LOCATION_ASSET=/etc/syncvpn $(/usr/bin/syncvpn go-env)
    procd_set_param limits nofile="65535 65535"
    procd_set_param respawn 3600 5 0
    procd_set_param stderr 1
    procd_close_instance
    procd_open_instance fw
    procd_set_param command /usr/bin/syncvpn fw-wait-up
    procd_close_instance
}

stop_service() {
    /usr/bin/syncvpn fw-down
}
EOF
    chmod 755 "$f"
}

write_init_entware() {
    local f=/opt/etc/init.d/S95syncvpn
    mkdir -p /opt/etc/init.d /opt/var/run
    cat > "$RUN/S95syncvpn.n" <<EOF
#!/bin/sh
export PATH=/opt/sbin:/opt/bin:/usr/sbin:/usr/bin:/sbin:/bin
PIDF=/opt/var/run/syncvpn-xray.pid
start() {
    [ -f "$CONF/off" ] || [ -f "$CONF/pending" ] && return 0
    [ -s "$XCONF/config.json" ] || return 0
    [ -f "\$PIDF" ] && "$BIN" core-owned "\$(cat "\$PIDF" 2>/dev/null)" && return 0
    ulimit -n 65535 2>/dev/null || :
    env XRAY_LOCATION_ASSET="$ASSET" \$("$BIN" go-env) "\$("$BIN" xray-path)" run -c "$XCONF/config.json" >/dev/null 2>&1 &
    echo \$! > "\$PIDF"
    "$BIN" fw-wait-up >/dev/null 2>&1 &
}
stop() {
    "$BIN" fw-down >/dev/null 2>&1
    "$BIN" core-stop
    rm -f "\$PIDF"
}
case "\$1" in
    start) start ;;
    stop) stop ;;
    restart) stop; sleep 1; start ;;
    *) echo "\$0 start|stop|restart" ;;
esac
EOF
    chmod 755 "$RUN/S95syncvpn.n" && put "$RUN/S95syncvpn.n" "$f"
}

write_init_linux() {
    if [ "$INIT_SYS" = systemd ]; then
        cat > "$RUN/syncvpn.service.n" <<EOF
[Unit]
Description=SyncVPN Router Gateway
After=network-online.target
Wants=network-online.target
ConditionPathExists=$XCONF/config.json
ConditionPathExists=!$CONF/off
ConditionPathExists=!$CONF/pending

[Service]
Type=simple
ExecStartPre=$BIN ensure-core
ExecStart=/bin/sh -c 'exec env XRAY_LOCATION_ASSET=$ASSET \$($BIN go-env) \$($BIN xray-path) run -c $XCONF/config.json'
ExecStartPost=$BIN fw-wait-up
ExecStopPost=$BIN fw-down
Restart=always
RestartSec=5
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF
        put "$RUN/syncvpn.service.n" /etc/systemd/system/syncvpn.service
        systemctl daemon-reload >/dev/null 2>&1 || :
    elif [ "$INIT_SYS" = openrc ]; then
        cat > "$RUN/syncvpn.openrc.n" <<EOF
#!/sbin/openrc-run
command="\$($BIN xray-path)"
command_args="run -c $XCONF/config.json"
command_background=true
pidfile=/run/syncvpn-xray.pid
depend() { need net; }
start_pre() { [ ! -f "$CONF/off" ] && [ ! -f "$CONF/pending" ] || return 1; "$BIN" ensure-core || return 1; export XRAY_LOCATION_ASSET="$ASSET" \$("$BIN" go-env); }
start_post() { "$BIN" fw-wait-up >/dev/null 2>&1; }
stop_post() { "$BIN" fw-down >/dev/null 2>&1; }
EOF
        chmod 755 "$RUN/syncvpn.openrc.n" && put "$RUN/syncvpn.openrc.n" /etc/init.d/syncvpn
    fi
}

service_install() {
    case "$PLATFORM" in
        openwrt)
            write_init_openwrt
            write_hotplug
            /etc/init.d/syncvpn enable >/dev/null 2>&1 ;;
        keenetic)
            if is_xkeen_mode; then
                if ! grep -q 'name_client="xray"' /opt/etc/init.d/S05xkeen 2>/dev/null; then
                    say "переключаю XKeen на ядро Xray"
                    xkeen -xray >/dev/null 2>&1 || warn "xkeen -xray не прошёл"
                fi
                xkeen_autostart on
                core_env
            else
                write_init_entware
                mkdir -p /opt/etc/ndm/netfilter.d
                cat > "$RUN/ndm-nf.n" <<EOF
#!/bin/sh
[ "\$type" = iptables ] || [ "\$type" = ip6tables ] || exit 0
case "\$table" in mangle|nat|filter|"") ;; *) exit 0 ;; esac
[ -x "$BIN" ] && "$BIN" fw-ifup >/dev/null 2>&1
EOF
                chmod 755 "$RUN/ndm-nf.n" && put "$RUN/ndm-nf.n" /opt/etc/ndm/netfilter.d/095-syncvpn.sh
            fi ;;
        merlin)
            write_init_entware
            hook_add /jffs/scripts/firewall-start "$BIN fw-ifup >/dev/null 2>&1"
            hook_add /jffs/scripts/nat-start "$BIN fw-ifup >/dev/null 2>&1"
            hook_add /jffs/scripts/services-start "[ -x $BIN ] && { $BIN cron-install >/dev/null 2>&1; /opt/etc/init.d/S95syncvpn start >/dev/null 2>&1; /opt/etc/init.d/S99syncvpn-ui start >/dev/null 2>&1; }"
            hook_add /jffs/scripts/post-mount "[ -x $BIN ] && { $BIN cron-install >/dev/null 2>&1; /opt/etc/init.d/S95syncvpn start >/dev/null 2>&1; /opt/etc/init.d/S99syncvpn-ui start >/dev/null 2>&1; }" ;;
        padavan)
            write_init_entware
            hook_add /etc/storage/post_firewall.sh "$BIN fw-ifup >/dev/null 2>&1"
            command -v mtd_storage.sh >/dev/null 2>&1 && mtd_storage.sh save >/dev/null 2>&1 || : ;;
        mikrotik)
            return 0 ;;
        linux)
            write_init_linux
            [ "$INIT_SYS" = systemd ] && systemctl enable syncvpn >/dev/null 2>&1 || :
            [ "$INIT_SYS" = openrc ] && rc-update add syncvpn default >/dev/null 2>&1 || : ;;
    esac
}

core_env() {
    local f l
    if [ "$PLATFORM" = openwrt ]; then
        [ -f /etc/init.d/syncvpn ] || return 0
        write_init_openwrt "$RUN/init.n" && put "$RUN/init.n" /etc/init.d/syncvpn
        write_hotplug
        return 0
    fi
    is_xkeen_mode || return 0
    f=/opt/etc/init.d/S05xkeen
    [ -f "$f" ] || return 0
    set -- $(go_env)
    l="[ -n \"\$GOMEMLIMIT\" ] || export ${1}"
    [ -n "$2" ] && l="$l; [ -n \"\$GOGC\" ] || export ${2}"
    l="$l  $GOMEM_MARK"
    grep -qxF "$l" "$f" && return 0
    if grep -q '^PATH=' "$f"; then
        grep -vF "$GOMEM_MARK" "$f" | awk -v l="$l" '{ print } !d && /^PATH=/ { print l; d = 1 }'
    else
        grep -vF "$GOMEM_MARK" "$f" | { IFS= read -r first; echo "$first"; echo "$l"; cat; }
    fi > /opt/etc/init.d/.syncvpn-S05 && chmod 755 /opt/etc/init.d/.syncvpn-S05 && mv -f /opt/etc/init.d/.syncvpn-S05 "$f"
}

core_env_remove() {
    [ -f /opt/etc/init.d/S05xkeen ] && grep -qF "$GOMEM_MARK" /opt/etc/init.d/S05xkeen && sed -i "/$GOMEM_MARK/d" /opt/etc/init.d/S05xkeen
    return 0
}

xkeen_run() {
    mark_mono "$RUN/xkeen_run"
    XKEEN_FOREGROUND=1 xkeen "$1" >/dev/null 2>&1
}

xkeen_autostart() {
    local f=/opt/etc/init.d/S05xkeen
    [ -f "$f" ] || return 0
    if [ "$1" = off ]; then
        grep -q '^start_auto="on"' "$f" && sed -i 's/^start_auto="on"/start_auto="off"/' "$f" && touch "$CONF/xkeen_auto_off"
    elif [ -f "$CONF/xkeen_auto_off" ]; then
        sed -i 's/^start_auto="off"/start_auto="on"/' "$f"; rm -f "$CONF/xkeen_auto_off"
    fi
    return 0
}

restart_proxy() {
    rm -f "$RUN/auto_now" "$RUN/check" "$RUN/vpn_health"
    [ -f "$CONF/off" ] || [ -f "$CONF/pending" ] && { say "VPN не запущен: конфиг сохранён"; return 0; }
    case "$PLATFORM" in
        openwrt) /etc/init.d/syncvpn restart >/dev/null 2>&1 ;;
        keenetic)
            if is_xkeen_mode; then
                xkeen_run -restart || { warn "xkeen -restart не прошёл — смотрите xkeen -status"; return 1; }
            else
                /opt/etc/init.d/S95syncvpn restart >/dev/null 2>&1
            fi ;;
        merlin|padavan) /opt/etc/init.d/S95syncvpn restart >/dev/null 2>&1 ;;
        mikrotik)
            kill_xray
            env XRAY_LOCATION_ASSET="$ASSET" $(go_env) "$XBIN" run -c "$XCONF/config.json" >/dev/null 2>&1 & ;;
        linux)
            if [ "$INIT_SYS" = systemd ]; then systemctl restart syncvpn >/dev/null 2>&1
            elif [ "$INIT_SYS" = openrc ]; then rc-service syncvpn restart >/dev/null 2>&1
            else
                fw_down; kill_xray
                env XRAY_LOCATION_ASSET="$ASSET" $(go_env) "$XBIN" run -c "$XCONF/config.json" >/dev/null 2>&1 &
                fw_wait_up
            fi ;;
    esac
}

restart_checked() {
    if restart_proxy; then
        [ -f "$CONF/off" ] || [ -f "$CONF/pending" ] && return 0
        if wait_core 60 && { [ -z "$NEW_URL" ] || probe "$SOCKS_PORT" 8 "$PING_URL_DEFAULT"; }; then
            is_xkeen_mode && return 0
            if proxy_listening; then
                if [ "$PLATFORM" = mikrotik ]; then
                    # При первом пуске HEV запускается после завершения install.
                    return 0
                fi
                { fw_ready || fw_up; } && return 0
            fi
        fi
    fi
    warn "не удалось проверить запуск и соединение — возвращаю прежний конфиг"
    if [ -n "$REPLACED" ]; then
        restore_config || return 1
        if is_xkeen_mode || [ -s "$XCONF/config.json" ]; then restart_proxy
        else
            fw_down
            case "$PLATFORM" in
                openwrt) /etc/init.d/syncvpn stop >/dev/null 2>&1 ;;
                linux) [ "$INIT_SYS" != systemd ] || systemctl stop syncvpn >/dev/null 2>&1; kill_xray ;;
                *) kill_xray ;;
            esac
        fi
    fi
    return 1
}

disable_conflicts() {
    [ "$PLATFORM" = openwrt ] || return 0
    local s
    for s in podkop netshift passwall passwall2 homeproxy openclash nikki sing-box; do
        [ -x "/etc/init.d/$s" ] || continue
        "/etc/init.d/$s" enabled 2>/dev/null || continue
        say "выключаю $s (конфликтует с перехватом трафика)"
        "/etc/init.d/$s" stop >/dev/null 2>&1; "/etc/init.d/$s" disable
        echo "$s" >> "$CONF/disabled_services"
    done
}

cron_running() {
    pidof crond >/dev/null 2>&1 || pidof cron >/dev/null 2>&1
}

cron_install() {
    local h m n hh want cur
    h=$(hwid | md5sum | cut -c1-4)
    case "$h" in [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;; *) h=0000 ;; esac
    m=$(( 0x$h % 60 ))
    n=$(jq -r '.hours // 1 | floor' "$(subinfo_file)" 2>/dev/null || :)
    case "$n" in ''|*[!0-9]*) n=1 ;; esac
    [ "$n" -lt 1 ] && n=1; [ "$n" -gt 24 ] && n=24
    if [ "$n" -eq 1 ]; then hh='*'; else hh="*/$n"; fi

    if [ "$PLATFORM" = merlin ]; then
        cru d syncvpn_upd >/dev/null 2>&1 || :
        cru d syncvpn_wd >/dev/null 2>&1 || :
        cru a syncvpn_upd "$m $hh * * * $BIN update >/dev/null 2>&1" || return 1
        cru a syncvpn_wd "*/5 * * * * $BIN watchdog >/dev/null 2>&1"
        return $?
    fi

    if [ "$PLATFORM" = linux ] && [ "$CRONTAB" = /etc/cron.d/syncvpn ]; then
        mkdir -p "$(dirname "$CRONTAB")"
        printf '%s %s * * * root %s update >/dev/null 2>&1\n*/5 * * * * root %s watchdog >/dev/null 2>&1\n' \
            "$m" "$hh" "$BIN" "$BIN" > "$RUN/cron.n" && chmod 644 "$RUN/cron.n" && put "$RUN/cron.n" "$CRONTAB"
        return $?
    fi

    mkdir -p "$(dirname "$CRONTAB")"; touch "$CRONTAB"
    want=$(printf '%s %s * * * %s update >/dev/null 2>&1\n*/5 * * * * %s watchdog >/dev/null 2>&1\n' "$m" "$hh" "$BIN" "$BIN")
    cur=$(grep -E 'syncvpn (update|watchdog)([[:space:]]|$)' "$CRONTAB" 2>/dev/null || true)
    if [ "$1" = quiet ] && [ "$cur" = "$want" ]; then
        chmod 600 "$CRONTAB" 2>/dev/null || :
        cron_kick
        return $?
    fi
    { grep -vE 'syncvpn (update|watchdog)([[:space:]]|$)' "$CRONTAB" 2>/dev/null || true; printf '%s\n' "$want"; } > "$CRONTAB.tmp.$$" \
        && (chmod 600 "$CRONTAB.tmp.$$" 2>/dev/null || true) \
        && mv -f "$CRONTAB.tmp.$$" "$CRONTAB" || { rm -f "$CRONTAB.tmp.$$"; return 1; }
    cron_kick restart || return 1
    [ "$1" = quiet ] && ev "расписание: подписка раз в $n ч, сторож каждые 5 мин"
    return 0
}

cron_kick() {
    local s c
    if [ "$PLATFORM" = linux ] && [ "$INIT_SYS" = openrc ] && [ "$CRONTAB" = /etc/crontabs/root ]; then
        rc-update add crond default >/dev/null 2>&1
        rc-service crond start >/dev/null 2>&1
        return
    fi
    if [ "$PLATFORM" = openwrt ]; then
        [ "$1" = restart ] && { /etc/init.d/cron enable 2>/dev/null; /etc/init.d/cron restart >/dev/null 2>&1; }
        return 0
    fi
    [ "$PLATFORM" = merlin ] || [ "$PLATFORM" = linux ] || [ "$PLATFORM" = mikrotik ] && return 0
    [ "$1" != restart ] && cron_running && return 0
    for s in /opt/etc/init.d/S05crond /opt/etc/init.d/S10cron; do
        [ -x "$s" ] || continue
        if [ "$1" = restart ]; then "$s" restart >/dev/null 2>&1
        else cron_running || "$s" start >/dev/null 2>&1; fi
        sleep 1
        cron_running && return 0
    done
    if [ ! -x /opt/etc/init.d/S10cron ] && opkg install cron >/dev/null 2>&1 && [ -x /opt/etc/init.d/S10cron ]; then
        /opt/etc/init.d/S10cron start >/dev/null 2>&1; sleep 1
        cron_running && { ev "поставлен и запущен cron"; return 0; }
    fi
    for c in /opt/sbin/crond /opt/bin/crond; do
        [ -x "$c" ] && "$c" -L /dev/null >/dev/null 2>&1 && sleep 1 && cron_running && return 0
    done
    for c in /opt/sbin/cron /opt/bin/cron; do
        [ -x "$c" ] && "$c" -s >/dev/null 2>&1 && sleep 1 && cron_running && return 0
    done
    warn "не запущен cron — автообновление не работает (opkg install cron)"
    return 1
}

cron_remove() {
    if [ "$PLATFORM" = merlin ]; then
        cru d syncvpn_upd >/dev/null 2>&1 || :
        cru d syncvpn_wd >/dev/null 2>&1 || :
        return 0
    fi
    if [ "$PLATFORM" = linux ] && [ "$CRONTAB" = /etc/cron.d/syncvpn ]; then
        rm -f "$CRONTAB"
        return 0
    fi
    [ -f "$CRONTAB" ] || return 0
    { grep -vE 'syncvpn (update|watchdog)([[:space:]]|$)' "$CRONTAB" 2>/dev/null || true; } > "$CRONTAB.tmp.$$" \
        && (chmod 600 "$CRONTAB.tmp.$$" 2>/dev/null || true) \
        && mv -f "$CRONTAB.tmp.$$" "$CRONTAB" || rm -f "$CRONTAB.tmp.$$"
}

ui_url() {
    local a
    a=$(lan_ip) || return 1
    if [ "$PLATFORM" = openwrt ] && [ -f /www/luci-static/resources/view/syncvpn.js ]; then
        echo "http://$a/cgi-bin/luci/admin/services/syncvpn (LuCI → Службы → SyncVPN)"
    elif [ -f "$UI_DIR/index.html" ]; then
        echo "http://$a:$UI_PORT"
    else
        return 1
    fi
}

install_ui() {
    local p n d lt need="" bind_ip ui_init pidf logf
    if [ "$PLATFORM" = mikrotik ] && [ -s "$UI_DIR/index.html" ]; then
        return 0
    fi
    fetch "$BASE_URL/SHA256SUMS" "$RUN/SHA256SUMS" || { warn "веб-интерфейс не скачался"; return 0; }
    if [ "$PLATFORM" = openwrt ] && [ -d /www/luci-static/resources ]; then
        for p in $LUCI_FILES; do
            n=${p%%:*}
            fetch "$BASE_URL/$n" "$RUN/$n" && sums_ok "$RUN/$n" "$n" || { warn "веб-интерфейс LuCI не скачался"; return 0; }
        done
        for p in $LUCI_FILES; do
            n=${p%%:*}; d=${p#*:}
            mkdir -p "$(dirname "$d")" && chmod 644 "$RUN/$n" && put "$RUN/$n" "$d"
        done
        rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null
        /etc/init.d/rpcd reload >/dev/null 2>&1
        return 0
    fi

    fetch "$BASE_URL/keenetic-ui.html" "$RUN/ui.html" && sums_ok "$RUN/ui.html" keenetic-ui.html \
        || { warn "веб-интерфейс не скачался"; return 0; }

    if ! command -v lighttpd >/dev/null 2>&1; then
        if command -v apt-get >/dev/null 2>&1; then
            pkg_add lighttpd || { warn "не поставился lighttpd — управление командами syncvpn"; return 0; }
        elif command -v apk >/dev/null 2>&1; then
            if [ "$PLATFORM" = openwrt ]; then pkg_add lighttpd lighttpd-mod-cgi
            else pkg_add lighttpd; fi || { warn "не поставился lighttpd — управление командами syncvpn"; return 0; }
        else
            pkg_add lighttpd lighttpd-mod-cgi || { warn "не поставился lighttpd — управление командами syncvpn"; return 0; }
        fi
    elif command -v opkg >/dev/null 2>&1 && ! opkg list-installed 2>/dev/null | grep -q '^lighttpd-mod-cgi '; then
        pkg_add lighttpd-mod-cgi || :
    fi
    lt=$(command -v lighttpd || echo /opt/sbin/lighttpd)
    [ -x "$lt" ] || { warn "lighttpd не найден"; return 0; }

    if [ "$PLATFORM" = openwrt ] || [ "$PLATFORM" = linux ]; then
        pidf=/var/run/syncvpn-ui.pid; logf=/tmp/syncvpn-ui.log; ui_init=/etc/init.d/syncvpn-ui
    else
        pidf=/opt/var/run/syncvpn-ui.pid; logf=/opt/var/log/syncvpn-ui.log; ui_init=/opt/etc/init.d/S99syncvpn-ui
    fi
    mkdir -p "$UI_DIR" "$(dirname "$pidf")" "$(dirname "$logf")"
    put "$RUN/ui.html" "$UI_DIR/index.html"
    printf '#!/bin/sh\nexport PATH=/opt/sbin:/opt/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\nexec %s cgi\n' "$BIN" > "$RUN/api.cgi.n"
    chmod 755 "$RUN/api.cgi.n" && put "$RUN/api.cgi.n" "$UI_DIR/api.cgi"

    bind_ip=$(lan_ip)
    [ -n "$bind_ip" ] || bind_ip=127.0.0.1
    cat > "$RUN/lighttpd.conf.n" <<EOF
server.bind = "$bind_ip"
server.document-root = "$UI_DIR"
server.port = $UI_PORT
server.pid-file = "$pidf"
server.errorlog = "$logf"
server.modules = ( "mod_cgi" )
server.max-request-size = 512
server.tag = "syncvpn"
index-file.names = ( "index.html" )
cgi.assign = ( ".cgi" => "" )
mimetype.assign = ( ".html" => "text/html; charset=utf-8" )
EOF
    put "$RUN/lighttpd.conf.n" "$CONF/lighttpd.conf"

    if [ "$PLATFORM" = linux ] && [ "$INIT_SYS" = systemd ]; then
        cat > "$RUN/syncvpn-ui.service.n" <<EOF
[Unit]
Description=SyncVPN Router Web UI
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=$lt -D -f $CONF/lighttpd.conf
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
        put "$RUN/syncvpn-ui.service.n" /etc/systemd/system/syncvpn-ui.service
        systemctl daemon-reload >/dev/null 2>&1 || :
        systemctl enable --now syncvpn-ui >/dev/null 2>&1 || warn "веб-панель не запустилась (systemd)"
        return 0
    fi

    if [ "$PLATFORM" = linux ] && [ "$INIT_SYS" = openrc ]; then
        cat > "$RUN/syncvpn-ui.n" <<EOF
#!/sbin/openrc-run
command="$lt"
command_args="-D -f $CONF/lighttpd.conf"
command_background=true
pidfile="/run/syncvpn-ui-openrc.pid"
depend() { need net; }
EOF
        chmod 755 "$RUN/syncvpn-ui.n" && put "$RUN/syncvpn-ui.n" "$ui_init" || return 1
        rc-update add syncvpn-ui default && rc-service syncvpn-ui restart || warn "проверьте веб-панель (OpenRC)"
        return 0
    fi
    if [ "$PLATFORM" = openwrt ]; then
        cat > "$RUN/syncvpn-ui.n" <<EOF
#!/bin/sh /etc/rc.common
START=99
STOP=10
USE_PROCD=1
start_service() {
    procd_open_instance ui
    procd_set_param command "$lt" -D -f "$CONF/lighttpd.conf"
    procd_set_param respawn
    procd_close_instance
}
EOF
        chmod 755 "$RUN/syncvpn-ui.n" && put "$RUN/syncvpn-ui.n" "$ui_init"
        "$ui_init" enable >/dev/null 2>&1
        "$ui_init" restart >/dev/null 2>&1 || warn "веб-панель не запустилась (lighttpd)"
        return 0
    fi

    cat > "$RUN/syncvpn-ui.n" <<EOF
#!/bin/sh
P="$pidf"
ui_running() {
    pid=\$(cat "\$P" 2>/dev/null) || return 1
    case "\$pid" in ''|*[!0-9]*) return 1 ;; esac
    tr '\000' '\n' < "/proc/\$pid/cmdline" 2>/dev/null | grep -Fxq "$CONF/lighttpd.conf"
}
case "\$1" in
    start) ui_running && exit 0
        i=0; ip=""
        while [ "\$i" -lt 10 ]; do
            ip=\$("$BIN" lan-ip 2>/dev/null)
            [ -n "\$ip" ] && break
            sleep 1; i=\$((i + 1))
        done
        [ -n "\$ip" ] || exit 1
        if [ -f "$CONF/lighttpd.conf" ]; then
            sed "s/^server\.bind = .*/server.bind = \"\$ip\"/" "$CONF/lighttpd.conf" > "$CONF/lighttpd.conf.tmp.\$\$" && mv -f "$CONF/lighttpd.conf.tmp.\$\$" "$CONF/lighttpd.conf"
        fi
        "$lt" -f "$CONF/lighttpd.conf" ;;
    stop) ui_running && kill "\$pid" 2>/dev/null; rm -f "\$P" ;;
    restart) "\$0" stop; sleep 1; "\$0" start ;;
    *) echo "\$0 start|stop|restart" ;;
esac
EOF
    chmod 755 "$RUN/syncvpn-ui.n" && put "$RUN/syncvpn-ui.n" "$ui_init"
    "$ui_init" restart >/dev/null 2>&1 || warn "веб-панель не запустилась (lighttpd)"
}

remove_ui() {
    local p
    if [ "$PLATFORM" = openwrt ] && [ -f /www/luci-static/resources/view/syncvpn.js ]; then
        for p in $LUCI_FILES; do rm -f "${p#*:}"; done
        rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null
        /etc/init.d/rpcd reload >/dev/null 2>&1
    fi
    if [ "$PLATFORM" = linux ] && [ "$INIT_SYS" = systemd ]; then
        systemctl disable --now syncvpn-ui >/dev/null 2>&1 || :
        rm -f /etc/systemd/system/syncvpn-ui.service
        systemctl daemon-reload >/dev/null 2>&1 || :
    fi
    if [ "$PLATFORM" = linux ] && [ "$INIT_SYS" = openrc ]; then
        rc-update del syncvpn-ui default >/dev/null 2>&1 || :
    fi
    for p in /opt/etc/init.d/S99syncvpn-ui /etc/init.d/syncvpn-ui; do
        [ -x "$p" ] && "$p" stop >/dev/null 2>&1
        [ "$PLATFORM" = openwrt ] && [ -x "$p" ] && "$p" disable >/dev/null 2>&1 || :
        rm -f "$p"
    done
    rm -rf "$UI_DIR" /opt/var/log/syncvpn-ui.log /opt/var/run/syncvpn-ui.pid /tmp/syncvpn-ui.log /var/run/syncvpn-ui.pid
}

probe() {
    local url code primary secondary=https://www.gstatic.com/generate_204
    primary=${3:-$(ping_url)}
    [ "$primary" != "$secondary" ] || secondary=$PING_URL_DEFAULT
    for url in "$primary" "$secondary"; do
        code=$(curl -s -o /dev/null -m "${2:-8}" -w '%{http_code}' --socks5-hostname "127.0.0.1:$1" "$url" 2>/dev/null) || continue
        case "$code" in 2??|3??) return 0 ;; esac
    done
    return 1
}

probe_direct() {
    local code
    code=$(curl -s -o /dev/null -m 8 -w '%{http_code}' "$PING_URL_DEFAULT" 2>/dev/null)
    case "$code" in 2??|3??) return 0 ;; esac
    code=$(curl -s -o /dev/null -m 8 -w '%{http_code}' https://ya.ru 2>/dev/null)
    case "$code" in 2??|3??) return 0 ;; esac
    return 1
}

trim_journal() {
    [ -f "$JOURNAL" ] || return 0
    [ -f "$CONF/journal" ] || { rm -f "$JOURNAL"; return 0; }
    [ "$(wc -c < "$JOURNAL" 2>/dev/null || echo 0)" -gt 1048576 ] || return 0
    tail -n 3000 "$JOURNAL" > "$JOURNAL.n" && cat "$JOURNAL.n" > "$JOURNAL"; rm -f "$JOURNAL.n"
}

self_update() {
    local want have
    [ "$1" = --no-self ] && return 0
    [ -f "$CONF/self_checked" ] && [ "$(age "$CONF/self_checked")" -lt 86400 ] && return 0
    fetch "$BASE_URL/SHA256SUMS" "$RUN/SHA256SUMS" 2>/dev/null || return 0
    touch "$CONF/self_checked"
    want=$(awk '$2=="syncvpn.sh" {print $1}' "$RUN/SHA256SUMS")
    have=$(sha256sum "$BIN" 2>/dev/null | awk '{print $1}')
    [ -n "$want" ] && [ "$want" != "$have" ] || return 0
    fetch "$BASE_URL/syncvpn.sh" "$RUN/syncvpn.sh.new" 2>/dev/null || return 0
    if [ "$(sha256sum "$RUN/syncvpn.sh.new" | awk '{print $1}')" != "$want" ] || ! sh -n "$RUN/syncvpn.sh.new"; then
        rm -f "$RUN/syncvpn.sh.new"; return 0
    fi
    cp "$RUN/syncvpn.sh.new" "$BIN.tmp.$$" && chmod 755 "$BIN.tmp.$$" && sh -n "$BIN.tmp.$$" \
        && mv -f "$BIN.tmp.$$" "$BIN" && rm -f "$RUN/syncvpn.sh.new" \
        || { rm -f "$BIN.tmp.$$" "$RUN/syncvpn.sh.new"; return 0; }
    say "модуль обновлён до $("$BIN" version)"
    ev "модуль обновился: $SV_VERSION → $("$BIN" version)"
    "$BIN" refresh-hooks >/dev/null 2>&1 || warn "проверьте автозапуск SyncVPN"
    "$BIN" ui-install >/dev/null 2>&1
    "$BIN" cron-install >/dev/null 2>&1
    unlock
    exec "$BIN" update --no-self
}

servers_diff() {
    [ -s "$1" ] && [ -s "$2" ] || return 0
    jq -r -n --slurpfile a "$1" --slurpfile b "$2" '
        ($a[0] | map(.name)) as $x | ($b[0] | map(.name)) as $y
        | ($y - $x) as $add | ($x - $y) as $del
        | if ($add | length) + ($del | length) == 0 then empty else
          "серверы: " + ([if ($add | length) > 0 then "новые — " + ($add | join(", ")) else empty end,
                          if ($del | length) > 0 then "убраны — " + ($del | join(", ")) else empty end] | join("; "))
          end' 2>/dev/null
}

lock_pick() {
    lock || return 1
    if [ "$1" != "$(conf_sig)" ] || [ "$2" != "$(pick_tag "$(servers_file)" raw)" ] || [ -f "$CONF/off" ]; then
        unlock; return 1
    fi
    return 0
}

pick_health() {
    local t name stamp pf
    stamp=$(conf_sig)
    t=$(pick_tag "$(servers_file)" raw) || return 1
    [ -n "$t" ] && [ ! -f "$CONF/no_fallback" ] || { rm -f "$CONF/pick_down" "$RUN/pick_fail"; return 0; }
    case "$t" in srv-[0-9]|srv-[0-9][0-9]) ;; *) return 0 ;; esac
    name=$(sed -n 1p "$CONF/pick")
    if probe $((SRV_PORT_BASE + ${t#srv-})); then
        rm -f "$RUN/pick_fail"
        if [ -f "$CONF/pick_down" ]; then
            lock_pick "$stamp" "$t" || return 1
            mv "$CONF/pick_down" "$RUN/pick_prev" || { unlock; return 1; }
            if cmd_rebuild >/dev/null 2>&1; then
                ev "«$name» снова отвечает — вернул его вместо «Автовыбора»"
                rm -f "$RUN/pick_prev"
            else
                mv "$RUN/pick_prev" "$CONF/pick_down"
                ev "не удалось вернуть сервер — повторю проверку"
            fi
            unlock
            return 1
        fi
        return 0
    fi
    [ -f "$CONF/pick_down" ] && return 0
    pf=$(($(read_int "$RUN/pick_fail") + 1))
    echo "$pf" > "$RUN/pick_fail"
    [ "$pf" -ge 2 ] || return 1
    probe_direct || return 1
    lock_pick "$stamp" "$t" || return 1
    date +%s > "$CONF/pick_down" || { unlock; return 1; }
    if cmd_rebuild >/dev/null 2>&1; then
        ev "«$name» не отвечает — временно «Автовыбор»"
    else
        rm -f "$CONF/pick_down"
        ev "не удалось включить «Автовыбор» — повторю проверку"
    fi
    unlock
    return 1
}

watch_lock() {
    lock || return 1
    if [ -f "$CONF/off" ] || [ -f "$CONF/pending" ] || [ "$1" != "$(conf_sig)" ]; then
        unlock
        return 1
    fi
}

vpn_health() {
    local t vf stamp
    stamp=$(conf_sig)
    if probe "$SOCKS_PORT" 10; then echo ok > "$RUN/vpn_health"; rm -f "$RUN/vpn_fail"; return 0; fi
    echo fail > "$RUN/vpn_health"
    probe_direct || { rm -f "$RUN/vpn_fail"; return 0; }
    vf=$(($(read_int "$RUN/vpn_fail") + 1))
    echo "$vf" > "$RUN/vpn_fail"
    [ "$vf" -ge 2 ] || return 0
    [ "$(mono_age "$RUN/vpn_restart")" -gt 1800 ] || return 0
    mark_mono "$RUN/vpn_restart"; rm -f "$RUN/vpn_fail"
    if [ "$(age "$(updated_file)")" -gt 1800 ] && [ "$(mono_age "$RUN/watch_update")" -gt 900 ]; then
        mark_mono "$RUN/watch_update"
        ev "через VPN 10 минут нет ответа — обновляю подписку"
        SV_POOL_NOW=1 "$BIN" update --no-self >/dev/null 2>&1
        wait_core 30; probe "$SOCKS_PORT" 10 && { ev "после обновления подписки VPN работает"; return 0; }
    elif [ -f "$CONF/pool_held" ]; then
        ev "через VPN 10 минут нет ответа — включаю отложенные ноды пула"
        t=$(SV_POOL_NOW=1 "$BIN" rebuild 2>&1)
        case "$t" in *перезапускаю*)
            wait_core 30; probe "$SOCKS_PORT" 10 && ev "с новыми нодами пула VPN работает"
            return 0 ;;
        esac
    fi
    watch_lock "$stamp" || return 0
    ev "через VPN нет ответа — перезапускаю ядро"
    restart_proxy || warn "перезапуск не удался"
    unlock
}

cmd_watchdog() (
    local n stamp
    lock_busy && return 0
    take_lock "$RUN/watch.lock" || return 0
    trap 'unlock; drop_lock "$RUN/watch.lock"' EXIT
    stamp=$(conf_sig)
    [ -f "$CONF/off" ] || [ -f "$CONF/pending" ] && return 0
    [ -s "$CONF/sub_url" ] || return 0
    trim_journal
    ensure_clock
    if ! is_xkeen_mode; then
        if [ "$PLATFORM" = openwrt ]; then
            /etc/init.d/syncvpn enabled 2>/dev/null || return 0
        fi
        if xray_up; then
            if proxy_listening; then
                if ! fw_ready && [ "$PLATFORM" != mikrotik ]; then
                    watch_lock "$stamp" || return 0
                    fw_ready || { fw_up && ev "восстановил перехват и маршрут"; }
                    unlock
                fi
            elif ! lock_busy && [ "$(mono_age "$RUN/port_fail")" -lt 600 ]; then
                rm -f "$RUN/port_fail"
                ev "Xray не слушает порты — перезапускаю"
                watch_lock "$stamp" || return 0
                proxy_listening || restart_proxy
                unlock
                return 0
            else
                mark_mono "$RUN/port_fail"
                return 0
            fi
            rm -f "$RUN/port_fail"
        else
            lock_busy && return 0
            watch_lock "$stamp" || return 0
            if ! xray_up; then
                fw_ready && { warn "Xray не запущен — снимаю перехват, интернет напрямую"; fw_down; }
                ev "ядро Xray не работало — запускаю"
                restart_proxy
            fi
            unlock
            return 0
        fi
    elif ! xray_up; then
        lock_busy && return 0
        [ "$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 999)" -lt 300 ] && return 0
        if [ "$(mono_age "$RUN/xkeen_run")" -lt 900 ]; then
            [ -f "$RUN/xkeen_wait" ] || { touch "$RUN/xkeen_wait"; ev "Xray ещё не поднялся после запуска XKeen — жду"; }
            return 0
        fi
        rm -f "$RUN/xkeen_wait"
        ev "ядро Xray не работало — запускаю XKeen"
        watch_lock "$stamp" || return 0
        xray_up || xkeen_run -start
        unlock
        return 0
    fi
    rm -f "$RUN/xkeen_wait"
    if pick_health; then vpn_health; fi
    if valid_sub_url "$(cat "$CONF/sub_url" 2>/dev/null)"; then
        n=$(jq -r '.hours // 1 | floor' "$(subinfo_file)" 2>/dev/null)
        case "$n" in ''|*[!0-9]*) n=1 ;; esac
        if [ "$(age "$(updated_file)")" -gt $((n * 3600 + 1200)) ] && [ "$(mono_age "$RUN/watch_update")" -gt 900 ]; then
            mark_mono "$RUN/watch_update"
            ev "подписка давно не обновлялась — обновляю"
            "$BIN" update >/dev/null 2>&1
            return 0
        fi
    fi
    return 0
)

doc_item() {
    local status=$1 name=$2 detail=$3 fix=$4
    if [ "$DOC_JSON" = 1 ]; then
        jq -n -c --arg s "$status" --arg n "$name" --arg d "$detail" --arg f "$fix" \
            '{status: $s, name: $n, detail: $d, fix: $f}' >> "$DOC_FILE"
    else
        printf '[%s] %s — %s\n' "$status" "$name" "$detail"
        [ -n "$fix" ] && printf '       → %s\n' "$fix"
    fi
    return 0
}

cmd_doctor() {
    local kb avail_mb flash_mb w fwm sk ip_out cron_ok=0 s
    DOC_JSON=0
    DOC_FILE="$RUN/doctor.$$.ndjson"
    [ "$1" = --json ] && DOC_JSON=1
    rm -f "$DOC_FILE"

    device_info
    kb=$(mem_kb)
    avail_mb=$(awk '/^MemAvailable:/ {printf "%d", $2/1024; f=1} END {if(!f) print 0}' /proc/meminfo 2>/dev/null)
    flash_mb=$(df -Pm "$CONF" 2>/dev/null | awk 'END {print $4}')
    doc_item OK "Платформа" "$PLATFORM${KEENETIC_MODE:+ ($KEENETIC_MODE)} · $DEV_MODEL · $(detect_arch 2>/dev/null || uname -m) · $FW_BACKEND/$(fw_mode)" ""

    if [ "${kb:-0}" -ge "$MIN_RAM_KB" ]; then
        doc_item OK "Память и место" "RAM $((kb / 1024)) МБ (свободно ~${avail_mb:-?} МБ), диск ${flash_mb:-?} МБ, режим $(edition)" ""
    else
        doc_item FAIL "Память" "всего $((kb / 1024)) МБ (минимум 128 МБ)" "используйте роутер от 128 МБ RAM"
    fi

    if clock_ok; then
        doc_item OK "Системное время" "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" ""
    else
        doc_item FAIL "Системное время" "часы сбиты ($(date 2>/dev/null)) — TLS/VPN не будут работать" "включите NTP-синхронизацию на роутере"
    fi

    if [ -x "$XBIN" ] && xray_up; then
        doc_item OK "Ядро Xray" "работает, v$(xray_version) ($(core_edition))" ""
    elif [ -f "$CONF/pending" ]; then
        doc_item WARN "Ядро Xray" "ожидает ключ подписки" "вставьте ключ в веб-панели или выполните: syncvpn key '<ссылка>'"
    elif [ -f "$CONF/off" ]; then
        doc_item WARN "Ядро Xray" "VPN выключен пользователем" "включить: syncvpn on"
    else
        doc_item FAIL "Ядро Xray" "не запущено ($XBIN)" "запустите: syncvpn restart"
    fi

    if ! is_xkeen_mode; then
        fwm=$(fw_mode)
        if [ -f "$CONF/pending" ] || [ -f "$CONF/off" ]; then
            doc_item WARN "Перехват трафика" "выключен ($FW_BACKEND/$fwm, LAN: $(lan_ifaces))" ""
        elif proxy_listening && fw_ready; then
            if [ "$fwm" = redirect ]; then
                doc_item WARN "Перехват трафика" "активен в режиме REDIRECT (TCP + DNS, без TPROXY UDP)" "для полного UDP нужен модуль TPROXY в ядре прошивки"
            else
                doc_item OK "Перехват трафика" "активен ($FW_BACKEND/$fwm, LAN: $(lan_ifaces))" ""
            fi
        else
            doc_item FAIL "Перехват трафика" "правила или порты не подняты ($FW_BACKEND/$fwm)" "выполните: syncvpn restart"
        fi
    fi

    w=$(hw_offload_warn)
    if [ -n "$w" ]; then
        doc_item WARN "Аппаратное ускорение" "$w" "выключите offload/ускорение, иначе часть трафика пойдёт мимо VPN"
    else
        doc_item OK "Аппаратное ускорение" "конфликтов не обнаружено" ""
    fi

    if [ "$PLATFORM" = merlin ]; then
        cru l 2>/dev/null | grep -q syncvpn_upd && cru l 2>/dev/null | grep -q syncvpn_wd && cron_ok=1
    else
        cron_running && grep -q 'syncvpn update' "$CRONTAB" 2>/dev/null &&
            grep -q 'syncvpn watchdog' "$CRONTAB" 2>/dev/null && cron_ok=1
    fi
    if [ "$cron_ok" = 1 ]; then
        doc_item OK "Автообновление и сторож" "активны по расписанию" ""
    else
        doc_item WARN "Автообновление и сторож" "cron не запущен или нет задания" "выполните: syncvpn cron-install"
    fi

    sk=$(source_kind)
    if [ "$sk" = pending ]; then
        doc_item WARN "Подписка" "ключ ещё не добавлен" "добавьте ключ в панели или через syncvpn key '<ссылка>'"
    else
        doc_item OK "Подписка" "тип: $sk, серверов: $(jq length "$(servers_file)" 2>/dev/null || echo 0)" ""
    fi

    if probe_direct; then
        doc_item OK "Интернет роутера" "прямой доступ есть" ""
    else
        doc_item FAIL "Интернет роутера" "нет прямого выхода в сеть" "проверьте WAN и DNS роутера"
    fi

    if via_vpn; then
        ip_out=$(curl -s -m 10 --socks5-hostname "127.0.0.1:$SOCKS_PORT" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p')
        if [ -n "$ip_out" ]; then
            doc_item OK "Выход через VPN" "работает ($ip_out)" ""
        else
            if probe "$SOCKS_PORT" 3; then
                doc_item WARN "Выход через VPN" "есть ответ, не удалось определить внешний IP" "повторите syncvpn check"
            else
                doc_item FAIL "Выход через VPN" "туннель не отвечает" "выполните: syncvpn update && syncvpn restart"
            fi
        fi
    fi

    if [ "$DOC_JSON" = 1 ]; then
        jq -s -c '.' "$DOC_FILE" 2>/dev/null || echo '[]'
        rm -f "$DOC_FILE"
    fi
}

sys_json() {
    local p rss=0 up=0 hz
    if is_xkeen_mode; then p=$(pidof xray 2>/dev/null | awk '{print $1}')
    else p=$(owned_xray_pids | head -n1); fi
    if [ -n "$p" ]; then
        rss=$(awk '/^VmRSS:/ {r = $2} /^RssFile:/ {f = $2; h = 1} END {print (h ? r - f : r)}' "/proc/$p/status" 2>/dev/null)
        hz=$(awk '{print $22}' "/proc/$p/stat" 2>/dev/null)
        [ -n "$hz" ] && up=$(awk -v s="$hz" '{ printf "%d", $1 - s / 100 }' /proc/uptime 2>/dev/null)
    fi
    awk -v rss="${rss:-0}" -v up="${up:-0}" -v model="$(cat "$CONF/model" 2>/dev/null)" '
        /^MemTotal:/ { t = $2 }
        /^MemAvailable:/ { a = $2; has_a = 1 }
        /^MemFree:/ { mf = $2 }
        /^Buffers:/ { bf = $2 }
        /^Cached:/ { ca = $2 }
        END {
            if (!has_a) a = mf + bf + ca
            gsub(/["\\]/, "", model)
            getline l < "/proc/loadavg"; split(l, x, " ")
            printf "{\"mem_total\":%d,\"mem_avail\":%d,\"xray_rss\":%d,\"xray_up\":%d,\"load\":\"%s\",\"model\":\"%s\"}", t, a, rss, up, x[1], model
        }' /proc/meminfo 2>/dev/null
}

ui_job_busy() {
    local p
    [ -f "$RUN/ui-job.pid" ] && read -r p < "$RUN/ui-job.pid"
    [ -n "$p" ] && [ ! -f "$RUN/ui-job.rc" ] && kill -0 "$p" 2>/dev/null
}

conf_sig() {
    local x
    {
        for x in $SETTINGS; do
            printf '==%s==\n' "$x"
            [ -f "$CONF/$x" ] && { echo "+"; cat "$CONF/$x" 2>/dev/null; }
            echo ""
        done
    } | md5sum
}

cmd_ui_state() {
    local running=false intercept=null off=false jr=false fo=false can_dev=false clk=false f n vars_file=/dev/null sf blk_cnt=0 cur_mode an= uf suf owarn sk
    if xray_up && port_open "$SOCKS_PORT"; then
        running=true
        if curl -s -m 2 -o "$RUN/vars.$$" "http://127.0.0.1:$METRICS_PORT/debug/vars" 2>/dev/null && [ -s "$RUN/vars.$$" ]; then
            vars_file="$RUN/vars.$$"
        else
            rm -f "$RUN/vars.$$"
        fi
    fi
    [ -f "$CONF/off" ] && off=true
    if ! is_xkeen_mode; then
        intercept=false
        [ "$running" = true ] && proxy_listening && fw_ready && intercept=true
    fi
    can_manage_devices && can_dev=true
    owarn=$(hw_offload_warn)
    [ -n "$owarn" ] && fo=true
    clock_ok && clk=true
    ui_job_busy && jr=true
    sf=$(servers_file)
    uf=$(updated_file)
    suf=$(subinfo_file)
    sk=$(source_kind)
    cur_mode=$(cat "$CONF/mode" 2>/dev/null || echo all)
    [ "$cur_mode" = list ] && [ -s "$CONF/blocked.lst" ] && blk_cnt=$(wc -l < "$CONF/blocked.lst" 2>/dev/null || echo 0)
    if [ ! -s "$CONF/pick" ] || [ -s "$CONF/pick_missing" ] || [ -s "$CONF/pick_down" ]; then
        an=$(auto_now "$vars_file")
    fi
    set --
    for n in servers:$sf obmap:$CONF/live.obmap ping:$RUN/ping.json sub:$suf vars:$vars_file \
        updated:$uf update_error:$CONF/update_error notice:$CONF/notice pool:$CONF/pool \
        mode:$CONF/mode devmode:$CONF/devmode direct:$CONF/direct.list proxy:$CONF/proxy.list \
        via:$CONF/via.list block:$CONF/block.list skip:$CONF/skip.list only:$CONF/only.list \
        check:$RUN/check health:$RUN/vpn_health pick:$CONF/pick pick_missing:$CONF/pick_missing pick_down:$CONF/pick_down \
        suburl:$CONF/sub_url job:$RUN/ui-job.cmd job_id:$RUN/ui-job.id job_rc:$RUN/ui-job.rc job_log:$RUN/ui-job.log; do
        f=${n#*:}; [ -r "$f" ] || f=/dev/null
        set -- "$@" --rawfile "${n%%:*}" "$f"
    done
    local rc=0
    jq -n -c "$@" \
        --arg version "$SV_VERSION" --arg platform "$PLATFORM" --arg keenetic_mode "$KEENETIC_MODE" \
        --arg fw_backend "$FW_BACKEND" --arg fw_mode "$(fw_mode)" --arg lan_if "$(lan_ifaces)" \
        --arg source_kind "$sk" --arg trial_url "$(trial_url)" --arg ref "$(cat "$CONF/ref" 2>/dev/null | tr -d '\r\n')" \
        --arg xray "$(xray_version)" --arg core_ed "$(core_edition)" \
        --arg edition "$(edition)" --arg edition_set "$(edition_set)" --argjson lite_kb "$LITE_RAM_KB" \
        --argjson running "$running" --argjson intercept "$intercept" --argjson off "$off" --argjson job_running "$jr" \
        --argjson flow_offloading "$fo" --arg offload_warn "$owarn" --argjson can_devices "$can_dev" --argjson clock_ok "$clk" \
        --arg now "$(date +%s)" --arg hosts "$(hosts_tsv)" --arg sys "$(sys_json 2>/dev/null)" \
        --arg blocked "$blk_cnt" \
        --argjson fallback "$( [ -f "$CONF/no_fallback" ] && echo false || echo true)" \
        --argjson journal "$( [ -f "$CONF/journal" ] && echo true || echo false)" \
        --argjson compat "$( [ -f "$CONF/hy2_compat" ] && echo true || echo false)" \
        --arg auto_now "$an" \
        'def chomp: if endswith("\n") or endswith("\r") then .[:-1] | chomp else . end;
         def json($d): if . == "" then $d else (fromjson? // $d) end;
         def num: chomp | tonumber? // null;
         ($suburl | chomp) as $u
         | {version: $version, platform: $platform, keenetic_mode: $keenetic_mode,
          fw_backend: $fw_backend, fw_mode: $fw_mode, lan_if: $lan_if,
          source_kind: $source_kind, trial_url: $trial_url, ref: $ref,
          xray: $xray, core_edition: $core_ed, edition: $edition, edition_set: $edition_set, lite_kb: $lite_kb,
          running: $running, intercept: $intercept, off: $off, can_devices: $can_devices, clock_ok: $clock_ok,
          flow_offloading: $flow_offloading, offload_warn: $offload_warn,
          updated: ($updated | num), now: ($now | tonumber), update_error: ($update_error | chomp), notice: ($notice | chomp),
          pool: ($pool | chomp | split(" ") | map(select(length > 0))),
          mode: ($mode | chomp | if . == "" then "all" else . end),
          direct: ($direct | chomp), proxy: ($proxy | chomp), via: ($via | chomp), block: ($block | chomp),
          skip: ($skip | chomp), only: ($only | chomp), devmode: ($devmode | chomp | if . == "" then "all" else . end),
          blocked: ($blocked | tonumber? // 0),
          check: ($check | chomp | split(" ") | if length >= 3 then {ok: (.[0] == "ok"), at: (.[1] | tonumber? // 0), value: .[2],
                  loc: (.[3] // "" | if . == "-" then "" else . end), ms: (.[4] // "" | tonumber? // null)} else null end),
          devices: ($hosts | split("\n") | map(select(length > 0) | split("\t") | {ip: .[0], name: (.[1] // ""), mac: (.[2] // "")})),
          servers: ($servers | json([])), obmap: ($obmap | json({})), ping: ($ping | json(null)), sub: ($sub | json(null)),
          metrics: ($vars | json(null) | if . == null then null
                    else {out: (.stats.outbound // {}), obs: ((.observatory // {}) | map_values({alive, delay}))} end),
          sys: ($sys | json(null)),
          pick: ($pick | split("\n") | .[0] // "" | chomp), pick_missing: ($pick_missing | chomp), pick_down: ($pick_down | num),
          fallback: $fallback, journal: $journal, hy2_compat: $compat, health: ($health | chomp),
          key: (if $u == "" then "" elif ($u | contains("://")) then ($u | split("://")[0]) + "://…" else "…" end),
          auto_now: $auto_now,
          job: {id: ($job_id | num), cmd: ($job | chomp), running: $job_running, rc: ($job_rc | num),
                log: ($job_log | chomp | split("\n") | .[-25:] | map(ltrimstr("SyncVPN: ")) | join("\n"))}}' || rc=$?
    rm -f "$RUN/vars.$$"
    return $rc
}

cmd_ui_log() {
    local n=${1:-300} cf="$RUN/ui-log.conn.$$" ef="$RUN/ui-log.ev.$$"
    {
        if [ -f "$CONF/journal" ] && [ -s "$JOURNAL" ]; then
            tail -n 1500 "$JOURNAL" | awk -v want="$n" '
                {
                    t = substr($2, 1, 8); src = ""; dst = ""; ib = ""; ob = ""; acc = ""
                    for (i = 3; i <= NF; i++) {
                        if ($i == "from" && src == "") { src = $(i + 1); i++ }
                        else if (($i == "accepted" || $i == "rejected") && acc == "") {
                            acc = $i
                            if ($(i + 1) ~ /^(tcp|udp):/) { dst = $(i + 1); i++ }
                            else if ($i == "rejected" && $(i + 1) != "") { dst = $(i + 1) }
                        }
                        else if (substr($i, 1, 1) == "[" && ($(i + 1) == "->" || $(i + 1) == ">>")) {
                            ib = substr($i, 2); ob = $(i + 2); sub(/\]$/, "", ob); i += 2
                        }
                    }
                    if (dst == "") next
                    if (ib == "" && acc != "rejected") next
                    sub(/^(tcp|udp):/, "", src)
                    if (src ~ /^\[.*\]:[0-9]+$/) { sub(/:[0-9]+$/, "", src); sub(/^\[/, "", src); sub(/\]$/, "", src) }
                    else if (src ~ /^\[.*\]$/) { sub(/^\[/, "", src); sub(/\]$/, "", src) }
                    else if (src ~ /^[^:]+:[0-9]+$/) { sub(/:[0-9]+$/, "", src) }
                    if (ib == "api" || ib == "socks-in" || ib == "dns-in" || ib ~ /^test-/) next
                    if (ib ~ /-in$/ && ib ~ /^auto-/) {
                        if (dst in pend) { k = pend[dst]; ex[k] = ob; if (ob !~ /^auto-/) delete pend[dst] }
                        next
                    }
                    c++; T[c] = t; S[c] = src; D[c] = dst; O[c] = ob; ex[c] = ob; R[c] = (acc == "rejected")
                    if (ob ~ /^auto-/) pend[dst] = c
                }
                END {
                    for (k = c; k >= 1 && k > c - want; k--)
                        printf "%s\t%s\t%s\t%s\t%s\t%d\n", T[k], S[k], D[k], O[k], ex[k], R[k]
                }'
        fi
    } | jq -R -s -c '
        split("\n") | map(select(length > 0) | split("\t")
            | {t: .[0], src: .[1], dst: .[2], via: .[3], out: .[4], rej: (.[5] == "1")})' > "$cf" 2>/dev/null \
        || echo '[]' > "$cf"
    tail -n 200 "$RUN/events.log" 2>/dev/null | jq -R -s -c '
        split("\n") | map(select(length > 0) | (index(" ")) as $i | {at: (.[:$i] | tonumber? // 0), text: .[$i + 1:]}) | reverse' \
        > "$ef" 2>/dev/null || echo '[]' > "$ef"
    jq -n -c --slurpfile c "$cf" --slurpfile e "$ef" \
        --argjson journal "$( [ -f "$CONF/journal" ] && echo true || echo false)" --arg now "$(date +%s)" \
        --argjson devices "$(hosts_tsv | jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t") | {key: .[0], value: (.[1] // "")}) | from_entries' 2>/dev/null || echo '{}')" \
        '{journal: $journal, now: ($now | tonumber), conns: ($c[0] // []), events: ($e[0] // []), names: $devices}'
    rm -f "$cf" "$ef"
}

copy_settings() {
    local k
    mkdir -p "$2" || return 1
    for k in $SETTINGS; do
        if [ -f "$1/$k" ]; then
            cmp -s "$1/$k" "$2/$k" && continue
            cp "$1/$k" "$2/$k.tmp" && mv -f "$2/$k.tmp" "$2/$k" || return 1
        else rm -f "$2/$k" || return 1; fi
    done
    return 0
}

cmd_ui_save() {
    local f=$1 rc
    case "$f" in
        *".."*) warn "bad path"; return 1 ;;
        "$RUN"/ui-save.*|"$RUN"/ui-save-*.txt)
            case "${f#"$RUN"/ui-save}" in *[!a-zA-Z0-9._-]*) warn "bad path"; return 1 ;; esac ;;
        *) warn "bad path"; return 1 ;;
    esac
    [ -f "$f" ] && [ ! -L "$f" ] || { warn "нет файла $f"; return 1; }
    if ui_job_busy || ! take_lock "$RUN/lock"; then
        rm -f "$f"; echo busy; return 0
    fi
    LOCKED=1; LOCK_OWNER=$$
    ui_prepare "$f"; rc=$?
    rm -f "$RUN/ui-save.n" "$RUN/ui-save.h" "$f"
    unlock
    return $rc
}

ui_prepare() {
    local f=$1 k v before after sf CONF="$CONF"
    tr -d '\r' < "$f" > "$RUN/ui-save.n" &&
        awk '/^\[/ {exit} {print}' "$RUN/ui-save.n" > "$RUN/ui-save.h" || return 1
    if grep -q '^key=' "$RUN/ui-save.h"; then
        sed -n 's/^key=//p' "$RUN/ui-save.h" | tail -n1 > "$RUN/ui-key" || return 1
        cmd_ui_job ui-key; return
    fi
    v=$(grep -E '^edition=(auto|full|lite)$' "$RUN/ui-save.h" | tail -n1 | cut -d= -f2)
    if [ -n "$v" ] && [ "$v" != "$(edition_set)" ]; then
        cmd_ui_job edition "$v"; return
    fi
    before=$(conf_sig)
    sf=$(servers_file)
    copy_settings "$CONF" "$RUN/ui-stage" || return 1
    CONF="$RUN/ui-stage"
    v=$(grep -E '^mode=(all|full|list)$' "$RUN/ui-save.h" | tail -n1 | cut -d= -f2)
    [ -n "$v" ] && echo "$v" > "$CONF/mode"
    v=$(grep -E '^devmode=(all|only)$' "$RUN/ui-save.h" | tail -n1 | cut -d= -f2)
    [ -n "$v" ] && can_manage_devices && echo "$v" > "$CONF/devmode"
    v=$(grep -E '^fallback=(on|off)$' "$RUN/ui-save.h" | tail -n1 | cut -d= -f2)
    case "$v" in on) rm -f "$CONF/no_fallback" ;; off) touch "$CONF/no_fallback"; rm -f "$CONF/pick_down" ;; esac
    v=$(grep -E '^journal=(on|off)$' "$RUN/ui-save.h" | tail -n1 | cut -d= -f2)
    case "$v" in on) touch "$CONF/journal" ;; off) rm -f "$CONF/journal" ;; esac
    v=$(grep -E '^hy2_compat=(on|off)$' "$RUN/ui-save.h" | tail -n1 | cut -d= -f2)
    case "$v" in on) touch "$CONF/hy2_compat" ;; off) rm -f "$CONF/hy2_compat" ;; esac
    if grep -q '^server=' "$RUN/ui-save.h"; then
        v=$(sed -n 's/^server=//p' "$RUN/ui-save.h" | tail -n1)
        set_pick "$v" "$sf" || return 1
    fi
    for k in direct proxy via block skip only; do
        grep -qx "\[$k\]" "$RUN/ui-save.n" || continue
        case "$k" in skip|only) can_manage_devices || continue ;; esac
        if [ "$k" = via ]; then pat='^(#.*|[[:graph:]]+[[:space:]]+[[:graph:]]+)$'; else pat='^(#.*|[[:graph:]]+)$'; fi
        awk -v k="[$k]" '/^\[(direct|proxy|via|block|skip|only)\]$/ {on = ($0 == k); next} on' "$RUN/ui-save.n" \
            | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -E "$pat" | awk '!s[$0]++' \
            | head -n 5000 > "$CONF/$k.list.n"
        mv -f "$CONF/$k.list.n" "$CONF/$k.list" || return 1
    done
    valid_devices "$CONF/skip.list" && valid_devices "$CONF/only.list" ||
        { echo "неверный IP, подсеть или MAC"; return 1; }
    after=$(conf_sig)
    if [ "$before" = "$after" ]; then echo unchanged; return 0; fi
    echo "$before" > "$RUN/ui-stage/base" || return 1
    cmd_ui_job ui-apply
}

cmd_ui_apply() {
    lock || return 1
    [ -s "$RUN/ui-stage/base" ] || { warn "нет новых настроек"; return 1; }
    [ "$(cat "$RUN/ui-stage/base")" = "$(conf_sig)" ] || { warn "настройки изменились, сохраните ещё раз"; return 1; }
    rm -f "$RUN/ui-stage/base"
    copy_settings "$CONF" "$RUN/ui-prev" || return 1
    if copy_settings "$RUN/ui-stage" "$CONF" && cmd_rebuild fw; then
        [ -f "$CONF/journal" ] || rm -f "$JOURNAL"
        ev "настройки изменены в веб-панели"
    else
        copy_settings "$RUN/ui-prev" "$CONF" || warn "не удалось вернуть настройки"
        if can_manage_devices && [ ! -f "$CONF/off" ] && [ ! -f "$CONF/pending" ] && proxy_listening; then
            fw_up || warn "проверьте перехват после отката"
        fi
        warn "настройки не применены, проверьте журнал"
        return 1
    fi
}

cmd_ui_job() {
    local id
    case "$1" in update|restart|check|doctor|ui-apply|ui-key|ping|on|off|edition) ;; *) die "ui-job invalid" ;; esac
    case "$1 $2" in *' '|*' auto'|*' srv-'[0-9]|*' srv-'[0-9][0-9]|'edition full'|'edition lite') ;; *) die "ui-job invalid arg" ;; esac
    if ui_job_busy; then echo busy; return 0; fi
    take_lock "$RUN/job.lock" || { echo busy; return 0; }
    if ui_job_busy; then drop_lock "$RUN/job.lock"; echo busy; return 0; fi
    id=$(($(read_int "$RUN/ui-job.id") + 1))
    rm -f "$RUN/ui-job.rc"
    echo "$1${2:+ $2}" > "$RUN/ui-job.cmd"; : > "$RUN/ui-job.log"
    echo "$id" > "$RUN/ui-job.id"
    ( "$BIN" "$1" $2 > "$RUN/ui-job.log" 2>&1; echo $? > "$RUN/ui-job.rc" ) </dev/null >/dev/null 2>&1 &
    echo $! > "$RUN/ui-job.pid"
    drop_lock "$RUN/job.lock"
    echo "started $id"
}

cmd_cgi() {
    local o r j a
    hdr() { printf 'Status: %s\r\nContent-Type: %s\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\n\r\n' "$1" "$2"; }
    case "$REMOTE_ADDR" in
        127.*|10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*|::1|::ffff:127.*|::ffff:10.*|::ffff:192.168.*|::ffff:172.1[6-9].*|::ffff:172.2[0-9].*|::ffff:172.3[01].*|fc*|fd*|fe80:*) ;;
        *) hdr '403 Forbidden' text/plain; echo "только из домашней сети"; return ;;
    esac
    valid_cgi_host "$HTTP_HOST" || { hdr '403 Forbidden' text/plain; echo "откройте по IP роутера"; return; }
    if [ "$REQUEST_METHOD" != GET ]; then
        case "$HTTP_SEC_FETCH_SITE" in
            cross-site) hdr '403 Forbidden' text/plain; echo "межсайтовый запрос запрещён"; return ;;
        esac
        if [ -n "$HTTP_ORIGIN" ]; then
            o=${HTTP_ORIGIN#http://}; [ "$o" = "$HTTP_ORIGIN" ] && o=${HTTP_ORIGIN#https://}
            if [ "$o" = "$HTTP_ORIGIN" ] || [ "$(printf '%s' "$o" | tr 'A-Z' 'a-z')" != "$(printf '%s' "$HTTP_HOST" | tr 'A-Z' 'a-z')" ]; then
                hdr '403 Forbidden' text/plain; echo "неверный источник запроса"; return
            fi
        fi
    fi
    [ "$REQUEST_METHOD" = GET ] && [ -z "$QUERY_STRING" ] && { hdr '200 OK' text/plain; echo ok; return; }
    [ "$HTTP_X_SYNCVPN" = 1 ] || { hdr '403 Forbidden' text/plain; echo "нужен заголовок X-SyncVPN"; return; }
    case "$REQUEST_METHOD $QUERY_STRING" in
        "GET state") hdr '200 OK' application/json; cmd_ui_state ;;
        "GET log") hdr '200 OK' application/json; cmd_ui_log ;;
        "GET doctor") hdr '200 OK' application/json; cmd_doctor --json ;;
        "POST save")
            [ "${CONTENT_LENGTH:-0}" -le 300000 ] 2>/dev/null || { hdr '413 Payload Too Large' text/plain; return; }
            head -c "${CONTENT_LENGTH:-0}" > "$RUN/ui-save.$$"
            r=$(cmd_ui_save "$RUN/ui-save.$$" 2>&1)
            hdr '200 OK' application/json; jq -n -c --arg r "$r" '{result: $r}' ;;
        "POST job="*)
            j=${QUERY_STRING#job=}; a=""
            case "$j" in *"&arg="*) a=${j#*&arg=}; j=${j%%&arg=*} ;; esac
            case "$j" in update|restart|check|doctor|ping|on|off) ;; *) hdr '400 Bad Request' text/plain; return ;; esac
            case "$a" in ''|auto|srv-[0-9]|srv-[0-9][0-9]) ;; *) hdr '400 Bad Request' text/plain; return ;; esac
            r=$(cmd_ui_job "$j" "$a" 2>&1)
            hdr '200 OK' application/json; jq -n -c --arg r "$r" '{result: $r}' ;;
        *) hdr '404 Not Found' text/plain; echo "нет такого запроса" ;;
    esac
}

cmd_install() {
    local url="" no_key=0 ref="" force_kmode="" force_fwm="" kb h self u rc NEW_URL=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --no-key) no_key=1; shift ;;
            --ref) [ -n "$2" ] || die "укажите слаг после --ref"; ref=$2; shift 2 ;;
            --ref=*) ref=${1#--ref=}; shift ;;
            --standalone) force_kmode=standalone; shift ;;
            --xkeen) force_kmode=xkeen; shift ;;
            --mode) [ -n "$2" ] || die "укажите режим после --mode"; force_fwm=$2; shift 2 ;;
            --mode=*) force_fwm=${1#--mode=}; shift ;;
            --*) die "неизвестный параметр установки" ;;
            *) [ -z "$url" ] || die "ожидается один ключ"; url=$1; shift ;;
        esac
    done
    if [ -n "$ref" ]; then
        valid_ref "$ref" || die "неверный код партнёра (--ref)"
    fi
    if [ -z "$url" ]; then
        no_key=1
    else
        [ "$no_key" = 0 ] || die "ключ и --no-key несовместимы"
        valid_source "$url" || die "нужна ссылка подписки (https://…) или ключ (vless://, hy2://, trojan://, ss://, vmess://)"
    fi

    lock || exit 1
    if [ "$no_key" = 1 ] && [ -s "$CONF/sub_url" ]; then
        die "ключ уже настроен. Для замены используйте syncvpn key"
    fi
    case "$force_fwm" in ""|auto|tproxy|redirect) ;; *) die "режим должен быть auto, tproxy или redirect" ;; esac
    check_memory
    ensure_clock

    if [ "$PLATFORM" = keenetic ] && [ -n "$force_kmode" ]; then
        KEENETIC_MODE=$force_kmode
        echo "$KEENETIC_MODE" > "$CONF/keenetic_mode"
        if [ "$KEENETIC_MODE" = xkeen ]; then XCONF=/opt/etc/xray/configs; ASSET=/opt/etc/xray/dat
        else XCONF=$CONF/xray; ASSET=$CONF; fi
    elif [ "$PLATFORM" = keenetic ] && [ ! -f "$CONF/keenetic_mode" ]; then
        echo "$KEENETIC_MODE" > "$CONF/keenetic_mode"
    fi
    [ -n "$force_fwm" ] && case "$force_fwm" in tproxy|redirect|auto)
        if [ "$force_fwm" = auto ]; then rm -f "$CONF/fw_mode" "$RUN/fw_mode"; else echo "$force_fwm" > "$CONF/fw_mode"; rm -f "$RUN/fw_mode"; fi ;;
    esac
    [ -n "$ref" ] && printf '%s\n' "$ref" > "$CONF/ref"

    kb=$(mem_kb)
    case "$SYNCVPN_EDITION" in full|lite) echo "$SYNCVPN_EDITION" > "$CONF/edition" ;; auto) rm -f "$CONF/edition" ;; esac
    say "платформа: $PLATFORM${KEENETIC_MODE:+ ($KEENETIC_MODE)}, память $(( ${kb:-0} / 1024 )) МБ, режим $(edition)"
    [ -s "$CONF/hwid" ] || { h=$(hwid) && echo "$h" > "$CONF/hwid"; }
    ensure_packages
    install_xray || die "не удалось установить ядро Xray"
    if is_xkeen_mode && ! xkeen_installed; then
        if ! install_xkeen; then
            warn "XKeen не встал (возможно KeeneticOS 5.2+ без RCI-токена) — переключаюсь в автономный режим"
            KEENETIC_MODE=standalone
            echo standalone > "$CONF/keenetic_mode"
            XCONF=$CONF/xray; ASSET=$CONF
            ensure_packages
            install_xray || die "не удалось установить автономное ядро Xray"
        fi
    fi

    self=$(readlink -f "$0" 2>/dev/null || echo "$0")
    if [ "$self" != "$BIN" ]; then
        mkdir -p "$(dirname "$BIN")"
        cp "$0" "$BIN.tmp.$$" && chmod 755 "$BIN.tmp.$$" && sh -n "$BIN.tmp.$$" && mv -f "$BIN.tmp.$$" "$BIN" \
            || { rm -f "$BIN.tmp.$$"; die "не удалось установить $BIN"; }
    fi
    install_geo force || die "не удалось установить базу GeoIP"

    if [ "$no_key" = 1 ]; then
        touch "$CONF/pending"
        rm -f "$CONF/off"
        [ -s "$CONF/lan_if" ] || lan_ifaces > "$CONF/lan_if"
        install_ui
        service_install || die "не удалось установить службу VPN"
        cron_install || warn "проверьте расписание: syncvpn doctor"
        ev "модуль $SV_VERSION установлен (ожидает ключ)"
        say "установлено без ключа. Откройте веб-панель и добавьте ключ или подключите тест:"
        u=$(ui_url) && say "панель: $u"
        say "или командой: syncvpn key '<ссылка или ключ>'"
        return 0
    fi

    NEW_URL=$url
    rc=0; fetch_bundle || rc=$?
    [ $rc -eq 3 ] && die "подписка не активна — продлите её и запустите: syncvpn update"
    [ $rc -eq 0 ] || die "подписка не скачалась — проверьте ссылку и интернет"
    user_rules_into "$RUN/new" || die "ошибка сборки правил — конфиг не изменён"
    test_config "$RUN/new" || die "конфиг не прошёл проверку Xray"
    install_ui
    [ -s "$CONF/lan_if" ] || lan_ifaces > "$CONF/lan_if"
    service_install || die "не удалось установить службу VPN"
    save_source && apply_files all || die "не удалось записать настройки"
    [ -s "$CONF/sub_url" ] || touch "$CONF/pending"
    activate_candidate || die "не удалось запустить VPN, проверьте syncvpn doctor"
    cron_install || warn "проверьте расписание: syncvpn doctor"
    if is_xkeen_mode; then
        say "запускаю Xray через XKeen — это может занять пару минут"
    fi
    ev "модуль $SV_VERSION установлен ($PLATFORM, $(source_kind))"
    u=$(hw_offload_warn)
    [ -n "$u" ] && warn "внимание: $u"
    [ "$PLATFORM" != mikrotik ] && cmd_check && say "готово. Команды: syncvpn status | doctor | check | update | uninstall"
    ( "$BIN" ping </dev/null >/dev/null 2>&1 & )
    u=$(ui_url) && say "веб-панель: $u"
    return 0
}

restore_conflicts() {
    local s
    [ -f "$CONF/disabled_services" ] || return 0
    while IFS= read -r s; do
        [ -x "/etc/init.d/$s" ] || continue
        "/etc/init.d/$s" enable && "/etc/init.d/$s" start >/dev/null 2>&1 || warn "проверьте службу $s"
    done < "$CONF/disabled_services"
    rm -f "$CONF/disabled_services"
}

activate_candidate() {
    local first=0
    if [ -f "$CONF/pending" ]; then
        first=1
        rm -f "$CONF/pending" || return 1
        [ -s "$CONF/lan_if" ] || lan_ifaces > "$CONF/lan_if"
        disable_conflicts
    fi
    if ! restart_checked; then
        if [ "$first" = 1 ]; then
            touch "$CONF/pending"
            fw_down
            restore_conflicts
        fi
        return 1
    fi
    record_live && subscription_saved
}

cmd_update() {
    local core_was core_now d all rc
    lock || return 1
    self_update "$1"
    [ -f "$CONF/pending" ] && [ -z "$NEW_URL" ] && { say "ключ ещё не добавлен (syncvpn key '<ссылка>')"; return 0; }
    if [ "$DL" != "$RUN" ] && [ -e "$DL/bundle.txt" ]; then
        ( cd "$DL" && for f in * .[!.]*; do case "$f" in xray.gz|xray.new|xkeen|'*'|'.[!.]*') ;; *) rm -rf "./$f" ;; esac; done )
    fi
    ensure_clock
    core_was="$(xray_version) $(core_edition)"
    if [ "$PLATFORM" = openwrt ] && ! ip_ok && [ "$(age "$CONF/ipfull_tried")" -gt 86400 ]; then
        touch "$CONF/ipfull_tried"
        if pkg_add ip-full && ip_ok; then
            ev "поставлен ip-full"
            xray_up && proxy_listening && [ ! -f "$CONF/off" ] && fw_up
        fi
    fi
    [ "$(edition)" = lite ] && [ "$(core_edition)" != lite ] && lite_packages >/dev/null 2>&1
    pkg_cleanup
    install_xray >/dev/null || warn "ядро $XRAY_VERSION не встало — работает $core_was"
    XBIN=$(xray_path); core_now="$(xray_version) $(core_edition)"
    install_geo || return 1
    rc=0; fetch_bundle || rc=$?
    [ $rc -eq 3 ] && { warn "оставляю прежний конфиг"; return 3; }
    [ $rc -eq 0 ] || { warn "оставляю прежний конфиг"; return 1; }
    user_rules_into "$RUN/new" || { fail "ошибка сборки правил — оставляю прежний конфиг"; return 1; }
    test_config "$RUN/new" || { fail "Xray не принял новый конфиг — работает прежний"; return 1; }
    d=$(servers_diff "$CONF/live.servers" "$RUN/new/.servers")
    core_env
    if [ "$core_was" != "$core_now" ] || [ -n "$NEW_URL" ]; then all=all; else all=; fi
    save_source && apply_files "$all" || { fail "не удалось записать конфиг — проверьте место"; return 1; }
    if [ -n "$REPLACED" ] || [ -f "$CONF/pending" ] || [ "$core_was" != "$core_now" ]; then
        say "конфиг обновлён, перезапускаю"
        if [ "$applied" = pool ]; then ev "«Автовыбор»: включены новые ноды пула"
        else ev "подписка обновлена${d:+ ($d)} — перезапуск"; fi
        activate_candidate || { fail "новый конфиг не применён"; return 1; }
    else
        if [ "$applied" = held ]; then say "ноды пула отложены до ночи, перезапуск не нужен"
        else say "без изменений"; fi
        record_live && subscription_saved || { fail "не удалось сохранить обновление"; return 1; }
    fi
    cron_install quiet || warn "проверьте расписание: syncvpn doctor"
}

cmd_ensure_core() {
    local img i=0 rc
    [ -x "$XBIN" ] && return 0
    while ! take_lock "$RUN/core.lock"; do
        i=$((i + 1)); [ $i -gt 600 ] && return 1
        sleep 1
    done
    XBIN=$(xray_path)
    if [ -x "$XBIN" ]; then drop_lock "$RUN/core.lock"; return 0; fi
    img=$(cat "$CONF/xray_sqfs" 2>/dev/null || :)
    if [ -n "$img" ] && [ -f "$img" ] && [ "${XBIN##*/}" = xray ] && loop_ok && core_mount "$img" "${XBIN%/xray}" >/dev/null; then
        rm -f "$RUN/xray_ver"; drop_lock "$RUN/core.lock"; return 0
    fi
    rc=0; install_xray || rc=$?
    drop_lock "$RUN/core.lock"
    return $rc
}

cmd_rebuild() {
    lock || return 1
    if [ ! -d "$CONF/server" ] && [ -d "$CONF/server.old" ]; then mv "$CONF/server.old" "$CONF/server" || return 1; fi
    [ -d "$CONF/server" ] || { warn "сначала syncvpn update"; return 1; }
    rm -rf "$RUN/new" && mkdir -p "$RUN/new" \
        && cp "$CONF/server"/*.json "$CONF/server/.pool" "$CONF/server/.servers" "$RUN/new/" 2>/dev/null || return 1
    if [ -s "$CONF/server/.obmap" ]; then cp "$CONF/server/.obmap" "$RUN/new/"; else describe_outbounds "$RUN/new"; fi
    user_rules_into "$RUN/new" || { warn "не удалось собрать правила"; return 1; }
    test_config "$RUN/new" || { warn "оставляю прежний конфиг"; return 1; }
    apply_files || { warn "не удалось записать конфиг"; return 1; }
    if [ -n "$REPLACED" ]; then
        say "настройки применены, перезапускаю"; restart_checked || return 1
    else
        say "правила без изменений"
        if [ "$1" = fw ] && can_manage_devices && [ ! -f "$CONF/off" ] && [ ! -f "$CONF/pending" ]; then
            valid_devices "$CONF/skip.list" && valid_devices "$CONF/only.list" || { warn "неверный IP, подсеть или MAC"; return 1; }
            if proxy_listening; then
                fw_up || { warn "не удалось применить перехват трафика"; return 1; }
                say "устройства применены"
            else
                warn "Xray запускается — настройки устройств применятся после старта"
            fi
        fi
    fi
    record_live
}

cmd_list() {
    local kind=$1 f v
    shift
    f="$CONF/$kind.list"
    [ -z "$1" ] || lock || return 1
    case "$kind" in skip|only)
        can_manage_devices || [ -z "$1" ] || die "в режиме XKeen устройства выбирает политика XKeen в веб-интерфейсе Keenetic" ;;
    esac
    case "$1" in
        add) shift; [ $# -gt 0 ] || die "что добавить?"
             case "$kind" in skip|only)
                 printf '%s\n' "$@" > "$RUN/devices.new"
                 valid_devices "$RUN/devices.new" || die "неверный IP, подсеть или MAC" ;;
             esac
             for v in "$@"; do
                 case "$kind:$v" in skip:*:*|only:*:*) v=$(printf '%s' "$v" | tr 'A-F' 'a-f') ;; esac
                 grep -qxiF "$v" "$f" 2>/dev/null || echo "$v" >> "$f"
             done ;;
        del) shift; [ -f "$f" ] || exit 0
             for v in "$@"; do grep -vxiF "$v" "$f" > "$f.n"; mv -f "$f.n" "$f"; done ;;
        "") if [ -s "$f" ]; then cat "$f"; else echo "(пусто)"; fi; return 0 ;;
        *) die "syncvpn $kind add|del <…>" ;;
    esac
    case "$kind" in
        skip|only)
            valid_devices "$CONF/skip.list" && valid_devices "$CONF/only.list" || return 1
            if [ ! -f "$CONF/off" ] && [ ! -f "$CONF/pending" ]; then
                if proxy_listening; then fw_up || return 1
                else warn "Xray запускается — настройки устройств применятся после старта"; fi
            fi
            say "обновлено ($kind)" ;;
        *) cmd_rebuild ;;
    esac
}

cmd_devices() {
    can_manage_devices || die "в режиме XKeen устройства выбирает политика XKeen в веб-интерфейсе Keenetic"
    case "$1" in
        all) echo all > "$CONF/devmode"; say "через VPN — все устройства, кроме skip" ;;
        only) echo only > "$CONF/devmode"; say "через VPN — только устройства из only" ;;
        "") echo "устройства: $(cat "$CONF/devmode" 2>/dev/null || echo all)"; return 0 ;;
        *) die "syncvpn devices all|only" ;;
    esac
    valid_devices "$CONF/skip.list" && valid_devices "$CONF/only.list" || return 1
    if [ ! -f "$CONF/off" ] && [ ! -f "$CONF/pending" ]; then
        if proxy_listening; then fw_up || return 1; fi
    fi
}

cmd_lan() {
    can_manage_devices || die "доступно в OpenWrt, Merlin, Padavan, Linux и Keenetic standalone"
    if [ $# -eq 0 ]; then
        echo "LAN-интерфейсы: $(lan_ifaces)"
        return 0
    fi
    local i
    for i in "$@"; do
        case "$i" in ''|lo|[-.]*|*[!a-zA-Z0-9_.-]*) die "неверное имя LAN-интерфейса" ;; esac
        ip link show dev "$i" >/dev/null 2>&1 || die "интерфейс $i не найден"
    done
    printf '%s\n' "$*" > "$CONF/lan_if" || return 1
    say "LAN-интерфейсы: $(lan_ifaces)"
    if [ ! -f "$CONF/off" ] && [ ! -f "$CONF/pending" ] && proxy_listening; then fw_up; fi
}

cmd_journal() {
    case "$1" in
        on) touch "$CONF/journal"; ev "журнал соединений включён"; cmd_rebuild && say "журнал: $JOURNAL" ;;
        off) rm -f "$CONF/journal" "$JOURNAL" "$CONF/debug"; ev "журнал соединений выключен"; cmd_rebuild ;;
        show|"") [ -f "$CONF/journal" ] || { say "журнал выключен: syncvpn journal on"; return 0; }
              cmd_ui_log 60 | jq -r --slurpfile s "$(servers_file)" '
                  (($s[0] // []) | map({key: .tag, value: .name}) | from_entries) as $sn | .names as $n | .conns[]
                  | "\(.t)  \(($n[.src] // "") | if . == "" then "" else . + " " end)\(.src)  \(.dst | ltrimstr("tcp:") | ltrimstr("udp:") | rtrimstr(":443"))  → \(if .rej then "отклонено" elif .out == "direct" then "напрямую" elif .out == "block" then "блок" else ($sn[.out] // .out) end)"' ;;
        *) die "syncvpn journal on|off|show" ;;
    esac
}

cmd_fallback() {
    case "$1" in
        on) rm -f "$CONF/no_fallback"; say "автооткат на «Автовыбор» включён" ;;
        off) touch "$CONF/no_fallback"; [ -f "$CONF/pick_down" ] && { rm -f "$CONF/pick_down"; cmd_rebuild || return 1; }; say "автооткат выключен" ;;
        *) if [ -f "$CONF/no_fallback" ]; then echo "fallback: off"; else echo "fallback: on"; fi ;;
    esac
}

cmd_via() {
    local site host
    case "$1" in
        add) [ -n "$2" ] && [ -n "$3" ] || die "syncvpn via add <сайт> '<сервер>'"
             site=$2; shift 2
             host=$(jq -r --arg n "$*" '(map(select(.host == $n)) + map(select(.name == $n))
                 + map(select(.name | ascii_downcase | contains($n | ascii_downcase)))) | .[0].host // empty' "$(servers_file)" 2>/dev/null)
             [ -n "$host" ] || die "нет сервера «$*» — список: syncvpn servers"
             awk -v s="$site" '$1 != s' "$CONF/via.list" > "$CONF/via.list.n" 2>/dev/null; echo "$site $host" >> "$CONF/via.list.n"
             mv -f "$CONF/via.list.n" "$CONF/via.list"; cmd_rebuild ;;
        del) [ -n "$2" ] || die "syncvpn via del <сайт>"
             awk -v s="$2" '$1 != s' "$CONF/via.list" > "$CONF/via.list.n" 2>/dev/null; mv -f "$CONF/via.list.n" "$CONF/via.list"; cmd_rebuild ;;
        "") if [ -s "$CONF/via.list" ]; then cat "$CONF/via.list"; else echo "(пусто)"; fi ;;
        *) die "syncvpn via add|del <сайт> '<сервер>'" ;;
    esac
}

cmd_info() {
    local sf
    sf=$(subinfo_file)
    [ -s "$sf" ] || { say "сведений о подписке нет (тип: $(source_kind))"; return 0; }
    jq -r --arg now "$(date +%s)" '
        def gb: if . == null then "?" else ((. / 1073741824 * 10 | floor) / 10 | tostring) + " ГБ" end;
        "подписка: \(.title // "")",
        "трафик: \(((.upload // 0) + (.download // 0)) | gb) из \(if (.total // 0) > 0 then (.total | gb) else "∞" end)",
        "до: \(if (.expire // 0) > 0 then (.expire | strftime("%d.%m.%Y")) + " (осталось " + (((.expire - ($now | tonumber)) / 86400 | floor) | tostring) + " дн)" else "бессрочно" end)",
        "обновление: раз в \(.hours // 1) ч"' "$sf"
}

cmd_events() {
    tail -n "${1:-40}" "$RUN/events.log" 2>/dev/null | while read -r t m; do
        echo "$(date -d "@$t" '+%d.%m %H:%M' 2>/dev/null || echo "$t")  $m"
    done
}

cmd_mode() {
    case "$1" in
        all) echo all > "$CONF/mode"; say "режим: всё через VPN, кроме РФ" ;;
        full) echo full > "$CONF/mode"; say "режим: всё через VPN" ;;
        list) echo list > "$CONF/mode"; say "режим: только списки через VPN" ;;
        "") echo "режим: $(cat "$CONF/mode" 2>/dev/null || echo all)"; return 0 ;;
        *) die "syncvpn mode all|full|list" ;;
    esac
    cmd_rebuild
}

set_pick() {
    local host
    case "$1" in
        ""|auto) rm -f "$CONF/pick" "$CONF/pick_missing" "$CONF/pick_down" "$RUN/pick_fail"; return 0 ;;
    esac
    host=$(jq -r --arg n "$1" '.[] | select(.name == $n) | .host' "${2:-$(servers_file)}" 2>/dev/null | head -n1)
    [ -n "$host" ] || { warn "нет сервера «$1» — список: syncvpn servers"; return 1; }
    if [ "$(sed -n 1p "$CONF/pick" 2>/dev/null)" = "$1" ] && [ "$(sed -n 2p "$CONF/pick" 2>/dev/null)" = "$host" ] && [ ! -f "$CONF/pick_down" ]; then
        return 0
    fi
    printf '%s\n%s\n' "$1" "$host" > "$CONF/pick"
    rm -f "$CONF/pick_down" "$RUN/pick_fail"
}

cmd_server() {
    case "$1" in
        "") if [ -s "$CONF/pick" ]; then echo "сервер: $(sed -n 1p "$CONF/pick")"; else echo "сервер: Автовыбор"; fi; return 0 ;;
    esac
    set_pick "$1" || exit 1
    cmd_rebuild
}

cmd_servers() {
    local sf
    sf=$(servers_file)
    [ -s "$sf" ] || die "список серверов пуст — выполните syncvpn update"
    jq -r --slurpfile p "$RUN/ping.json" '.[] | .name + (if .lte then "  (LTE)" else "" end)
        + (($p[0].servers[.name] // null) as $ms | if $ms then "  \($ms) мс" else "" end)' "$sf" 2>/dev/null \
        || jq -r '.[] | .name' "$sf"
}

auto_now() {
    local f now ts main sel sel2 nb name vfile=$1 tmp_v="" sf idx
    xray_up || return 0
    now=$(uptime_s)
    if [ -s "$RUN/auto_now" ]; then
        ts=$(read_int "$RUN/auto_now" "")
        if [ -n "$ts" ] && [ $((now - ts)) -ge 0 ] && [ $((now - ts)) -lt 60 ]; then
            sed -n 2p "$RUN/auto_now"; return 0
        fi
    fi
    if is_xkeen_mode; then f="$XCONF/04_outbounds.json $XCONF/05_routing.json"; else f="$XCONF/config.json"; fi
    sf=$(servers_file); [ -r "$sf" ] || sf=/dev/null
    if [ "$(core_edition)" = lite ]; then
        if [ -z "$vfile" ] || [ "$vfile" = /dev/null ] || [ ! -s "$vfile" ]; then
            tmp_v="$RUN/vars.auto.$$"
            curl -s -m 2 -o "$tmp_v" "http://127.0.0.1:$METRICS_PORT/debug/vars" 2>/dev/null
            vfile=$tmp_v
        fi
        [ -s "$vfile" ] && name=$(auto_pick_obs_name "$vfile" "$sf" $f)
        [ -n "$tmp_v" ] && rm -f "$tmp_v"
    else
        idx=$(cat $f 2>/dev/null | jq -s -c --rawfile sraw "$sf" '
            (if $sraw == "" then [] else ($sraw | fromjson? // []) end) as $srv
            | ([.[] | .routing.rules[]?]) as $rules
            | ([.[] | .outbounds[]?]) as $obs
            | ($obs | map({key: (.tag // ""), value: .}) | from_entries) as $ob
            | ($rules | map(select(.balancerTag and (.inboundTag | not))) | last | .balancerTag // "") as $main
            | ($obs | map(select(.protocol == "loopback" and .tag) | . as $l | ($l.settings.inboundTag // "") as $in
                | ([$rules[] | select(.inboundTag == [$in] and .balancerTag) | .balancerTag] | .[0] // "") as $nb
                | ([$rules[] | select(.inboundTag == [$in] and .network == "tcp,udp" and .outboundTag) | .outboundTag] | .[0] // "") as $out
                | (($ob[$out].settings // {}) | (.address // .server // .vnext[0].address // .servers[0].address // "")) as $host
                | {key: $l.tag, value: {nb: $nb, name: (($srv | map(select(.host == $host and (.lte | not))) | .[0].name) // "резерв")}})
               | from_entries) as $loops
            | ($srv | map({key: .tag, value: .name}) | from_entries) as $snames
            | {main: $main, loops: $loops, snames: $snames}' 2>/dev/null)
        main=$(printf '%s' "$idx" | jq -r '.main // empty' 2>/dev/null)
        if [ -n "$main" ]; then
            sel=$("$XBIN" api bi -s "127.0.0.1:$API_PORT" -t 2 -json "$main" 2>/dev/null \
                | jq -r '.balancer.principleTarget.tag[0] // empty' 2>/dev/null)
            if [ -n "$sel" ]; then
                nb=$(printf '%s' "$idx" | jq -r --arg sel "$sel" '.loops[$sel].nb // empty' 2>/dev/null)
                if [ -n "$nb" ]; then
                    sel2=$("$XBIN" api bi -s "127.0.0.1:$API_PORT" -t 2 -json "$nb" 2>/dev/null \
                        | jq -r '.balancer.principleTarget.tag[0] // empty' 2>/dev/null)
                    [ -n "$sel2" ] && sel=$sel2
                fi
                name=$(printf '%s' "$idx" | jq -r --arg sel "$sel" '.loops[$sel].name // .snames[$sel] // empty' 2>/dev/null)
            fi
        fi
    fi
    if [ -n "$name" ]; then printf '%s\n%s\n' "$now" "$name" > "$RUN/auto_now"; else rm -f "$RUN/auto_now"; fi
    echo "$name"
}

auto_pick_obs_name() {
    local vfile=$1 sfile=$2
    shift 2
    [ -s "$vfile" ] || return 0
    cat "$@" 2>/dev/null | jq -s -r --rawfile vraw "$vfile" --rawfile sraw "$sfile" '
        def ms: if type == "number" then . elif type != "string" or . == "" then 0
            elif endswith("ms") then (.[:-2] | tonumber? // 0) elif endswith("s") then ((.[:-1] | tonumber? // 0) * 1000)
            else 0 end;
        (if $vraw == "" then {} else ($vraw | fromjson? // {}) end) as $v
        | (if $sraw == "" then [] else ($sraw | fromjson? // []) end) as $srv
        | ($v.observatory // {}) as $obs
        | ([.[] | .routing.balancers[]?]) as $bals
        | ([.[] | .routing.rules[]?]) as $rules
        | ([.[] | .outbounds[]?] | map({key: (.tag // ""), value: .}) | from_entries) as $ob
        | ($rules | map(select(.balancerTag and (.inboundTag | not))) | last | .balancerTag // "") as $main
        | def pick($bt; $n):
            ($bals | map(select(.tag == $bt)) | .[0]) as $b
            | if $b == null or $n > 3 then null else
                ($b.strategy.settings // {}) as $st | ($st.maxRTT | ms) as $max
                | ([($obs | to_entries[]) | select(.value.alive == true) | .key as $t
                    | select(any($b.selector[]?; . as $p | $t | startswith($p)))
                    | select($max == 0 or ((.value.delay // 1e9) <= $max))
                    | {t: $t, d: (.value.delay // 1e9),
                       c: ([($st.costs // [])[] | select((.match | ltrimstr("^") | rtrimstr("$")) == $t) | .value] | .[0] // 0)}]
                   | sort_by(.c, .d) | .[0].t) as $c
                | if $c != null then $c
                  elif $b.fallbackTag == null then null
                  else ($ob[$b.fallbackTag].settings.inboundTag // "") as $in
                    | ([$rules[] | select(.inboundTag == [$in] and .balancerTag) | .balancerTag] | .[0]) as $nb
                    | if $nb != null then (pick($nb; $n + 1) // $b.fallbackTag) else $b.fallbackTag end
                  end
              end;
        (if $main == "" then null else pick($main; 0) end) as $sel
        | if $sel == null then empty
          elif ($srv | map(select(.tag == $sel)) | .[0].name) != null then ($srv | map(select(.tag == $sel)) | .[0].name)
          else ($ob[$sel].settings.inboundTag // "") as $in
            | ([$rules[] | select(.inboundTag == [$in] and .network == "tcp,udp" and .outboundTag) | .outboundTag] | .[0] // "") as $out
            | (($ob[$out].settings // {}) | (.address // .server // .vnext[0].address // .servers[0].address // "")) as $host
            | (($srv | map(select(.host == $host and (.lte | not))) | .[0].name) // "резерв")
          end' 2>/dev/null
}

ping_one() {
    local tag=${TAG:-$1} port url k out c1 t1 c2 t2 warm="" cold="" dir="${2:-$RUN/ping.d.$$}"
    if [ "$1" = auto ]; then port=$SOCKS_PORT
    else
        case "$1" in srv-[0-9]|srv-[0-9][0-9]) port=$((SRV_PORT_BASE + ${1#srv-})) ;; *) return 1 ;; esac
    fi
    url=$(ping_url)
    for k in 1 2; do
        out=$(curl -s -o /dev/null -o /dev/null --connect-timeout 6 -m 10 -w '%{http_code} %{time_total}\n' \
            --socks5-hostname "127.0.0.1:$port" "$url" "$url" 2>/dev/null)
        set -- $out
        c1=$1; t1=$2; c2=$3; t2=$4
        case "$c1" in 2??|3??) cold=$(echo "$t1" | awk '{printf "%d", $1 * 1000}') ;; *) continue ;; esac
        case "$c2" in 2??|3??) warm=$(echo "$t2" | awk '{v = int($1 * 1000); printf "%d", v < 1 ? 1 : v}') ;; esac
        break
    done
    echo "$tag ${warm:-${cold:--}} ${cold:--}" > "$dir/$tag"
}

cmd_ping() {
    local s tag n=0 par cpus kb only=$1 lt pdir="$RUN/ping.d.$$"
    if [ -n "$only" ]; then
        case "$only" in auto|srv-[0-9]|srv-[0-9][0-9]) ;; *) die "syncvpn ping [auto|srv-N]" ;; esac
    fi
    s=$(servers_file)
    [ -s "$s" ] && [ "$(jq length "$s" 2>/dev/null || echo 0)" -gt 0 ] || die "список серверов пуст"
    xray_up || die "VPN выключен"
    rm -rf "$pdir"; mkdir -p "$pdir"
    [ -s "$RUN/ping.json" ] || echo '{}' > "$RUN/ping.json"
    kb=$(mem_kb)
    cpus=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null); case "$cpus" in ''|*[!0-9]*) cpus=1 ;; esac
    if [ "${kb:-0}" -lt 180000 ]; then par=2
    elif [ "${kb:-0}" -lt 360000 ]; then par=4
    else par=8; fi
    [ "$cpus" -le 1 ] && [ "$par" -gt 4 ] && par=4
    if [ "$(edition)" = lite ]; then
        lt=$(pick_tag "$s" raw)
        if [ -n "$only" ] && [ "$only" != auto ] && [ "$only" != "$lt" ]; then
            rm -rf "$pdir"; die "в лёгком режиме проверяется только выбранный сервер и «Автовыбор»"
        fi
        [ -n "$only" ] && set -- "$only" || set -- auto $lt
    elif [ -n "$only" ]; then
        set -- "$only"
    else
        say "проверяю $(jq length "$s") серверов…"
        set -- auto $(jq -r '.[].tag' "$s")
    fi
    for tag in "$@"; do
        TAG=$tag ping_one "$tag" "$pdir" &
        n=$((n + 1)); [ $((n % par)) -eq 0 ] && wait
    done
    wait
    cat "$pdir"/* > "$pdir.raw" 2>/dev/null || : > "$pdir.raw"
    jq -n -c --slurpfile s "$s" --slurpfile old "$RUN/ping.json" --arg at "$(date +%s)" --arg url "$(ping_url)" \
        --arg only "$only" --rawfile raw "$pdir.raw" '
        ($raw | split("\n") | map(select(length > 0) | split(" ")
            | {key: .[0], value: {w: (.[1] | tonumber? // null), c: (.[2] | tonumber? // null)}}) | from_entries) as $m
        | ($s[0] | map({key: .tag, value: .name}) | from_entries) as $name
        | (if $only != "" then ($old[0] // {}) else {} end) as $o
        | ($m | to_entries | map(select(.key != "auto" and $name[.key] != null) | {key: $name[.key], value: .value}) | from_entries) as $new
        | {at: ($at | tonumber), url: $url,
           auto: (if $m.auto then $m.auto.w else $o.auto end),
           auto_cold: (if $m.auto then $m.auto.c else $o.auto_cold end),
           servers: (($o.servers // {}) + ($new | map_values(.w))),
           cold: (($o.cold // {}) + ($new | map_values(.c)))}' > "$RUN/ping.json.n.$$" 2>/dev/null \
        && mv -f "$RUN/ping.json.n.$$" "$RUN/ping.json" || rm -f "$RUN/ping.json.n.$$"
    rm -rf "$pdir" "$pdir.raw"
    [ -n "$only" ] && return 0
    jq -r '([.servers | to_entries[] | select(.value != null)] | sort_by(.value)) as $ok
        | "отвечают \($ok | length) из \(.servers | length)"
          + (if ($ok | length) > 0 then "; быстрее всех: " + ($ok[:3] | map("\(.key) \(.value) мс") | join(", ")) else "" end)' \
        "$RUN/ping.json" | while read -r l; do say "$l"; done
}

cmd_off() {
    [ "$PLATFORM" != mikrotik ] || die "сначала отключите перенаправление клиентов в RouterOS"
    lock || return 1
    touch "$CONF/off"
    ev "VPN выключен"
    rm -f "$RUN/check" "$RUN/auto_now"
    case "$PLATFORM" in
        openwrt) /etc/init.d/syncvpn disable 2>/dev/null; /etc/init.d/syncvpn stop >/dev/null 2>&1; fw_down ;;
        keenetic)
            if is_xkeen_mode; then xkeen_autostart off; XKEEN_FOREGROUND=1 xkeen -stop >/dev/null 2>&1
            else /opt/etc/init.d/S95syncvpn stop >/dev/null 2>&1; fw_down; fi ;;
        merlin|padavan) /opt/etc/init.d/S95syncvpn stop >/dev/null 2>&1; fw_down ;;
        mikrotik) kill_xray ;;
        linux)
            [ "$INIT_SYS" = systemd ] && systemctl disable --now syncvpn >/dev/null 2>&1 || :
            [ "$INIT_SYS" = openrc ] && { rc-service syncvpn stop >/dev/null 2>&1; rc-update del syncvpn default >/dev/null 2>&1; } || :
            kill_xray; fw_down ;;
    esac
    say "VPN выключен"
}

cmd_on() {
    [ -f "$CONF/pending" ] && die "сначала добавьте ключ: syncvpn key '<ссылка или ключ>'"
    lock || return 1
    rm -f "$CONF/off"
    ev "VPN включён"
    [ "$PLATFORM" = openwrt ] && /etc/init.d/syncvpn enable >/dev/null 2>&1
    [ "$PLATFORM" = linux ] && [ "$INIT_SYS" = systemd ] && systemctl enable syncvpn >/dev/null 2>&1 || :
    [ "$PLATFORM" = linux ] && [ "$INIT_SYS" = openrc ] && rc-update add syncvpn default >/dev/null 2>&1 || :
    is_xkeen_mode && xkeen_autostart on
    if ! restart_checked; then
        touch "$CONF/off"
        fw_down
        warn "не удалось включить VPN"
        return 1
    fi
    say "VPN включён"
    unlock
    cmd_check
}

cmd_restart() {
    [ -f "$CONF/off" ] && die "VPN выключен — включите: syncvpn on"
    [ -f "$CONF/pending" ] && die "ключ ещё не добавлен"
    lock || return 1
    restart_proxy || { unlock; return 1; }
    unlock
    wait_core
    cmd_check
}

cmd_edition() {
    local prev was now kb core_was
    kb=$(mem_kb)
    case "$1" in
        '') echo "режим: $(edition) (выбор: $(edition_set), ядро: $(core_edition || echo нет); RAM $(( ${kb:-0} / 1024 )) МБ)"; return 0 ;;
        auto|full|lite) ;;
        *) die "syncvpn edition auto|full|lite" ;;
    esac
    [ -s "$CONF/sub_url" ] || die "сначала добавьте ключ"
    prev=$(cat "$CONF/edition" 2>/dev/null || :); was=$(edition)
    core_was="$(xray_version) $(core_edition)"
    lock || exit 1
    if [ "$1" = auto ]; then rm -f "$CONF/edition"; else echo "$1" > "$CONF/edition"; fi
    now=$(edition)
    [ "$now" = lite ] && { lite_packages; pkg_cleanup; }
    if ! install_xray; then
        if [ -n "$prev" ]; then echo "$prev" > "$CONF/edition"; else rm -f "$CONF/edition"; fi
        unlock; die "ядро для режима $now не встало — остаётся $was"
    fi
    XBIN=$(xray_path)
    core_env
    ev "режим модуля: $was → $now"
    if ! SV_POOL_NOW=1 cmd_rebuild; then
        if [ -n "$prev" ]; then echo "$prev" > "$CONF/edition"; else rm -f "$CONF/edition"; fi
        install_xray >/dev/null 2>&1 || :
        XBIN=$(xray_path); core_env
        warn "не удалось собрать конфиг для режима $now — возвращён $was"
        return 1
    fi
    if [ "$core_was" != "$(xray_version) $(core_edition)" ] && [ -z "$REPLACED" ]; then
        restart_checked || return 1
    fi
    unlock
    [ "$core_was" != "$(xray_version) $(core_edition)" ] && [ ! -f "$CONF/off" ] && { wait_core; cmd_check; }
    return 0
}

cmd_key() {
    local url=$1
    valid_source "$url" || die "нужна ссылка подписки (https://…) или ключ (vless://, hy2://, trojan://, ss://, vmess://)"
    if [ ! -f "$CONF/pending" ] && [ "$url" = "$(cat "$CONF/sub_url" 2>/dev/null)" ]; then
        say "этот ключ уже стоит"; cmd_update --no-self; return
    fi
    say "проверяю новый ключ…"
    NEW_URL=$url
    if cmd_update --no-self; then
        say "ключ применён"; ev "ключ подписки обновлён"
    else
        fail "по новому ключу конфигурация не загрузилась — оставлен прежний ключ"
        return 1
    fi
}

cmd_ui_key() {
    local url=$1
    valid_remote_source "$url" || { fail "нужна ссылка подписки (https://…) или ключ (vless://, hy2://, trojan://, ss://, vmess://)"; return 1; }
    cmd_key "$url"
}

cmd_status() {
    local kb uf u w
    kb=$(mem_kb); uf=$(updated_file)
    echo "SyncVPN $SV_VERSION, $PLATFORM${KEENETIC_MODE:+ ($KEENETIC_MODE)}, $FW_BACKEND/$(fw_mode), ядро $(xray_version || echo 'нет') $(core_edition) ($XBIN)"
    echo "источник: $(source_kind); режим модуля: $(edition) (RAM $(( ${kb:-0} / 1024 )) МБ)"
    [ -f "$CONF/pending" ] && echo "СТАТУС: ОЖИДАЕТ КЛЮЧ (syncvpn key '<ссылка>' или веб-панель)"
    [ -f "$CONF/off" ] && echo "VPN ВЫКЛЮЧЕН (syncvpn on)"
    if xray_up; then echo "Xray: работает"; else echo "Xray: не запущен"; fi
    ! is_xkeen_mode && { proxy_listening && fw_ready && echo "перехват трафика: включён ($FW_BACKEND/$(fw_mode), LAN: $(lan_ifaces))" || echo "перехват трафика: выключен"; }
    w=$(hw_offload_warn)
    [ -n "$w" ] && echo "ВНИМАНИЕ: $w"
    [ -f "$uf" ] && echo "обновлено: $(date -d "@$(cat "$uf")" 2>/dev/null || cat "$uf")"
    if [ -s "$CONF/pick" ]; then
        echo "сервер: $(sed -n 1p "$CONF/pick")"
    else
        a=$(auto_now); echo "сервер: Автовыбор${a:+, сейчас $a}"
    fi
    [ -s "$CONF/update_error" ] && echo "последняя ошибка: $(cat "$CONF/update_error")"
    u=$(ui_url) && echo "веб-панель: $u"
    echo "маршруты: $(cat "$CONF/mode" 2>/dev/null || echo all)"
}

cmd_check() {
    local tr ip loc code ms
    [ -f "$CONF/pending" ] && { warn "ключ не добавлен"; return 1; }
    [ ! -f "$CONF/off" ] || { warn "VPN выключен"; return 1; }
    if ! is_xkeen_mode && [ ! -f "$CONF/off" ] && ! (proxy_listening && fw_ready); then
        echo "fail $(date +%s) intercept" > "$RUN/check"
        warn "перехват трафика не работает — выполните syncvpn doctor"
        return 1
    fi
    [ "$PLATFORM" = keenetic ] && [ -s "$CONF/sub_url" ] && ! cron_running && cron_kick
    tr=$(curl -s -m 15 --socks5-hostname "127.0.0.1:$SOCKS_PORT" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null)
    ip=$(echo "$tr" | sed -n 's/^ip=//p'); loc=$(echo "$tr" | sed -n 's/^loc=//p')
    [ -n "$ip" ] || ip=$(curl -s -m 15 --socks5-hostname "127.0.0.1:$SOCKS_PORT" https://api.ipify.org 2>/dev/null)
    if ! probe "$SOCKS_PORT" 8; then ip=""; fi
    if [ -n "$ip" ] && echo "$ip" | grep -qE '^[0-9a-fA-F.:]+$'; then
        mkdir -p "$RUN/check.d.$$"; TAG=auto ping_one auto "$RUN/check.d.$$"
        ms=$(awk '{print $2}' "$RUN/check.d.$$/auto" 2>/dev/null); rm -rf "$RUN/check.d.$$"
        case "$ms" in ''|-) ms="" ;; esac
        echo ok > "$RUN/vpn_health"
        echo "ok $(date +%s) $ip ${loc:--} ${ms}" > "$RUN/check"
        say "VPN работает, выход $ip${loc:+ ($loc)}${ms:+, $ms мс}"
        return 0
    fi
    echo fail > "$RUN/vpn_health"
    echo "fail $(date +%s) ${code:-000}" > "$RUN/check"
    warn "проверка не прошла (ответ ${code:-нет}) — выполните syncvpn doctor"
    return 1
}

cmd_uninstall() {
    local xp mp s
    [ "$PLATFORM" != mikrotik ] || die "для удаления используйте uninstall-mikrotik.rsc в RouterOS"
    lock || return 1
    cron_remove
    remove_ui
    case "$PLATFORM" in
        openwrt)
            /etc/init.d/syncvpn stop 2>/dev/null; /etc/init.d/syncvpn disable 2>/dev/null
            fw_down; rm -f /etc/init.d/syncvpn "$HOTPLUG_IFACE" "$HOTPLUG_FW" "$JOURNAL"
            if command -v uci >/dev/null 2>&1; then
                uci -q delete firewall.syncvpn 2>/dev/null && uci -q commit firewall 2>/dev/null || :
            fi
            for mp in $(awk '$3 == "squashfs" {print $2}' /proc/mounts | grep "^$RUN/core-"); do umount -l "$mp" 2>/dev/null; done
            xp=$(xray_path)
            [ "$xp" = /usr/bin/xray ] && [ -f "$CONF/xray_ours" ] && rm -f /usr/bin/xray
            if grep -qxF zram-swap "$CONF/added_pkgs" 2>/dev/null && [ -x /etc/init.d/zram ]; then
                /etc/init.d/zram stop 2>/dev/null; /etc/init.d/zram disable 2>/dev/null
            fi
            for s in $(cat "$CONF/disabled_services" 2>/dev/null); do
                say "возвращаю $s"; "/etc/init.d/$s" enable; "/etc/init.d/$s" start >/dev/null 2>&1
            done
            rm -rf "$CONF" "$RUN" ;;
        keenetic)
            if is_xkeen_mode; then
                restore_keenetic || die "не удалось вернуть файлы XKeen"
                rm -f "$ASSET/$GEO_FILE" "$JOURNAL"
                if [ "$(core_edition)" = lite ]; then
                    echo full > "$CONF/edition"
                    install_xray >/dev/null 2>&1 || warn "осталось лёгкое ядро — поставьте полное: xkeen -ux"
                fi
                xkeen_autostart on
                core_env_remove
                rm -rf "$CONF" "$RUN" "$DL"
                XKEEN_FOREGROUND=1 xkeen -restart >/dev/null 2>&1
            else
                /opt/etc/init.d/S95syncvpn stop 2>/dev/null
                fw_down
                rm -f /opt/etc/init.d/S95syncvpn /opt/etc/ndm/netfilter.d/095-syncvpn.sh "$JOURNAL"
                rm -rf "$CONF" "$RUN" "$DL"
            fi ;;
        merlin)
            /opt/etc/init.d/S95syncvpn stop 2>/dev/null
            fw_down
            for s in /jffs/scripts/firewall-start /jffs/scripts/nat-start /jffs/scripts/services-start /jffs/scripts/post-mount; do hook_del "$s"; done
            rm -f /opt/etc/init.d/S95syncvpn "$JOURNAL"
            rm -rf "$CONF" "$RUN" "$DL" ;;
        padavan)
            /opt/etc/init.d/S95syncvpn stop 2>/dev/null
            fw_down
            hook_del /etc/storage/post_firewall.sh
            command -v mtd_storage.sh >/dev/null 2>&1 && mtd_storage.sh save >/dev/null 2>&1 || :
            rm -f /opt/etc/init.d/S95syncvpn "$JOURNAL"
            rm -rf "$CONF" "$RUN" "$DL" ;;
        linux)
            [ "$INIT_SYS" = systemd ] && { systemctl disable --now syncvpn >/dev/null 2>&1; rm -f /etc/systemd/system/syncvpn.service; systemctl daemon-reload >/dev/null 2>&1; }
            [ "$INIT_SYS" = openrc ] && { rc-service syncvpn stop >/dev/null 2>&1; rc-update del syncvpn default >/dev/null 2>&1; rm -f /etc/init.d/syncvpn; }
            fw_down
            kill_xray
            rm -f "$JOURNAL"
            rm -rf "$CONF" "$RUN" ;;
    esac
    rm -f "$BIN"
    say "удалено"
}

edit_settings() {
    local command=$1
    shift
    if [ -z "$1" ] || [ "$1" = show ]; then "$command" "$@"; return; fi
    lock && copy_settings "$CONF" "$RUN/cli-prev" || return 1
    if "$command" "$@"; then return 0; fi
    copy_settings "$RUN/cli-prev" "$CONF" || warn "не удалось вернуть настройки"
    if can_manage_devices && [ ! -f "$CONF/off" ] && proxy_listening; then fw_up || warn "проверьте перехват"; fi
    return 1
}

detect_platform
case "$1" in
    install)      shift; cmd_install "$@" ;;
    update)       cmd_update "$2" ;;
    doctor)       cmd_doctor "$2" ;;
    ui-state)     cmd_ui_state ;;
    ui-log)       cmd_ui_log ;;
    ui-save)      cmd_ui_save "$2" ;;
    ui-job)       cmd_ui_job "$2" "$3" ;;
    ui-apply)     cmd_ui_apply ;;
    ui-key)       key=$(cat "$RUN/ui-key" 2>/dev/null || :); rm -f "$RUN/ui-key"; cmd_ui_key "$key" ;;
    ui-install)   install_ui ;;
    refresh-hooks)
        case "$PLATFORM" in
            openwrt) core_env ;;
            linux) write_init_linux ;;
            keenetic|merlin|padavan) is_xkeen_mode || write_init_entware ;;
        esac ;;
    cron-install) cron_install ;;
    cgi)          cmd_cgi ;;
    status)       cmd_status ;;
    check)        cmd_check ;;
    on|start)     cmd_on ;;
    off|stop)     cmd_off ;;
    restart)      cmd_restart ;;
    server)       edit_settings cmd_server "$2" ;;
    servers)      cmd_servers ;;
    ping)         cmd_ping "$2" ;;
    key)          cmd_key "$2" ;;
    uninstall)    cmd_uninstall ;;
    watchdog)     cmd_watchdog ;;
    ensure-core)  cmd_ensure_core ;;
    core-owned)   owned_xray_pids | grep -Fxq -- "$2" ;;
    core-stop)    kill_xray ;;
    go-env)       go_env ;;
    xray-path)    xray_path ;;
    lan-ip)       lan_ip ;;
    lan)          shift; edit_settings cmd_lan "$@" ;;
    edition)      cmd_edition "$2" ;;
    fw-up)        fw_up ;;
    fw-wait-up)   fw_wait_up ;;
    fw-ready)     fw_ready ;;
    fw-ifup)      lock_busy && exit 0; lock && [ ! -f "$CONF/off" ] && [ ! -f "$CONF/pending" ] && xray_up && proxy_listening && { fw_ready || fw_up; } ;;
    fw-down)      fw_down ;;
    direct|proxy|skip|only|block) k=$1; shift; edit_settings cmd_list "$k" "$@" ;;
    via)          shift; edit_settings cmd_via "$@" ;;
    journal)      edit_settings cmd_journal "$2" ;;
    fallback)     edit_settings cmd_fallback "$2" ;;
    info)         cmd_info ;;
    events)       cmd_events "$2" ;;
    devices)      edit_settings cmd_devices "$2" ;;
    mode)         edit_settings cmd_mode "$2" ;;
    debug)        edit_settings cmd_journal "$2" ;;
    rebuild)      cmd_rebuild ;;
    version)      echo "$SV_VERSION" ;;
    *) echo "syncvpn install [--no-key] [--ref <код>] [--standalone|--xkeen] [ссылка|ключ]"
       echo "        status | doctor | check | update | restart | on | off | uninstall"
       echo "        server [auto|<имя>] | servers | ping [srv-N] | key '<ссылка|ключ>'"
       echo "        mode all|full|list | direct|proxy|block add|del <сайт|IP> | via add|del <сайт> '<сервер>'"
       echo "        devices all|only | skip|only add|del <IP|MAC|CIDR> | lan [интерфейсы]"
       echo "        journal on|off|show | fallback on|off | edition [auto|full|lite] | info | events"; exit 2 ;;
esac
