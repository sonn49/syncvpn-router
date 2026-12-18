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
