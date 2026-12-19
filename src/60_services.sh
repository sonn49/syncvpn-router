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
