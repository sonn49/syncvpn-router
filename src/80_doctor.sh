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
    elif [ "$PLATFORM" = linux ]; then
        grep -q 'syncvpn watchdog' "$CRONTAB" 2>/dev/null && grep -q 'syncvpn update' "$CRONTAB" 2>/dev/null &&
            { pidof cron >/dev/null 2>&1 || pidof crond >/dev/null 2>&1; } && cron_ok=1
    else
        pidof crond >/dev/null 2>&1 && grep -q 'syncvpn update' "$CRONTAB" 2>/dev/null &&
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
