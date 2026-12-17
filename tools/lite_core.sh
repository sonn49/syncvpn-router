#!/bin/sh
# Minimal Xray build for 128 MB routers (lite mode): drops gRPC, WireGuard/TUN, MASQUE, XDRIVE, pprof.
# Usage: docker run --rm -v <dir>:/out golang:<ver> sh /out/lite_core.sh <xray_ver> /out <arch>...
set -eu
VER=$1; OUT=$2; shift 2
SRC=/tmp/xray-src
TARBALL=/tmp/xray-src.tar.gz
rm -rf "$SRC" "$TARBALL" && mkdir -p "$SRC"
curl -fsSL -m 300 -o "$TARBALL" "https://github.com/XTLS/Xray-core/archive/refs/tags/v$VER.tar.gz"
got=$(sha256sum "$TARBALL" | awk '{print $1}')
echo "xray-src v$VER sha256=$got"
if [ -n "${XRAY_SRC_SHA256:-}" ]; then
    want=$(printf '%s' "$XRAY_SRC_SHA256" | tr 'A-F' 'a-f')
    [ "$got" = "$want" ] || { echo "xray-src sha256 mismatch: got $got want $want" >&2; rm -f "$TARBALL"; exit 1; }
fi
tar -xzf "$TARBALL" -C "$SRC" --strip-components=1
rm -f "$TARBALL"
cd "$SRC"

# Заглушки: от пакета остаётся только описание конфига (*.pb.go без gRPC-сервисов).
for p in proxy/wireguard proxy/tun proxy/masque transport/internet/masque transport/internet/xdrive \
    transport/internet/grpc app/commander app/log/command app/proxyman/command app/stats/command \
    app/observatory/command app/router/command; do
    [ -d "$p" ] || { echo "нет пакета $p — сверить список с релизом $VER" >&2; exit 1; }
    for f in "$p"/*.go; do
        case "$f" in *_grpc.pb.go) rm -f "$f" ;; *.pb.go) ;; proxy/tun/wfp_leak.go) ;; *) rm -f "$f" ;; esac
    done
done
# Константы и проверка, на которые ссылается infra/conf (сами транспорты не собираются).
cat > transport/internet/masque/lite_stub.go <<'EOF'
package masque

const (
	DefaultPath = "/.well-known/masque/ip/*/*/"
	WarpHost    = "cloudflareaccess.com"
	WarpPath    = "/"
)
EOF
cat > transport/internet/xdrive/lite_stub.go <<'EOF'
package xdrive

import "errors"

func ValidateS3Config(c *Config) error { return errors.New("xdrive is not in this build") }
EOF
# Метрики (трафик и замеры для страницы) — без pprof: он тянет шаблоны и профилировщик.
sed -i '/"net\/http\/pprof"/d; /mux\.HandleFunc("\/debug\/pprof\//d' app/metrics/metrics.go
grep -q pprof app/metrics/metrics.go && { echo "pprof остался в app/metrics" >&2; exit 1; }

cat > main/distro/all/all.go <<'EOF'
package all

// SyncVPN lite: только то, что использует модуль роутера.
import (
	_ "github.com/xtls/xray-core/app/dispatcher"
	_ "github.com/xtls/xray-core/app/proxyman/inbound"
	_ "github.com/xtls/xray-core/app/proxyman/outbound"
	_ "github.com/xtls/xray-core/app/dns"
	_ "github.com/xtls/xray-core/app/dns/fakedns"
	_ "github.com/xtls/xray-core/app/geodata"
	_ "github.com/xtls/xray-core/app/log"
	_ "github.com/xtls/xray-core/app/metrics"
	_ "github.com/xtls/xray-core/app/policy"
	_ "github.com/xtls/xray-core/app/router"
	_ "github.com/xtls/xray-core/app/stats"
	_ "github.com/xtls/xray-core/app/observatory"
	_ "github.com/xtls/xray-core/transport/internet/tagged/taggedimpl"
	_ "github.com/xtls/xray-core/proxy/blackhole"
	_ "github.com/xtls/xray-core/proxy/dns"
	_ "github.com/xtls/xray-core/proxy/dokodemo"
	_ "github.com/xtls/xray-core/proxy/freedom"
	_ "github.com/xtls/xray-core/proxy/http"
	_ "github.com/xtls/xray-core/proxy/loopback"
	_ "github.com/xtls/xray-core/proxy/socks"
	_ "github.com/xtls/xray-core/proxy/vless/outbound"
	_ "github.com/xtls/xray-core/proxy/hysteria"
	_ "github.com/xtls/xray-core/proxy/trojan"
	_ "github.com/xtls/xray-core/proxy/shadowsocks"
	_ "github.com/xtls/xray-core/proxy/vmess/outbound"
	_ "github.com/xtls/xray-core/transport/internet/reality"
	_ "github.com/xtls/xray-core/transport/internet/splithttp"
	_ "github.com/xtls/xray-core/transport/internet/websocket"
	_ "github.com/xtls/xray-core/transport/internet/httpupgrade"
	_ "github.com/xtls/xray-core/transport/internet/tcp"
	_ "github.com/xtls/xray-core/transport/internet/tls"
	_ "github.com/xtls/xray-core/transport/internet/udp"
	_ "github.com/xtls/xray-core/transport/internet/hysteria"
	_ "github.com/xtls/xray-core/transport/internet/headers/noop"
	_ "github.com/xtls/xray-core/main/json"
	_ "github.com/xtls/xray-core/main/confloader/external"
)
EOF

export CGO_ENABLED=0 GOOS=linux GOFLAGS=-mod=mod GOTOOLCHAIN=local
for a in "$@"; do
    unset GOARM GOMIPS
    case "$a" in
        mipsle-sf) export GOARCH=mipsle GOMIPS=softfloat ;;
        mips-sf) export GOARCH=mips GOMIPS=softfloat ;;
        arm64) export GOARCH=arm64 ;;
        armv7) export GOARCH=arm GOARM=7 ;;
        armv6) export GOARCH=arm GOARM=6 ;;
        armv5) export GOARCH=arm GOARM=5 ;;
        amd64) export GOARCH=amd64 ;;
        386) export GOARCH=386 ;;
        riscv64) export GOARCH=riscv64 ;;
        *) echo "неизвестная arch $a" >&2; exit 1 ;;
    esac
    # core.build = syncvpn-lite: по `xray version` модуль отличает лёгкое ядро от полного.
    go build -o "$OUT/xray-lite-$VER-$a" -trimpath -buildvcs=false \
        -ldflags "-X github.com/xtls/xray-core/core.build=syncvpn-lite -s -w -buildid=" ./main
    echo "$a: $(wc -c < "$OUT/xray-lite-$VER-$a")"
done
