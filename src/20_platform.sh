is_xkeen_mode() {
    [ "$PLATFORM" = keenetic ] && [ "$KEENETIC_MODE" = xkeen ]
}

bundle_target() {
    if is_xkeen_mode; then echo keenetic; else echo openwrt; fi
}

can_manage_devices() {
    ! is_xkeen_mode && [ "$PLATFORM" != mikrotik ]
}

detect_platform() {
    FW_BACKEND=nft
    KEENETIC_MODE=""
    INIT_SYS=""
    if [ -f /etc/syncvpn/.mikrotik ] || [ "${SYNCVPN_CONTAINER:-}" = mikrotik ]; then
        PLATFORM=mikrotik
        CONF=/etc/syncvpn
        XCONF=$CONF/xray
        ASSET=$CONF
        BIN=/usr/local/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=$RUN
        JOURNAL=$RUN/access.log
        CRONTAB=/etc/crontabs/root
        UI_DIR=/usr/local/share/syncvpn-ui
        DNS_PORT=53
        FW_BACKEND=tun
        INIT_SYS=container
    elif [ -f /etc/openwrt_release ]; then
        PLATFORM=openwrt
        CONF=/etc/syncvpn
        XCONF=$CONF/xray
        ASSET=$CONF
        BIN=/usr/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=$RUN
        JOURNAL=$RUN/access.log
        CRONTAB=/etc/crontabs/root
        UI_DIR=/www/syncvpn-ui
        if command -v fw4 >/dev/null 2>&1 || { command -v nft >/dev/null 2>&1 && ! [ -x /sbin/fw3 ]; }; then
            FW_BACKEND=nft
        else
            FW_BACKEND=ipt
        fi
    elif [ -d /opt/etc/ndm ] || [ -x /opt/sbin/xkeen ]; then
        PLATFORM=keenetic
        CONF=/opt/etc/syncvpn
        BIN=/opt/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=/opt/tmp/syncvpn
        JOURNAL=$RUN/access.log
        CRONTAB=/opt/var/spool/cron/crontabs/root
        UI_DIR=/opt/share/syncvpn-ui
        KEENETIC_MODE=$(cat "$CONF/keenetic_mode" 2>/dev/null || :)
        if [ -z "$KEENETIC_MODE" ]; then
            if [ -x /opt/sbin/xkeen ] && [ -x /opt/etc/init.d/S05xkeen ]; then
                KEENETIC_MODE=xkeen
            else
                KEENETIC_MODE=standalone
            fi
        fi
        if [ "$KEENETIC_MODE" = xkeen ]; then
            XCONF=/opt/etc/xray/configs
            ASSET=/opt/etc/xray/dat
        else
            XCONF=$CONF/xray
            ASSET=$CONF
        fi
        FW_BACKEND=ipt
        if command -v nft >/dev/null 2>&1 && ! command -v iptables >/dev/null 2>&1; then FW_BACKEND=nft; fi
    elif [ -d /jffs ] && command -v nvram >/dev/null 2>&1 && { command -v cru >/dev/null 2>&1 || [ -d /jffs/scripts ]; }; then
        PLATFORM=merlin
        CONF=/opt/etc/syncvpn
        XCONF=$CONF/xray
        ASSET=$CONF
        BIN=/opt/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=/opt/tmp/syncvpn
        JOURNAL=$RUN/access.log
        CRONTAB=""
        UI_DIR=/opt/share/syncvpn-ui
        FW_BACKEND=ipt
    elif [ -d /etc/storage ] && command -v nvram >/dev/null 2>&1 && [ -d /opt ]; then
        PLATFORM=padavan
        CONF=/opt/etc/syncvpn
        XCONF=$CONF/xray
        ASSET=$CONF
        BIN=/opt/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=/opt/tmp/syncvpn
        JOURNAL=$RUN/access.log
        CRONTAB=/opt/var/spool/cron/crontabs/root
        UI_DIR=/opt/share/syncvpn-ui
        FW_BACKEND=ipt
    elif [ "$(uname -s 2>/dev/null)" = Linux ]; then
        PLATFORM=linux
        CONF=/etc/syncvpn
        XCONF=$CONF/xray
        ASSET=$CONF
        BIN=/usr/local/bin/syncvpn
        RUN=/tmp/syncvpn
        DL=$RUN
        JOURNAL=$RUN/access.log
        if [ -f /etc/alpine-release ]; then CRONTAB=/etc/crontabs/root
        else CRONTAB=/etc/cron.d/syncvpn; fi
        UI_DIR=/usr/local/share/syncvpn-ui
        if command -v nft >/dev/null 2>&1; then FW_BACKEND=nft; else FW_BACKEND=ipt; fi
        if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then INIT_SYS=systemd
        elif command -v rc-service >/dev/null 2>&1; then INIT_SYS=openrc
        else INIT_SYS=direct; fi
    else
        die "платформа не поддерживается (нужен OpenWrt, Keenetic, Asuswrt-Merlin, Padavan или Linux)"
    fi

    local private_dir
    for private_dir in "$CONF" "$RUN" "$DL"; do
        [ ! -L "$private_dir" ] && mkdir -p "$private_dir" && chmod 700 "$private_dir" || die "не удалось защитить $private_dir"
    done
    for _p in /opt/sbin /opt/bin /usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin; do
        [ -d "$_p" ] || continue
        case ":$PATH:" in *":$_p:"*) ;; *) PATH="${PATH:+$PATH:}$_p" ;; esac
    done
    export PATH

    if [ "$DL" != "$RUN" ] && [ -f "$DL/events.log" ]; then
        cat "$DL/events.log" >> "$RUN/events.log" 2>/dev/null && rm -f "$DL/events.log"
        for _f in ping.json check; do [ -f "$DL/$_f" ] && { [ -f "$RUN/$_f" ] || mv -f "$DL/$_f" "$RUN/$_f"; }; done
    fi
    XBIN=$(xray_path)
}

xray_path() {
    if is_xkeen_mode; then echo /opt/sbin/xray; return; fi
    if [ -f "$CONF/xray_path" ]; then cat "$CONF/xray_path"; return; fi
    case "$PLATFORM" in
        keenetic|merlin|padavan|linux) echo "$CONF/bin/xray" ;;
        mikrotik) echo /usr/local/bin/xray ;;
        *) echo /usr/bin/xray ;;
    esac
}

detect_arch() {
    local a=""
    if [ "$PLATFORM" = openwrt ]; then
        . /etc/openwrt_release 2>/dev/null
        a=$DISTRIB_ARCH
    elif command -v opkg >/dev/null 2>&1; then
        a=$(opkg print-architecture 2>/dev/null | awk '$1=="arch" && $2!="all" && $2!="noarch" {print $2}' | tail -n1)
    fi
    [ -n "$a" ] || a=$(uname -m)
    case "$a" in
        mipsel*|mipsle*) echo mipsle-sf ;;
        mips64*) die "архитектура $a пока не поддерживается" ;;
        mips*) echo mips-sf ;;
        aarch64*|arm64*) echo arm64 ;;
        arm_arm1176*|armv6*) echo armv6 ;;
        arm_arm926*|arm_xscale*|armv5*) echo armv5 ;;
        arm*) echo armv7 ;;
        x86_64*|amd64*) echo amd64 ;;
        i386*|i686*|x86*) echo 386 ;;
        riscv64*) echo riscv64 ;;
        *) die "неизвестная архитектура $a" ;;
    esac
}

lan_ifaces() {
    local saved d
    saved=$(tr '\n,' '  ' 2>/dev/null < "$CONF/lan_if" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/[[:space:]]\+/ /g')
    if [ -n "$saved" ]; then echo "$saved"; return 0; fi
    case "$PLATFORM" in
        openwrt) echo br-lan ;;
        keenetic) echo br0 ;;
        merlin|padavan)
            d=$(nvram get lan_ifname 2>/dev/null)
            echo "${d:-br0}" ;;
        linux)
            local wan
            wan=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
            d=$(ip -4 route show 2>/dev/null | awk -v w="$wan" '$1 ~ /^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[01])\.)/ && $2 == "dev" && $3 != "" && $3 != w && $3 !~ /^(docker|veth|tun|lo)/ {print $3; exit}')
            echo "${d:-br0}" ;;
        mikrotik) echo eth0 ;;
    esac
}

lan_ip() {
    local ifs i ip
    if [ "$PLATFORM" = openwrt ]; then
        ip=$(uci -q get network.lan.ipaddr 2>/dev/null | awk '{print $1}' | cut -d/ -f1)
        [ -n "$ip" ] && { echo "$ip"; return 0; }
    elif [ "$PLATFORM" = merlin ] || [ "$PLATFORM" = padavan ]; then
        ip=$(nvram get lan_ipaddr 2>/dev/null)
        [ -n "$ip" ] && { echo "$ip"; return 0; }
    fi
    ifs=$(lan_ifaces)
    for i in $ifs; do
        ip=$(ip -4 addr show "$i" 2>/dev/null | awk '/inet / {split($2, a, "/"); print a[1]; exit}')
        [ -n "$ip" ] && { echo "$ip"; return 0; }
    done
    return 1
}

hwid() {
    local m h r model i
    [ -s "$CONF/hwid" ] && { cat "$CONF/hwid"; return; }
    if [ "$PLATFORM" = openwrt ] && [ -f /etc/config/netshift ]; then
        h=$(uci -q show netshift 2>/dev/null | sed -n "s/^netshift\.[^.]*\.subscription_hwid='\(.*\)'$/\1/p" | head -n1)
        if [ -z "$h" ]; then
            if [ -f /sys/class/net/eth0/address ]; then m=$(cat /sys/class/net/eth0/address)
            else m=$(cat /sys/class/net/br-lan/address 2>/dev/null || :); fi
            model=$(cat /tmp/sysinfo/model 2>/dev/null || :)
            r=$(printf '%s-%s' "$m" "${model:-OpenWrt Router}" | md5sum | cut -c1-16)
            h="$(echo "$r" | cut -c1-4)-$(echo "$r" | cut -c5-8)-$(echo "$r" | cut -c9-12)-$(echo "$r" | cut -c13-16)"
        fi
        echo "$h"; return
    fi
    for i in $(lan_ifaces) br-lan br0 eth0 end0 enp1s0; do
        m=$(cat "/sys/class/net/$i/address" 2>/dev/null || :)
        [ -n "$m" ] && [ "$m" != "00:00:00:00:00:00" ] && { echo "$m" | tr -d ':' | tr 'abcdef' 'ABCDEF'; return; }
    done
    if [ -r /etc/machine-id ]; then
        cut -c1-16 /etc/machine-id | tr 'abcdef' 'ABCDEF'
        return
    fi
    die "не найден MAC LAN-интерфейса"
}

mem_kb() { awk '/^MemTotal:/ {print $2; ok=1} END {if (!ok) print 0}' /proc/meminfo 2>/dev/null || echo 0; }

edition_set() {
    local e
    e=$(cat "$CONF/edition" 2>/dev/null || :)
    case "$e" in full|lite) echo "$e" ;; *) echo auto ;; esac
}

edition() {
    local e kb
    e=$(edition_set)
    [ "$e" != auto ] && { echo "$e"; return; }
    kb=$(mem_kb)
    if [ "${kb:-0}" -lt $LITE_RAM_KB ]; then echo lite; else echo full; fi
}

check_memory() {
    local kb
    kb=$(mem_kb)
    [ "${kb:-0}" -ge $MIN_RAM_KB ] && return 0
    [ "$SYNCVPN_FORCE" = 1 ] && { warn "памяти $(( ${kb:-0} / 1024 )) МБ — ставлю по SYNCVPN_FORCE=1"; return 0; }
    die "у роутера $(( ${kb:-0} / 1024 )) МБ памяти, нужно от 128 МБ (обойти: SYNCVPN_FORCE=1)"
}

go_env() {
    local kb
    kb=$(mem_kb)
    if [ "$(edition)" = lite ]; then
        echo "GOMEMLIMIT=$(awk -v k="${kb:-131072}" 'BEGIN { m = int(k / 5120); print (m < 24 ? 24 : m) }')MiB GOGC=50"
    else
        echo "GOMEMLIMIT=$(awk -v k="${kb:-262144}" 'BEGIN { m = int(k / 2048); print (m < 64 ? 64 : m) }')MiB"
    fi
}

device_info() {
    local info
    case "$PLATFORM" in
        openwrt)
            . /etc/openwrt_release 2>/dev/null
            DEV_OS="OpenWrt"
            DEV_OS_VER="${DISTRIB_RELEASE:-unknown}"
            DEV_MODEL=$(cat /tmp/sysinfo/model 2>/dev/null || :) ;;
        keenetic)
            info=$(ndmc -c 'show version' 2>/dev/null)
            DEV_OS="Keenetic OS"
            DEV_OS_VER=$(echo "$info" | awk '/title:/ {print $2}')
            DEV_MODEL=$(echo "$info" | awk -F': ' '/model:/ {print $2}') ;;
        merlin)
            DEV_OS="Asuswrt-Merlin"
            DEV_OS_VER=$(nvram get buildno 2>/dev/null)
            DEV_MODEL=$(nvram get productid 2>/dev/null) ;;
        padavan)
            DEV_OS="Padavan"
            DEV_OS_VER=$(nvram get firmver_sub 2>/dev/null)
            DEV_MODEL=$(nvram get productid 2>/dev/null) ;;
        mikrotik)
            DEV_OS="MikroTik RouterOS"
            DEV_OS_VER="7"
            DEV_MODEL="MikroTik-Container" ;;
        *)
            DEV_OS="Linux"
            DEV_OS_VER=$(uname -r 2>/dev/null)
            DEV_MODEL=$(cat /sys/firmware/devicetree/base/model 2>/dev/null | tr -d '\0')
            [ -n "$DEV_MODEL" ] || DEV_MODEL=$(hostname 2>/dev/null) ;;
    esac
    DEV_MODEL=$(echo "${DEV_MODEL:-router}" | tr ' ()' '---' | tr -cd 'A-Za-z0-9._-')
}

xray_version() {
    local m k v e
    [ -x "$XBIN" ] || return 1
    m=$(date -r "$XBIN" +%s 2>/dev/null)
    if [ -n "$m" ] && [ -f "$RUN/xray_ver" ] && read -r k v e < "$RUN/xray_ver" && [ "$k" = "$XBIN:$m" ] && [ -n "$v" ] && [ -n "$e" ]; then
        echo "$v"; return 0
    fi
    set -- $("$XBIN" version 2>/dev/null | head -n1)
    v=$2
    case "$*" in *syncvpn-lite*) e=lite ;; *) e=full ;; esac
    [ -n "$v" ] && [ -n "$m" ] && echo "$XBIN:$m $v $e" > "$RUN/xray_ver"
    echo "$v"
}

core_edition() {
    xray_version >/dev/null || return 1
    awk '{print $3}' "$RUN/xray_ver" 2>/dev/null
}

PKG_CMD="opkg install"
pkg_add() {
    if command -v apk >/dev/null 2>&1; then
        PKG_CMD="apk add"
        [ -n "$PKG_UPDATED" ] || { apk update >/dev/null 2>&1; PKG_UPDATED=1; }
        apk add "$@" >/dev/null 2>&1
    elif command -v opkg >/dev/null 2>&1; then
        PKG_CMD="opkg install"
        [ -n "$PKG_UPDATED" ] || { opkg update >/dev/null 2>&1; PKG_UPDATED=1; }
        opkg install "$@" >/dev/null 2>&1
    elif command -v apt-get >/dev/null 2>&1; then
        PKG_CMD="apt-get install -y"
        [ -n "$PKG_UPDATED" ] || { apt-get update -qq >/dev/null 2>&1; PKG_UPDATED=1; }
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@" >/dev/null 2>&1
    else
        return 1
    fi
}

pkg_cleanup() {
    # Не очищаем общий кэш пакетов хоста.
    PKG_UPDATED=""
    return 0
}

ip_ok() {
    ip rule list >/dev/null 2>&1 || return 1
    # iproute2 возвращает ошибку для ещё не созданной таблицы.
    ip -4 route show table main >/dev/null 2>&1
}

ensure_packages() {
    local need="" p
    [ "$PLATFORM" = mikrotik ] && return 0
    case "$PLATFORM" in
        keenetic|merlin|padavan)
            [ "$PLATFORM" = merlin ] && [ "$(nvram get jffs2_scripts 2>/dev/null)" != 1 ] && \
                die "включите JFFS custom scripts: Веб-интерфейс ASUS → Администрирование → Система → Enable JFFS custom scripts → Применить"
            command -v opkg >/dev/null 2>&1 || die "нужен Entware (opkg)"
            for p in curl jq; do
                command -v "$p" >/dev/null 2>&1 || need="$need $p"
            done
            if ! is_xkeen_mode; then
                command -v iptables >/dev/null 2>&1 || need="$need iptables"
                ip_ok || need="$need ip-full"
            fi
            [ -n "$need" ] && { say "ставлю пакеты:$need"; pkg_add $need || die "не поставились пакеты:$need"; }
            return 0 ;;
        linux)
            ip_ok || need="$need iproute2"
            if command -v apt-get >/dev/null 2>&1; then
                command -v cron >/dev/null 2>&1 || need="$need cron"
                command -v pidof >/dev/null 2>&1 || need="$need sysvinit-utils"
            fi
            for p in curl jq; do
                command -v "$p" >/dev/null 2>&1 || need="$need $p"
            done
            if [ "$FW_BACKEND" = nft ]; then
                command -v nft >/dev/null 2>&1 || need="$need nftables"
            else
                command -v iptables >/dev/null 2>&1 || need="$need iptables"
            fi
            [ -n "$need" ] && { say "ставлю пакеты:$need"; pkg_add $need || die "не поставились пакеты:$need"; }
            return 0 ;;
    esac

    command -v curl >/dev/null 2>&1 || need="$need curl"
    command -v jq >/dev/null 2>&1 || need="$need jq"
    if [ "$FW_BACKEND" = nft ]; then
        fw_probe_nft_tproxy || need="$need kmod-nft-tproxy"
        ip_ok || need="$need ip-full"
    else
        command -v iptables >/dev/null 2>&1 || need="$need iptables"
        fw_probe_ipt_tproxy || need="$need iptables-mod-tproxy kmod-ipt-tproxy"
        ip_ok || need="$need ip-full"
    fi
    if [ -n "$need" ]; then
        say "ставлю пакеты:$need"
        pkg_add $need || warn "часть пакетов не поставилась ($need) — проверю доступный режим перехвата"
    fi
    command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || die "нужны curl и jq ($PKG_CMD curl jq)"
    [ "$(edition)" = lite ] && lite_packages
    pkg_cleanup
}

lite_packages() {
    local need="" sw
    [ "$PLATFORM" = openwrt ] || return 0
    sw=$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null)
    grep -q ' loop$' /proc/devices 2>/dev/null || modprobe loop 2>/dev/null
    grep -q ' loop$' /proc/devices 2>/dev/null || need="$need kmod-loop"
    if [ "$sw" = 0 ] && [ ! -x /etc/init.d/zram ]; then need="$need zram-swap"; fi
    if [ -n "$need" ]; then
        say "лёгкий режим: ставлю$need"
        if pkg_add $need; then
            for p in $need; do echo "$p" >> "$CONF/added_pkgs"; done
        else warn "не поставилось:$need — работаю без них"; fi
    fi
    grep -q ' loop$' /proc/devices 2>/dev/null || modprobe loop 2>/dev/null
    if [ -x /etc/init.d/zram ] && [ "$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null)" = 0 ]; then
        if grep -qxF zram-swap "$CONF/added_pkgs" 2>/dev/null; then
            /etc/init.d/zram enable 2>/dev/null; /etc/init.d/zram start >/dev/null 2>&1
        fi
    fi
    [ "$sw" = 0 ] && [ "$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null)" != 0 ] && ev "лёгкий режим: включён zram-swap"
    return 0
}

loop_ok() {
    grep -q ' loop$' /proc/devices 2>/dev/null || modprobe loop 2>/dev/null
    grep -q ' loop$' /proc/devices 2>/dev/null && grep -q squashfs /proc/filesystems 2>/dev/null
}

core_mount() {
    if ! awk -v m="$2" '$2 == m { f = 1 } END { exit !f }' /proc/mounts; then
        mkdir -p "$2" && mount -t squashfs -o loop,ro "$1" "$2" 2>/dev/null || { rmdir "$2" 2>/dev/null; return 1; }
    fi
    [ -x "$2/xray" ] || { umount "$2" 2>/dev/null; rmdir "$2" 2>/dev/null; return 1; }
    echo "$2/xray"
}

core_drop_old() {
    local mp f
    for mp in $(awk '$3 == "squashfs" {print $2}' /proc/mounts | grep "^$RUN/core-"); do
        [ "$mp/xray" = "$XBIN" ] && continue
        umount -l "$mp" 2>/dev/null; rmdir "$mp" 2>/dev/null
    done
    for f in "$CONF"/xray-*.sqfs "$RUN"/xray-*.sqfs; do
        [ -f "$f" ] && [ "$f" != "$(cat "$CONF/xray_sqfs" 2>/dev/null)" ] && rm -f "$f"
    done
    [ "$XBIN" != "$RUN/xray" ] && rm -f "$RUN/xray"
    [ "$XBIN" != "$CONF/xray-core" ] && rm -f "$CONF/xray-core"
    if [ "$1" = /usr/bin/xray ] && [ "$XBIN" != /usr/bin/xray ] && [ -f "$CONF/xray_ours" ]; then
        rm -f /usr/bin/xray "$CONF/xray_ours"
    fi
    return 0
}

install_core_sqfs() {
    local img x fsz
    say "качаю ядро Xray $XRAY_VERSION (лёгкое, squashfs)…"
    fetch "$BASE_URL/$1.sqfs" "$DL/xray.sqfs.new" || { rm -f "$DL/xray.sqfs.new"; return 1; }
    sums_ok "$DL/xray.sqfs.new" "$1.sqfs" || { rm -f "$DL/xray.sqfs.new"; warn "$1.sqfs: ошибка sha256"; return 1; }
    fsz=$(wc -c < "$DL/xray.sqfs.new" 2>/dev/null); case "$fsz" in ''|*[!0-9]*) fsz=0 ;; esac
    if [ "${2:-0}" -gt $((fsz / 1024 + 1024)) ]; then img=$CONF/xray-$XRAY_VERSION.sqfs
    else img=$RUN/xray-$XRAY_VERSION.sqfs; fi
    put "$DL/xray.sqfs.new" "$img" || return 1
    if ! x=$(core_mount "$img" "$RUN/core-$XRAY_VERSION") || ! "$x" version >/dev/null 2>&1; then
        umount "$RUN/core-$XRAY_VERSION" 2>/dev/null; rmdir "$RUN/core-$XRAY_VERSION" 2>/dev/null; rm -f "$img"
        return 1
    fi
    echo "$x" > "$CONF/xray_path"; echo "$img" > "$CONF/xray_sqfs"
    XBIN=$x; rm -f "$RUN/xray_ver"
    core_drop_old "$3"
    say "ядро: $(xray_version) ($(core_edition)) → $img"
}

try_download_xray() {
    local arch=$1 ed=$2 name
    if [ "$ed" = lite ]; then name="xray-lite-$XRAY_VERSION-$arch"; else name="xray-$XRAY_VERSION-$arch"; fi
    say "качаю ядро Xray $XRAY_VERSION ($arch, $ed)…"
    fetch "$BASE_URL/$name.gz" "$DL/xray.gz" || return 1
    sums_ok "$DL/xray.gz" "$name.gz" || { rm -f "$DL/xray.gz"; return 1; }
    gzip -dc "$DL/xray.gz" > "$DL/xray.new" && chmod 755 "$DL/xray.new" || { rm -f "$DL/xray.gz" "$DL/xray.new"; return 1; }
    rm -f "$DL/xray.gz"
    "$DL/xray.new" version >/dev/null 2>&1 || { rm -f "$DL/xray.new"; return 2; }
    return 0
}

install_xray() {
    local ed cur ced arch name dst free_kb old_kb avail_kb sz fsz was rc
    ed=$(edition)
    cur=$(xray_version || :); ced=$(core_edition || :)
    if [ "$PLATFORM" = openwrt ] && [ "$(xray_path)" = /usr/bin/xray ] && [ ! -f "$CONF/xray_ours" ]; then cur=""; fi
    if [ -n "$cur" ] && [ "$ced" = "$ed" ] && ! version_lt "$cur" "$XRAY_VERSION"; then return 0; fi
    arch=$(detect_arch) || return 1
    if [ "$ed" = lite ]; then name="xray-lite-$XRAY_VERSION-$arch"; else name="xray-$XRAY_VERSION-$arch"; fi
    fetch_sums || return 1
    if [ "$PLATFORM" = openwrt ]; then
        was=$(cat "$CONF/xray_path" 2>/dev/null || :)
        free_kb=$(df -Pk /usr/bin 2>/dev/null | awk 'END {print $4}')
        case "$free_kb" in ''|*[!0-9]*) free_kb=0 ;; esac
        old_kb=0
        if [ -f "$CONF/xray_ours" ] && [ -f /usr/bin/xray ]; then
            fsz=$(wc -c < /usr/bin/xray 2>/dev/null); case "$fsz" in ''|*[!0-9]*) fsz=0 ;; esac
            old_kb=$((fsz / 1024))
        fi
        avail_kb=$((free_kb + old_kb))
        if [ "$ed" = lite ] && [ "$avail_kb" -lt 36864 ] && grep -q "  $name.sqfs\$" "$RUN/SHA256SUMS" && loop_ok; then
            install_core_sqfs "$name" "$avail_kb" "$was" && return 0
            warn "squashfs не подключился — ставлю ядро файлом"
        fi
    fi
    rc=0; try_download_xray "$arch" "$ed" || rc=$?
    if [ "$rc" -eq 2 ] && [ "$arch" = armv7 ]; then
        warn "armv7 не запустился — пробую armv5"
        rc=0; try_download_xray armv5 "$ed" || rc=$?
    fi
    [ "$rc" -eq 0 ] || { warn "не удалось скачать или запустить ядро Xray ($arch)"; return 1; }

    case "$PLATFORM" in
        openwrt)
            fsz=$(wc -c < "$DL/xray.new" 2>/dev/null); case "$fsz" in ''|*[!0-9]*) fsz=0 ;; esac
            sz=$((fsz / 1024 + 4096))
            if [ "${avail_kb:-0}" -le "$sz" ]; then dst=$RUN/xray
            elif [ -e /usr/bin/xray ] && [ ! -f "$CONF/xray_ours" ]; then dst=$CONF/bin/xray
            else dst=/usr/bin/xray; fi ;;
        keenetic|merlin|padavan|linux)
            if is_xkeen_mode; then dst=/opt/sbin/xray
            else dst=$CONF/bin/xray; fi ;;
        mikrotik) dst=/usr/local/bin/xray ;;
    esac

    mkdir -p "$(dirname "$dst")"
    if [ "$dst" = "$RUN/xray" ]; then
        mv -f "$DL/xray.new" "$dst" || { rm -f "$DL/xray.new"; return 1; }
    else
        cp "$DL/xray.new" "$dst.tmp.$$" && chmod 755 "$dst.tmp.$$" && mv -f "$dst.tmp.$$" "$dst" && rm -f "$DL/xray.new" \
            || { rm -f "$dst.tmp.$$" "$DL/xray.new"; return 1; }
    fi
    XBIN=$dst; rm -f "$RUN/xray_ver"
    if [ "$PLATFORM" = openwrt ]; then
        echo "$dst" > "$CONF/xray_path"; rm -f "$CONF/xray_sqfs"
        core_drop_old "$was"
        [ "$dst" = /usr/bin/xray ] && touch "$CONF/xray_ours" || rm -f "$CONF/xray_ours"
    elif ! is_xkeen_mode; then
        echo "$dst" > "$CONF/xray_path"
    fi
    say "ядро: $(xray_version) ($(core_edition)) → $dst"
}

install_geo() {
    local f="$ASSET/$GEO_FILE"
    if [ -s "$f" ] && [ "$(age "$f")" -lt 604800 ] && [ "$1" != force ]; then return 0; fi
    fetch_sums
    fetch "$BASE_URL/$GEO_FILE" "$RUN/geo.dat" || { [ -s "$f" ] && return 0; die "не скачался $GEO_FILE"; }
    sums_check "$RUN/geo.dat" "$GEO_FILE"
    mkdir -p "$ASSET" && put "$RUN/geo.dat" "$f"
}

xkeen_installed() {
    [ -x /opt/sbin/xkeen ] && [ -f /opt/sbin/.xkeen/import.sh ] && [ -x /opt/etc/init.d/S05xkeen ]
}

install_xkeen() {
    local d="$DL/xkeen" u ok="" sd
    say "ставлю XKeen…"
    command -v tar >/dev/null 2>&1 || opkg install tar >/dev/null 2>&1
    fetch_sums
    rm -rf "$d" && mkdir -p "$d/x"
    for u in "$BASE_URL/xkeen.tar.gz" https://github.com/jameszeroX/XKeen/releases/latest/download/xkeen.tar.gz; do
        fetch "$u" "$d/xkeen.tar.gz" 2>/dev/null && sums_ok "$d/xkeen.tar.gz" xkeen.tar.gz \
            && tar -tzf "$d/xkeen.tar.gz" >/dev/null 2>&1 && { ok=1; break; }
    done
    [ -n "$ok" ] || return 1
    tar -xzf "$d/xkeen.tar.gz" -C "$d/x" || return 1
    [ -f "$d/x/xkeen" ] || return 1
    if [ -d "$d/x/_xkeen" ]; then sd="$d/x/_xkeen"; else sd="$d/x/.xkeen"; fi
    [ -d "$sd" ] || return 1
    mv -f "$d/x/xkeen" /opt/sbin/xkeen && rm -rf /opt/sbin/.xkeen /opt/sbin/_xkeen && mv "$sd" /opt/sbin/.xkeen
    chmod +x /opt/sbin/xkeen
    printf '1\n1\n1\n' | XKEEN_FOREGROUND=1 /opt/sbin/xkeen -io >"$RUN/xkeen-install.log" 2>&1
    rm -rf "$d"
    xkeen_installed
}

hosts_tsv() {
    case "$PLATFORM" in
        openwrt)
            [ -s /tmp/dhcp.leases ] && awk '{ print $3 "\t" ($4 == "*" ? "" : $4) "\t" $2 }' /tmp/dhcp.leases ;;
        keenetic)
            if [ "$(age "$RUN/hosts.tsv")" -gt 600 ]; then
                if ndmc -c 'show ip hotspot' 2>/dev/null | awk '
                    function out() { if (ip != "") print ip "\t" (nm != "" ? nm : hn) "\t" mac; ip = ""; nm = ""; hn = ""; mac = "" }
                    /^ *host:/ || /^ *host *$/ { out() }
                    /^ *mac:/ { mac = $2 } /^ *ip:/ { ip = $2 }
                    /^ *hostname:/ { $1 = ""; sub(/^ /, ""); hn = $0 } /^ *name:/ { $1 = ""; sub(/^ /, ""); nm = $0 }
                    END { out() }' > "$RUN/hosts.tsv.$$" 2>/dev/null; then
                    mv -f "$RUN/hosts.tsv.$$" "$RUN/hosts.tsv"
                else
                    rm -f "$RUN/hosts.tsv.$$"
                fi
            fi
            cat "$RUN/hosts.tsv" 2>/dev/null ;;
        merlin|padavan)
            if [ -s /var/lib/misc/dnsmasq.leases ]; then
                awk '{ print $3 "\t" ($4 == "*" ? "" : $4) "\t" $2 }' /var/lib/misc/dnsmasq.leases
            elif [ -s /tmp/dnsmasq.leases ]; then
                awk '{ print $3 "\t" ($4 == "*" ? "" : $4) "\t" $2 }' /tmp/dnsmasq.leases
            elif [ -r /proc/net/arp ]; then
                awk 'NR > 1 && $3 != "0x0" && $4 != "00:00:00:00:00:00" { print $1 "\t\t" tolower($4) }' /proc/net/arp
            fi ;;
        linux)
            if [ -s /var/lib/misc/dnsmasq.leases ]; then
                awk '{ print $3 "\t" ($4 == "*" ? "" : $4) "\t" $2 }' /var/lib/misc/dnsmasq.leases
            else
                ip -4 neigh show 2>/dev/null | awk '$5 ~ /^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/ { print $1 "\t\t" tolower($5) }'
            fi ;;
    esac
    return 0
}
