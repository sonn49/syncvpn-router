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
