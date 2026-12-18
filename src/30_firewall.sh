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
