FROM python:3.13-alpine AS builder
WORKDIR /src
COPY build.py syncvpn.sh ./
COPY src ./src
COPY ui ./ui
RUN python3 build.py && python3 build.py --ui /out-ui

FROM alpine:3.21

ARG TARGETARCH
ARG XRAY_VERSION=26.10.31
ARG HEV_VERSION=2.14.0

RUN apk add --no-cache ca-certificates curl jq iproute2 iptables lighttpd lighttpd-mod_cgi tzdata unzip

RUN set -eu; \
    case "${TARGETARCH}" in \
        arm64) XARCH="arm64-v8a"; HARCH="linux-arm64" ;; \
        arm)   XARCH="arm32-v7a"; HARCH="linux-arm32v7" ;; \
        amd64) XARCH="64";        HARCH="linux-x86_64" ;; \
        *) echo "Unsupported arch: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    BASE="https://github.com/XTLS/Xray-core/releases/download/v${XRAY_VERSION}"; \
    curl -fsSL -o /tmp/xray.zip "${BASE}/Xray-linux-${XARCH}.zip"; \
    curl -fsSL -o /tmp/xray.dgst "${BASE}/Xray-linux-${XARCH}.zip.dgst"; \
    WANT=$(awk -F'= ' '/SHA2-256=/ {print $2; exit}' /tmp/xray.dgst | tr -d ' \r\n'); \
    GOT=$(sha256sum /tmp/xray.zip | awk '{print $1}'); \
    [ -n "$WANT" ] && [ "$WANT" = "$GOT" ]; \
    unzip -p /tmp/xray.zip xray > /usr/local/bin/xray; \
    chmod 755 /usr/local/bin/xray; \
    rm -f /tmp/xray.zip /tmp/xray.dgst; \
    curl -fsSL -o /usr/local/bin/hev-socks5-tunnel "https://github.com/heiher/hev-socks5-tunnel/releases/download/${HEV_VERSION}/hev-socks5-tunnel-${HARCH}"; \
    chmod 755 /usr/local/bin/hev-socks5-tunnel

COPY --from=builder /src/syncvpn.sh /usr/local/bin/syncvpn
COPY --from=builder /out-ui/router-ui.html /usr/local/share/syncvpn-ui/index.html
COPY mikrotik/entrypoint.sh /entrypoint.sh
RUN chmod 755 /usr/local/bin/syncvpn /entrypoint.sh \
    && mkdir -p /etc/syncvpn /usr/local/share/syncvpn-ui \
    && touch /etc/syncvpn/.mikrotik

ENV SYNCVPN_CONTAINER=mikrotik
EXPOSE 53/udp 53/tcp 8710/tcp

ENTRYPOINT ["/entrypoint.sh"]
