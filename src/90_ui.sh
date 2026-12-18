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
