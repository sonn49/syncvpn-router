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
    [ "$PLATFORM" = keenetic ] && [ -s "$CONF/sub_url" ] && ! pidof crond >/dev/null 2>&1 && cron_kick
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
