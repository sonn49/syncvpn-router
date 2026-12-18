#!/bin/sh
# sh router/tests/regression.sh — автономно, POSIX sh + jq, без root, сети и системных служб.
set -e
base=$(CDPATH='' cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
sed '/^detect_platform$/,$d' "$base/syncvpn.sh" > "$tmp/functions"
. "$tmp/functions"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
RUN=$tmp/run CONF=$tmp/conf XCONF=$tmp/xray DL=$tmp/run JOURNAL=$tmp/access.log
BIN=$tmp/cli PLATFORM=openwrt FW_BACKEND=nft KEENETIC_MODE=""
mkdir "$RUN" "$CONF" "$XCONF"
warn() { printf '%s\n' "$*" >&2; }
fail_test() { echo "FAIL: $*" >&2; exit 1; }
no() { if "$@"; then fail_test "unexpected success: $*"; fi; }
xray_up() { return 0; }
proxy_listening() { return 0; }
core_edition() { edition; }
flow_offload_on() { return 1; }
self_update() { :; }
ip_ok() { :; }
pkg_cleanup() { :; }
install_geo() { :; }
install_xray() { :; }
xray_version() { echo "$XRAY_VERSION"; }
xray_path() { echo "$tmp/xray-stub"; }
core_env() { :; }
cron_install() { :; }
restart_proxy() { echo restart >> "$tmp/trace"; }
wait_core() { return 0; }
device_info() { DEV_MODEL=mock; DEV_OS=mock; DEV_OS_VER=1; }
hwid() { echo test; }
curl() { cp "$tmp/bundle" "$RUN/bundle.txt"; echo 'HTTP/1.1 200 OK' > "$RUN/bundle.hdr"; }
test_config() { jq -e '.outbounds[0].protocol == "hysteria"' "$1/config.json" >/dev/null; }
ip() {
    case "$*" in
        '-4 rule list') echo "1: from all fwmark $MARK lookup $TABLE" ;;
        "-4 route show table $TABLE") [ ! -f route_error ] && echo 'local default dev lo scope host' ;;
        *) return 1 ;;
    esac
}
nft() {
    case "$1 $2 $3 $4 $5" in
        'list chain inet syncvpn prerouting') echo 'tproxy ip to 127.0.0.1:12701' ;;
        'list chain inet syncvpn dstnat') echo 'redirect to :12753' ;;
        list*) echo 'tproxy ip to 127.0.0.1:12701'; echo 'redirect to :12753' ;;
        -f*) cat > proposed; [ ! -f nft_error ] ;;
        *) fail_test "firewall mutation outside batch: $*" ;;
    esac
}
tproxy_ok() { return 0; }
echo full > "$CONF/edition"
echo full > "$CONF/mode"
echo https://test.invalid/test > "$CONF/sub_url"
echo block.example > "$CONF/block.list"
cat > bundle <<'DATA'
#syncvpn-router 1
#target openwrt
#server {"tag":"srv-1","name":"One","host":"a.example"}
#file config.json
{"inbounds":[{"tag":"tproxy-in"}],"outbounds":[{"tag":"proxy-1","protocol":"hysteria","streamSettings":{"finalmask":{"quicParams":{"congestion":"bbr"}}}},{"tag":"srv-1","protocol":"vless"},{"tag":"direct","protocol":"freedom"},{"tag":"block","protocol":"blackhole"}],"routing":{"rules":[{"domain":["domain:ru"],"outboundTag":"direct"},{"network":"tcp,udp","balancerTag":"auto"}]}}
#end
DATA
# Блокировка защищает долгий процесс. После аварии новый владелец может войти.
lock
touch -t 202001010000 "$RUN/lock"
no take_lock "$RUN/lock"
unlock
mkdir "$RUN/lock"; touch "$RUN/lock/pid.99999999"
lock; unlock
echo "ok lock"

# Запускаем обновление как отдельную команду (оно само снимает замок при выходе).
update() ( trap 'unlock' EXIT; set +e; cmd_update --no-self )
update || fail_test update
jq -e '.metrics and any(.routing.rules[]; .outboundTag=="block") and
       any(.inbounds[]; .tag=="dns-in" and .port==12753) and
       any(.outbounds[]; .tag=="dns-out" and .protocol=="dns") and
       (.routing.rules[0].inboundTag == ["dns-in"] and .routing.rules[0].outboundTag == "dns-out") and
       any(.dns.servers[]; type=="object" and .address=="localhost" and any(.domains[]; .=="domain:lan")) and
       .outbounds[0].streamSettings.finalmask.quicParams.disableChromeParrot' "$XCONF/config.json" >/dev/null
cp "$CONF/server/config.json" old
cp "$XCONF/config.json" active
cp bundle good
sed 's/hysteria/bad/' good > bundle
no update
cmp old "$CONF/server/config.json"
cmp active "$XCONF/config.json"
sed '/^#end/d' good > bundle
no update
cp good bundle
broken_rules() ( write_rules_jq() { echo 'error("test")' > "$RUN/rules.jq"; }; update )
no broken_rules
cmp active "$XCONF/config.json"
[ "$(wc -l < trace)" -eq 1 ]
echo "ok rejected subscription and rule failure"

# A syntactically valid candidate that cannot connect must not replace the old key.
failed_key() (
    trap 'unlock' EXIT
    probe() { return 1; }
    sed 's/proxy-1/proxy-2/g' good > bundle
    cmd_key https://test.invalid/replacement
)
no failed_key
cmp old "$CONF/server/config.json"
cmp active "$XCONF/config.json"
[ "$(cat "$CONF/sub_url")" = https://test.invalid/test ]
pending_key() (
    trap 'unlock' EXIT
    CONF=$tmp/fresh XCONF=$tmp/fresh/xray
    PLATFORM=merlin
    mkdir -p "$XCONF"; touch "$CONF/pending"
    disable_conflicts() { :; }
    restore_conflicts() { echo restored > "$CONF/restored"; }
    kill_xray() { :; }
    fw_down() { :; }
    probe() { return 1; }
    cmd_key https://test.invalid/first
)
no pending_key
[ -f fresh/pending ] && [ -f fresh/restored ] && [ ! -e fresh/sub_url ] && [ ! -e fresh/xray/config.json ] || fail_test pending
cp good bundle
echo "ok key rollback, including first activation"

printf 'One\na.example\n' > "$CONF/pick"
echo '[{"name":"One","host":"b.example","tag":"srv-1"},{"name":"Two","host":"a.example","tag":"srv-2"}]' > "$CONF/live.servers"
[ "$(pick_tag "$CONF/live.servers")" = srv-2 ]
sync_pick "$CONF/live.servers"
[ "$(head -n1 "$CONF/pick")" = Two ]
echo '[{"name":"Two","host":"b.example","tag":"srv-1"}]' > "$CONF/live.servers"
[ -z "$(pick_tag "$CONF/live.servers")" ]
sync_pick "$CONF/live.servers"
[ -s "$CONF/pick_missing" ]
rm -f "$CONF/pick" "$CONF/pick_missing"
echo "ok server identity"

echo only > "$CONF/devmode"
: > "$CONF/lan_if"
fw_up
grep -q '^delete table inet syncvpn' proposed
grep -q 'iifname != "br-lan" return' proposed
grep -q 'redirect to :12753' proposed
grep -q 'th dport 53 return' proposed
grep -q '^        return$' proposed
echo 192.168.1.1/99 > "$CONF/only.list"; no fw_up
echo 999.0.0.1 > "$CONF/only.list"; no fw_up
echo 192.168.1.42/24 > "$CONF/only.list"; no fw_up
echo 192.168.1.0/24 > "$CONF/only.list"; fw_up
echo aa:bb:cc:dd:ee:ff > "$CONF/only.list"; fw_up
grep -q 'ether saddr != @onlymac return' proposed
touch route_error; no fw_up; no fw_ready; rm route_error
touch nft_error; no fw_up; rm nft_error
echo "ok firewall and DNS"
(
    XCONF=$tmp/active-test; mkdir "$XCONF"
    echo '{"inbounds":[{"tag":"tproxy-in","streamSettings":{"sockopt":{"tproxy":"redirect"}}}]}' > "$XCONF/config.json"
    touch "$CONF/pending"
    [ "$(fw_mode)" = auto ]
    rm -f "$CONF/pending"
    [ "$(fw_mode)" = redirect ]
    [ "$(fw_mode build)" = tproxy ]
    [ "$(fw_mode)" = redirect ]
)
rm -f "$RUN/fw_live"
echo "ok active firewall mode during upgrades"

# R-C1: строгая проверка HTTP_HOST (DNS rebinding)
for h in '192.168.1.1:8710' '192.168.1.1' 'localhost:8710' 'my.keenetic.net' 'home-1.keenetic.pro:8710' 'r.netcraze.link' '[::1]:8710' '[fe80::1]:8710'; do
    valid_cgi_host "$h" || fail_test "host should pass: $h"
done
for h in '' 'dead.de' 'cafe.be:8710' 'evil.keenetic.com' 'my.keenetic.net.evil.com' '999.1.1.1' '192.168.1.1:99999' '[dead.de]'; do
    no valid_cgi_host "$h"
done
echo "ok cgi host"

# R-H3: list_to_json не путает regexp:/full: с IPv6
printf 'regexp:foo:bar:baz\nfull:a:b:c\n192.168.1.0/24\n2001:db8::/32\n999.1.1.1\n' > "$tmp/mix.list"
[ "$(list_to_json "$tmp/mix.list" ip)" = '["192.168.1.0/24","2001:db8::/32"]' ] || fail_test "list_to_json ip"
list_to_json "$tmp/mix.list" domain | jq -e 'index("regexp:foo:bar:baz") != null and index("full:a:b:c") != null' >/dev/null || fail_test "list_to_json domain"
echo "ok list_to_json"

# На странице не сохраняем отклонённые настройки, не считаем ошибку успехом и не трогаем чужие пути (R-C4).
cmd_ui_job() { echo "$1" > job; }
echo 'mode=all' > draft
no cmd_ui_save draft
[ -f draft ] || fail_test "cmd_ui_save deleted external file"
no cmd_ui_save "$RUN/ui-save/../draft"
cp draft "$RUN/ui-save.draft"
cmd_ui_save "$RUN/ui-save.draft"
[ "$(cat "$CONF/mode")" = full ]
[ "$(cat job)" = ui-apply ]
bad_apply() ( trap 'unlock' EXIT; test_config() { return 1; }; cmd_ui_apply )
no bad_apply
[ "$(cat "$CONF/mode")" = full ]
# R-H10: валидный список устройств не откатывается, если Xray временно перезапускается
defer_dev() ( trap 'unlock' EXIT; proxy_listening() { return 1; }; cmd_rebuild fw )
defer_dev || fail_test "cmd_rebuild fw should defer when xray is restarting"
echo "ok settings rollback and path guard"

PLATFORM=keenetic; KEENETIC_MODE=xkeen
echo original > "$XCONF/04_outbounds.json"
restore_keenetic
[ "$(cat "$XCONF/04_outbounds.json")" = original ]
backup_keenetic_once
echo changed > "$XCONF/04_outbounds.json"; echo added > "$XCONF/02_dns.json"
restore_keenetic
[ "$(cat "$XCONF/04_outbounds.json")" = original ] && [ ! -e "$XCONF/02_dns.json" ] || fail_test restore
echo "ok XKeen restore"

cat > "$BIN" <<'CLI'
#!/bin/sh
echo "$1" >> calls
[ "$1" != update ]
CLI
chmod +x "$BIN"
probe() { return 1; }
probe_direct() { return 0; }
cmd_rebuild() { echo rebuild >> calls; }
printf 'One\na.example\n' > "$CONF/pick"
cp "$CONF/server/.servers" "$CONF/live.servers"
rm -f "$CONF/updated"
cmd_watchdog || :
cmd_watchdog || :
[ -s "$CONF/pick_down" ]
[ "$(grep -c '^update$' calls)" -eq 1 ]
[ "$(grep -c '^rebuild$' calls)" -eq 1 ]
probe() { return 0; }
cmd_watchdog
[ ! -f "$CONF/pick_down" ]
echo "ok watchdog and recovery"

# Universal URI parser (VLESS, HY2 with '+', Trojan, SS, VMess) + lite mode preservation + redirect + doctor --json
PLATFORM=openwrt; FW_BACKEND=nft; KEENETIC_MODE=""
mkdir -p "$tmp/uout"
vm_b64=$(printf '%s' '{"add":"5.6.7.8","port":443,"id":"22222222-2222-2222-2222-222222222222","net":"ws","tls":"tls","sni":"vm.example.com","ps":"VMess"}' | base64 | tr -d '\r\n')
cat > "$tmp/usub.txt" <<URIS
vless://11111111-1111-1111-1111-111111111111@de1.example.com:443?security=reality&fp=chrome&pbk=PUBKEY&sid=abcd&sni=example.com&flow=xtls-rprx-vision#Germany%201
hy2://sec+ret@fi1.example.com:443?sni=fi1.example.com&obfs=salamander&obfs-password=obfspw#Finland+HY2
trojan://tr+pass@nl1.example.com:443?sni=nl1.example.com#Netherlands
ss://YWVzLTI1Ni1nY206c3NwYXNz@1.2.3.4:8388#Shadowsocks
vmess://$vm_b64
URIS
parse_universal_uris "$tmp/usub.txt" "$tmp/uout"
jq -e '(.outbounds | length) == 7 and .outbounds[0].protocol == "vless" and .outbounds[1].protocol == "hysteria" and .outbounds[1].streamSettings.hysteriaSettings.auth == "sec+ret" and .outbounds[1].streamSettings.finalmask.udp[0].type == "salamander" and .outbounds[2].protocol == "trojan" and .outbounds[2].streamSettings.tlsSettings.serverName == "nl1.example.com" and .outbounds[3].protocol == "shadowsocks" and .outbounds[4].protocol == "vmess" and .outbounds[4].streamSettings.wsSettings.path == "/" and .routing.balancers[0].tag == "auto"' "$tmp/uout/config.json" >/dev/null
describe_outbounds "$tmp/uout"
jq -e 'length == 5 and .[0].name == "Germany 1" and .[1].name == "Finland+HY2" and .[4].name == "VMess"' "$tmp/uout/.servers" >/dev/null
cp "$tmp/uout/config.json" "$tmp/uout/config.bak"
echo all > "$CONF/mode"
echo lite > "$CONF/edition"
rm -f "$CONF/pick" "$CONF/fw_mode" "$RUN/fw_mode"
user_rules_into "$tmp/uout"
# C2: lite mode MUST preserve balancer-selected srv-* outbounds on universal subscriptions
jq -e '([.outbounds[] | select(.tag | startswith("srv-"))] | length) == 5 and any(.inbounds[]; .tag == "dns-in") and any(.inbounds[]; .tag == "tproxy-in" and .port == 12701)' "$tmp/uout/config.json" >/dev/null
echo full > "$CONF/edition"
echo redirect > "$CONF/fw_mode"
cp "$tmp/uout/config.bak" "$tmp/uout/config.json"
user_rules_into "$tmp/uout"
jq -e 'any(.inbounds[]; .tag == "tproxy-in" and .port == 12702 and .streamSettings.sockopt.tproxy == "redirect" and .settings.allowedNetwork == "tcp")' "$tmp/uout/config.json" >/dev/null
cmd_doctor --json | jq -e 'type == "array" and length >= 6 and all(.[]; has("status") and has("name") and has("detail"))' >/dev/null
echo "ok universal parser, lite preservation, redirect mode and doctor"

echo 'trojan://demo@a.example:443?insecure=true' > usub.txt
no parse_universal_uris usub.txt uout
legacy=$(printf '%s' 'aes-256-gcm:a/b+=@[2001:db8::2]:8388' | base64 | tr -d '\r\n=')
cat > usub.txt <<DATA
hy2://foo/bar+=@[2001:db8::1]:443?sni=a.example#TV
trojan://demo@b.example:443?type=httpupgrade#TV
ss://$legacy#TV%20%232
DATA
base64 < usub.txt | tr '+/' '-_' | tr -d '=\n' > bundle
printf '  \r\n' >> bundle
fetch_bundle
jq -e '.outbounds[0].streamSettings.hysteriaSettings.auth == "foo/bar+=" and
    .outbounds[1].streamSettings.network == "httpupgrade" and
    .outbounds[2].settings.servers[0].password == "a/b+="' "$RUN/new/config.json" >/dev/null
jq -e 'map(.name) | unique | length == 3' "$RUN/new/.servers" >/dev/null
PLATFORM=mikrotik DNS_PORT=53
user_rules_into "$RUN/new"
jq -e 'any(.inbounds[]; .tag=="tun-in" and .port==10870) and
       any(.inbounds[]; .tag=="socks-in" and .port==10871) and
       all(.inbounds[]; .tag!="tproxy-in")' "$RUN/new/config.json" >/dev/null
echo "ok base64, IPv6, credentials, duplicate names, MikroTik TUN"
