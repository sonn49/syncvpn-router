'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const vm = require('node:vm');
const { execFileSync } = require('node:child_process');

const ROUTER_DIR = path.join(__dirname, '..');
const PY = process.platform === 'win32' ? 'python' : 'python3';
const SH = ['/bin/sh', 'C:\\Program Files\\Git\\bin\\sh.exe'].find((p) => fs.existsSync(p));

const window = {};
vm.runInNewContext(fs.readFileSync(path.join(ROUTER_DIR, 'ui/app.js'), 'utf8'), { window });
const { deviceRoute, validDevice, normDevice, addDeviceRule, validSource, platformLabel, canDevices } = window.SyncVPNApp;
const device = { ip: '192.168.1.42', mac: 'aa:bb:cc:dd:ee:ff' };

test('OpenWrt skip and only use the same subnet membership, including /0 and /32', () => {
    for (const rule of ['192.168.1.0/24', '192.168.1.32/27', '0.0.0.0/0', '192.168.1.42/32']) {
        assert.equal(deviceRoute('all', [rule], device).via, false);
        assert.equal(deviceRoute('only', [rule], device).via, true);
        assert.equal(deviceRoute('only', [device.mac, rule], device).subnet, rule);
    }
    for (const rule of ['192.168.1.0/27', '192.168.1.43/32', '192.168.1.1/33', '300.0.0.0/0', '192.168.1.42/24']) {
        assert.equal(deviceRoute('all', [rule], device).via, true);
        assert.equal(deviceRoute('only', [rule], device).via, false);
    }
    assert.equal(deviceRoute('only', ['0.0.0.0/0'], { mac: device.mac }).via, false);
});

test('manual IPv4 and MAC rules remain individually editable', () => {
    for (const rule of [device.ip, device.mac.toUpperCase()]) {
        assert.equal(deviceRoute('all', [rule], device).via, false);
        assert.equal(deviceRoute('only', [rule], device).via, true);
        assert.equal(deviceRoute('only', [rule], device).subnet, undefined);
    }
});

test('validDevice rejects host-bit CIDRs and normDevice normalizes CIDRs and MAC case', () => {
    for (const ok of ['192.168.1.50', '192.168.1.0/24', '192.168.1.32/27', '0.0.0.0/0', '192.168.1.42/32', 'aa:bb:cc:dd:ee:ff', 'AA:BB:CC:DD:EE:FF']) {
        assert.equal(validDevice(ok), true, `expected valid: ${ok}`);
    }
    for (const bad of ['192.168.1.42/24', '192.168.1.33/27', '1.0.0.0/0', '192.168.1.0/33', '300.0.0.1', 'aa:bb:cc:dd:ee', '']) {
        assert.equal(validDevice(bad), false, `expected invalid: ${bad}`);
    }
    assert.equal(normDevice('192.168.1.42/24'), '192.168.1.0/24');
    assert.equal(normDevice('192.168.1.35/27'), '192.168.1.32/27');
    assert.equal(normDevice('10.20.30.40/0'), '0.0.0.0/0');
    assert.equal(normDevice('AA:BB:CC:DD:EE:FF'), 'aa:bb:cc:dd:ee:ff');
});

test('addDeviceRule deduplicates MACs case-insensitively and normalizes host-bit CIDRs', () => {
    const list = ['AA:BB:CC:DD:EE:FF'];
    assert.equal(addDeviceRule(list, 'aa:bb:cc:dd:ee:ff').ok, true);
    assert.deepEqual(list, ['AA:BB:CC:DD:EE:FF']);
    assert.equal(addDeviceRule(list, '192.168.1.42/24').ok, true);
    assert.equal(addDeviceRule(list, '192.168.1.0/24').ok, true);
    assert.deepEqual(list, ['AA:BB:CC:DD:EE:FF', '192.168.1.0/24']);
    assert.equal(addDeviceRule(list, '999.1.1.1').ok, false);
});

test('UI helpers accept universal keys/subscriptions and describe all platforms', () => {
    for (const ok of [
        'https://sub.syncvpn.net/abc123',
        'vless://11111111-1111-1111-1111-111111111111@example.com:443?security=reality#DE Germany 1',
        'hy2://secret@example.com:443?sni=example.com#FI Fast',
        'hysteria2://secret@example.com:443#NL',
        'trojan://pass@example.com:443#US',
        'ss://YWVzLTI1Ni1nY206cGFzcw==@1.2.3.4:8388#SS 1',
        'vmess://eyJhZGQiOiIxLjIuMy40In0=',
    ]) {
        assert.equal(validSource(ok), true, `expected valid source: ${ok}`);
    }
    for (const bad of ['', 'http://example.com/sub', 'https://example.com/', 'ftp://1.2.3.4/a', 'random text']) {
        assert.equal(validSource(bad), false, `expected invalid source: ${bad}`);
    }
    assert.equal(platformLabel({ platform: 'openwrt', fw_backend: 'ipt' }), 'OpenWrt (fw3/iptables)');
    assert.equal(platformLabel({ platform: 'openwrt', fw_backend: 'nft' }), 'OpenWrt (fw4/nftables)');
    assert.equal(platformLabel({ platform: 'keenetic', keenetic_mode: 'standalone' }), 'Keenetic (автономный)');
    assert.equal(platformLabel({ platform: 'keenetic', keenetic_mode: 'xkeen' }), 'Keenetic + XKeen');
    assert.equal(platformLabel({ platform: 'merlin' }), 'Asuswrt-Merlin');
    assert.equal(platformLabel({ platform: 'mikrotik' }), 'MikroTik RouterOS');
    assert.equal(canDevices({ platform: 'merlin', can_devices: true }), true);
    assert.equal(canDevices({ platform: 'keenetic', can_devices: false }), false);
});

test('luci-acl.json grants /usr/bin/syncvpn exec only in write ACL', () => {
    const acl = JSON.parse(fs.readFileSync(path.join(ROUTER_DIR, 'ui/luci-acl.json'), 'utf8'));
    const entry = acl['luci-app-syncvpn'];
    assert.equal(entry.read, undefined);
    assert.deepEqual(entry.write.file['/usr/bin/syncvpn'], ['exec']);
    assert.deepEqual(entry.write.file['/tmp/syncvpn/ui-save*.txt'], ['write']);
});

test('build.py matches committed syncvpn.sh and builds all UI bundles cleanly', () => {
    execFileSync(PY, [path.join(ROUTER_DIR, 'build.py'), '--check']);
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'syncvpn-ui-'));
    try {
        execFileSync(PY, [path.join(ROUTER_DIR, 'build.py'), '--ui', tmp]);
        for (const f of ['keenetic-ui.html', 'router-ui.html', 'luci-syncvpn.js', 'luci-menu.json', 'luci-acl.json']) {
            const p = path.join(tmp, f);
            assert.equal(fs.existsSync(p), true, `missing built UI file: ${f}`);
            const buf = fs.readFileSync(p);
            assert.equal(buf.includes(0x0d), false, `CRLF in ${f}`);
            assert.equal(buf.toString('utf8').includes('/*APP_'), false, `unreplaced placeholder in ${f}`);
        }
    } finally {
        fs.rmSync(tmp, { recursive: true, force: true });
    }
});

test('public router files contain no private keys or tokens', () => {
    const forbidden = [/-----BEGIN [A-Z ]*PRIVATE KEY-----/, /\bghp_[A-Za-z0-9]{20,}\b/, /FASTLY_API_TOKEN/];
    const walk = (dir) => {
        for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
            if (ent.name === '__pycache__' || ent.name === 'assets' || ent.name === 'tests' || ent.name === 'publish.py' || ent.name === '.git') continue;
            const full = path.join(dir, ent.name);
            if (ent.isDirectory()) { walk(full); continue; }
            const txt = fs.readFileSync(full, 'utf8');
            for (const re of forbidden) {
                assert.equal(re.test(txt), false, `secret pattern ${re} found in ${path.relative(ROUTER_DIR, full)}`);
            }
        }
    };
    walk(ROUTER_DIR);
});

test('router jq scripts never use Oniguruma regex functions (OpenWrt jq has no regex)', () => {
    const sh = fs.readFileSync(path.join(ROUTER_DIR, 'syncvpn.sh'), 'utf8');
    // Match jq pipe calls to test/match/sub/gsub/capture/scan (OpenWrt jq is built --without-oniguruma)
    assert.equal(/\|\s*(test|match|sub|gsub|capture|scan)\s*\(/.test(sh), false, 'found Oniguruma jq regex function');
});

test('MikroTik .rsc generator keeps FastTrack unchanged, LAN-only UI NAT, MSS clamp, ROS 7.20+, and rejects injection', () => {
    const setup = execFileSync(PY, [
        path.join(ROUTER_DIR, 'mikrotik/generate-rsc.py'),
        '--disk', 'usb1-part1',
        '--lan-subnet', '192.168.50.0/24',
        '--router-ip', '192.168.50.1',
        '--ref', 'master42',
        '--dns-proxy',
        '--sub-url', 'https://sub.syncvpn.net/demo',
    ], { encoding: 'utf8' });
    assert.match(setup, /connection-mark=no-mark action=mark-connection/);
    assert.match(setup, /\/container add file="usb1-part1\/syncvpn\.tar"/);
    assert.doesNotMatch(setup, /^\/container\/config set /m);
    assert.doesNotMatch(setup, /^\/ip\/firewall\/filter set .*fasttrack/m);
    assert.match(setup, /list=syncvpn_clients address=192\.168\.50\.0\/24 disabled=yes/);
    for (const [file, flag] of [['setup', '--dns-proxy'], ['uninstall', '--uninstall']]) {
        const generated = execFileSync(PY, [path.join(ROUTER_DIR, 'mikrotik/generate-rsc.py'), flag, '--ros-720'], { encoding: 'utf8' });
        const saved = fs.readFileSync(path.join(ROUTER_DIR, 'mikrotik', file + '-mikrotik.rsc'), 'utf8');
        assert.equal(generated.replace(/\r/g, '').trim(), saved.replace(/\r/g, '').trim());
    }
    const master = fs.readFileSync(path.join(ROUTER_DIR, 'tools/master-cmd.html'), 'utf8');
    assert.match(master, /--router-ip/);
    assert.doesNotMatch(master, /--lan-ip/);
    assert.match(setup, /change-mss new-mss=clamp-to-pmtu/);
    assert.match(setup, /in-interface-list=LAN dst-address=192\.168\.50\.1/);
    assert.match(setup, /key=REF value="master42"/);
    assert.match(setup, /dst-port=53 action=dst-nat to-addresses=172\.17\.20\.2 to-ports=53/);
    assert.match(setup, /root-dir="usb1-part1\/syncvpn-root"/);

    const setup720 = execFileSync(PY, [
        path.join(ROUTER_DIR, 'mikrotik/generate-rsc.py'),
        '--ros-720',
    ], { encoding: 'utf8' });
    assert.match(setup720, /list=syncvpn-env/);
    assert.match(setup720, /envlists=syncvpn-env/);

    // Reject RouterOS script injection via newline or invalid disk/router-ip
    assert.throws(() => execFileSync(PY, [
        path.join(ROUTER_DIR, 'mikrotik/generate-rsc.py'),
        '--sub-url', 'https://sub.example/a\n/system reboot',
    ], { stdio: 'pipe' }));
    assert.throws(() => execFileSync(PY, [
        path.join(ROUTER_DIR, 'mikrotik/generate-rsc.py'),
        '--disk', 'usb1; /system reboot',
    ], { stdio: 'pipe' }));

    const uninstall = execFileSync(PY, [
        path.join(ROUTER_DIR, 'mikrotik/generate-rsc.py'),
        '--uninstall',
    ], { encoding: 'utf8' });
    assert.match(uninstall, /\/container\/remove \[find comment="syncvpn"\]/);
    assert.match(uninstall, /\/routing\/table remove \[find name="syncvpn" comment="syncvpn"\]/);
});

test('build_geoip.py handles out-of-order protobuf fields', () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'syncvpn-geoip-'));
    try {
        const cidr = Buffer.from([0x12, 0x06, 0x0a, 0x04, 0x01, 0x02, 0x03, 0x04]);
        const ccRu = Buffer.from([0x0a, 0x02, ...Buffer.from('RU')]);
        const entryRu = Buffer.concat([cidr, ccRu]);
        const entryUs = Buffer.concat([Buffer.from([0x0a, 0x02, ...Buffer.from('US')]), Buffer.from([0x18, 0x00])]);
        const srcBuf = Buffer.concat([
            Buffer.from([0x0a, entryRu.length]), entryRu,
            Buffer.from([0x0a, entryUs.length]), entryUs,
        ]);
        const src = path.join(tmp, 'in.dat');
        const dst = path.join(tmp, 'out.dat');
        fs.writeFileSync(src, srcBuf);
        execFileSync(PY, [path.join(ROUTER_DIR, 'tools/build_geoip.py'), src, dst, 'ru']);
        const out = fs.readFileSync(dst);
        assert.deepEqual(out, Buffer.concat([Buffer.from([0x0a, entryRu.length]), entryRu]));
    } finally {
        fs.rmSync(tmp, { recursive: true, force: true });
    }
});

test('syncvpn.sh POSIX syntax, security guards, multi-platform firewall, URI parser, hooks & ref', { skip: !SH }, () => {
    const script = path.join(ROUTER_DIR, 'syncvpn.sh');
    execFileSync(SH, ['-n', script]);
    assert.equal(fs.readFileSync(script).includes(0x0d), false);

    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'syncvpn-sh-'));
    const shTmp = tmp.replace(/\\/g, '/');
    const shScript = script.replace(/\\/g, '/');
    try {
        const harness = `
set -e
sed '/^detect_platform$/,$d' "${shScript}" > "${shTmp}/funcs.sh"
. "${shTmp}/funcs.sh"
RUN="${shTmp}/run" CONF="${shTmp}/conf" CRONTAB="${shTmp}/crontab" PLATFORM=openwrt FW_BACKEND=nft
mkdir -p "$RUN" "$CONF"

# Strict HTTP_HOST (OpenWrt, Keenetic, Netcraze, Asuswrt-Merlin, .lan/.local)
for h in '192.168.1.1:8710' '192.168.50.1:8710' 'localhost:8710' 'my.keenetic.net' 'home-1.keenetic.pro:8710' 'r.netcraze.link' 'router.asus.com:8710' 'asusrouter.com' 'openwrt.lan:8710' 'gw.local' '[::1]:8710' '[fe80::1]:8710'; do
    valid_cgi_host "$h" || { echo "expected valid host: $h" >&2; exit 1; }
done
for h in '' 'dead.de' 'cafe.be:8710' 'evil.keenetic.com' 'my.keenetic.net.evil.com' 'router.asus.com.evil.com' '999.1.1.1' '192.168.1.1:99999' '[dead.de]' 'a:b:c'; do
    ! valid_cgi_host "$h" || { echo "expected invalid host: $h" >&2; exit 1; }
done

# Atomic same-FS put()
printf 'hello\\n' > "$RUN/src"
put "$RUN/src" "$CONF/dst"
[ ! -e "$RUN/src" ] && [ "$(cat "$CONF/dst")" = "hello" ]

# cmd_ui_save path guard
printf 'mode=all\\n' > "${shTmp}/outside"
if ( cmd_ui_save "${shTmp}/outside" ) >/dev/null 2>&1; then exit 1; fi
[ -f "${shTmp}/outside" ]
if ( cmd_ui_save "$RUN/ui-save/../outside" ) >/dev/null 2>&1; then exit 1; fi

# valid_devices & dev_elems
printf '192.168.1.42/24\\n' > "${shTmp}/bad_cidr"
! valid_devices "${shTmp}/bad_cidr"
[ "$(dev_elems "${shTmp}/bad_cidr" ip)" = "elements = { 192.168.1.0/24 }" ]
printf '192.168.1.0/24\\n192.168.1.32/27\\n0.0.0.0/0\\n192.168.1.42/32\\nAA:BB:CC:DD:EE:FF\\n' > "${shTmp}/ok_dev"
valid_devices "${shTmp}/ok_dev"

# age() guards negative deltas
touch -d '2099-01-01 00:00:00' "${shTmp}/future" 2>/dev/null || touch -t 203701010000 "${shTmp}/future"
[ "$(age "${shTmp}/future")" -eq 999999999 ]

# Sources & partner ref
valid_sub_url "https://sub.syncvpn.net/abcDEF123_~"
! valid_sub_url "https://sub.syncvpn.net/"
! valid_sub_url "http://sub.syncvpn.net/abc"
valid_source "vless://11111111-1111-1111-1111-111111111111@de1.example.com:443?security=reality#DE"
valid_source "hy2://pass@fi1.example.com:443?sni=fi1.example.com#FI"
valid_ref "master_77-ru"
! valid_ref "bad ref!"
[ "$(trial_url)" = "\${TRIAL_URL_BASE}?start=s_router__m_ui" ]
echo "master_77" > "$CONF/ref"
[ "$(trial_url)" = "\${PARTNER_URL_BASE}/master_77" ]
echo "ref_ABC123" > "$CONF/ref"
[ "$(trial_url)" = "\${TRIAL_URL_BASE}?start=ref_ABC123" ]

# Multi-LAN nft expression
[ "$(nft_if_expr "br-lan")" = '"br-lan"' ]
[ "$(nft_if_expr "br-lan br-guest")" = '{ "br-lan", "br-guest" }' ]

# Universal URI TSV parser (VLESS, HY2 with '+' in password, Trojan, SS, IPv6, percent decoding)
cat > "${shTmp}/uris.txt" <<'URIS'
vless://uuid-1@de.example.com:443?security=reality&pbk=KEY#Germany%201
hy2://a+b=c@[2001:db8::1]:8443?sni=fi.example.com#Finland+Fast
trojan://secret+1@nl.example.com:443#NL
ss://YWVzLTI1Ni1nY206cGFzcw==@1.2.3.4:8388#SS1
URIS
uri_lines_to_tsv "${shTmp}/uris.txt" > "${shTmp}/uris.tsv"
[ "$(wc -l < "${shTmp}/uris.tsv")" -eq 4 ]
grep -q '^vless	uuid-1	de.example.com	443	security=reality&pbk=KEY	Germany 1$' "${shTmp}/uris.tsv"
grep -q '^hysteria2	a+b=c	2001:db8::1	8443	sni=fi.example.com	Finland+Fast$' "${shTmp}/uris.tsv"
grep -q '^trojan	secret+1	nl.example.com	443		NL$' "${shTmp}/uris.tsv"
grep -q '^ss	YWVzLTI1Ni1nY206cGFzcw==	1.2.3.4	8388		SS1$' "${shTmp}/uris.tsv"

# H11: Web UI key rejects local file paths
printf 'secret\\n' > "${shTmp}/localfile"
valid_source "${shTmp}/localfile"
! valid_remote_source "${shTmp}/localfile"
valid_remote_source "VLESS://uuid-1@de.example.com:443#Germany 1"

# C1: MikroTik container mode never touches devices or host TPROXY
PLATFORM=mikrotik; FW_BACKEND=tun
! can_manage_devices
[ "$(fw_mode)" = tun ]
PLATFORM=openwrt; FW_BACKEND=nft

# Merlin / Padavan hook idempotency
hook_add "${shTmp}/firewall-start" "/opt/bin/syncvpn fw-ifup"
hook_add "${shTmp}/firewall-start" "/opt/bin/syncvpn fw-ifup"
[ "$(grep -c 'syncvpn-router' "${shTmp}/firewall-start")" -eq 1 ]
hook_del "${shTmp}/firewall-start"
[ "$(grep -c 'syncvpn-router' "${shTmp}/firewall-start")" -eq 0 ]

# nft REDIRECT fallback & DoT/QUIC rules
echo "br-lan br-guest" > "$CONF/lan_if"
echo redirect > "$CONF/fw_mode"
nft() {
    case "$1" in
        -f*) cat > "${shTmp}/nft.rules" ;;
        list*) echo "redirect to :$DNS_PORT"; echo "redirect to :$REDIRECT_PORT" ;;
    esac
}
hw_offload_warn() { :; }
fw_up
grep -q 'iifname != { "br-lan", "br-guest" } return' "${shTmp}/nft.rules"
grep -q "redirect to :$REDIRECT_PORT" "${shTmp}/nft.rules"
grep -q "udp dport 443 reject" "${shTmp}/nft.rules"
grep -q "th dport 853 reject" "${shTmp}/nft.rules"

# iptables TPROXY + REDIRECT + PREROUTING jump check (OpenWrt fw3 / Merlin / Keenetic standalone)
PLATFORM=merlin; FW_BACKEND=ipt; echo tproxy > "$CONF/fw_mode"; echo br0 > "$CONF/lan_if"
: > "${shTmp}/ipt.log"
iptables() {
    echo "ipt $*" >> "${shTmp}/ipt.log"
    case "$*" in *"-d 192.168.0.0/16 -j RETURN"*) [ "$FAIL_LOCAL" != 1 ] || return 1 ;; esac
    case "$*" in
        '-t nat -S SYNCVPN_DNS') echo "-A SYNCVPN_DNS -p udp --dport 53 -j REDIRECT --to-ports $DNS_PORT" ;;
        '-t mangle -S SYNCVPN_TP') echo "-A SYNCVPN_TP -p tcp -j TPROXY --on-port $TPROXY_PORT" ;;
        '-t nat -S SYNCVPN_TCP') echo "-A SYNCVPN_TCP -p tcp -j REDIRECT --to-ports $REDIRECT_PORT" ;;
        '-t nat -C PREROUTING -i br0 -j SYNCVPN_DNS_SEL') return 0 ;;
        '-t mangle -C PREROUTING -i br0 -j SYNCVPN_SEL') return 0 ;;
        '-t nat -C PREROUTING -i br0 -j SYNCVPN_TCP_SEL') return 0 ;;
    esac
}
ip6tables() { echo "ip6t $*" >> "${shTmp}/ipt.log"; }
ip() {
    case "$*" in
        '-4 rule list') echo "156: from all fwmark $MARK lookup $TABLE" ;;
        '-4 route show table '*) echo "local default dev lo scope host" ;;
        *) return 1 ;;
    esac
}
fw_up
grep -q "TPROXY --on-port $TPROXY_PORT" "${shTmp}/ipt.log"
grep -q -- "--dport 853 -j REJECT" "${shTmp}/ipt.log"
grep -q -- "-d 192.168.0.0/16 -j RETURN" "${shTmp}/ipt.log"

echo redirect > "$CONF/fw_mode"
: > "${shTmp}/ipt.log"
fw_up
grep -q "REDIRECT --to-ports $REDIRECT_PORT" "${shTmp}/ipt.log"
grep -q -- "--dport 443 -j REJECT" "${shTmp}/ipt.log"
grep -q -- "-d 192.168.0.0/16 -j RETURN" "${shTmp}/ipt.log"
if FAIL_LOCAL=1 fw_up >/dev/null 2>&1; then exit 1; fi

# cron_remove keeps unrelated user cron entries
PLATFORM=openwrt
printf '0 4 * * * /root/my-syncvpn-backup.sh\\n15 * * * * /usr/bin/syncvpn update >/dev/null 2>&1\\n*/5 * * * * /usr/bin/syncvpn watchdog >/dev/null 2>&1\\n' > "$CRONTAB"
cron_remove
grep -q 'my-syncvpn-backup.sh' "$CRONTAB"
! grep -q 'syncvpn update' "$CRONTAB"
! grep -q 'syncvpn watchdog' "$CRONTAB"

# Keenetic Vixie Cron: cron_running / cron_kick recognize "cron" (not only "crond")
PLATFORM=keenetic
pidof() { [ "$1" = cron ] && echo 4242; }
cron_running
cron_kick
pidof() { return 1; }
! cron_running
`;
        execFileSync(SH, ['-c', harness], { stdio: 'pipe' });
    } finally {
        fs.rmSync(tmp, { recursive: true, force: true });
    }
});
