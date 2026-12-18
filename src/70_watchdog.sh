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
