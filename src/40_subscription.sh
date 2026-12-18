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
