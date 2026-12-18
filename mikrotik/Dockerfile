FROM python:3.13-alpine AS builder
WORKDIR /src
COPY build.py syncvpn.sh ./
COPY src ./src
COPY ui ./ui
RUN python3 build.py && python3 build.py --ui /out-ui

FROM alpine:3.21 AS cores

ARG TARGETARCH
ARG XRAY_VERSION=26.10.31
ARG HEV_VERSION=2.14.0

RUN apk add --no-cache ca-certificates curl unzip
COPY mikrotik/checksums.txt /tmp/checksums.txt

RUN set -eu; \
    case "${TARGETARCH}" in \
        arm64) XARCH="arm64-v8a"; HARCH="linux-arm64" ;; \
        arm)   XARCH="arm32-v7a"; HARCH="linux-arm32v7" ;; \
        amd64) XARCH="64";        HARCH="linux-x86_64" ;; \
        *) echo "Unsupported arch: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    BASE="https://github.com/XTLS/Xray-core/releases/download/v${XRAY_VERSION}"; \
    cd /tmp; \
    X="Xray-linux-${XARCH}.zip"; H="hev-socks5-tunnel-${HARCH}"; \
    curl --retry 2 -fsSLo "$X" "${BASE}/$X"; \
    curl --retry 2 -fsSLo "$H" "https://github.com/heiher/hev-socks5-tunnel/releases/download/${HEV_VERSION}/$H"; \
    for file in "$X" "$H"; do awk -v f="$file" '$2==f' checksums.txt | sha256sum -c -; done; \
    mkdir /out; unzip -p "$X" xray > /out/xray; mv "$H" /out/hev-socks5-tunnel; chmod 755 /out/*

FROM alpine:3.21
RUN apk add --no-cache ca-certificates curl jq iproute2 iptables lighttpd tzdata \
    && test -f /usr/lib/lighttpd/mod_cgi.so
COPY --from=cores /out/ /usr/local/bin/

COPY --from=builder /src/syncvpn.sh /usr/local/bin/syncvpn
COPY --from=builder /out-ui/router-ui.html /usr/local/share/syncvpn-ui/index.html
COPY mikrotik/entrypoint.sh /entrypoint.sh
RUN chmod 755 /usr/local/bin/syncvpn /entrypoint.sh \
    && mkdir -p /etc/syncvpn /usr/local/share/syncvpn-ui \
    && touch /etc/syncvpn/.mikrotik

ENV SYNCVPN_CONTAINER=mikrotik
EXPOSE 53/udp 53/tcp 8710/tcp

ENTRYPOINT ["/entrypoint.sh"]
