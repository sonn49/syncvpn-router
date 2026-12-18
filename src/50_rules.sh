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
