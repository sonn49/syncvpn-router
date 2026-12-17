# VPN на MikroTik RouterOS 7+ (контейнер Xray + hev-socks5-tunnel)

Поддерживаются все устройства MikroTik на **RouterOS 7+** с поддержкой пакетов `container` (**ARM64, ARM, x86/CHR**): hAP ax2, hAP ax3, hAP ac3, RB5009, L009, Chateau, CRS, CCR, x86/CHR.

## Архитектура

Один лёгкий Alpine-контейнер (`router/mikrotik/Dockerfile`, ~35 МБ) объединяет:
- ядро **Xray** (`VLESS Reality`, `Hysteria2`, `Trojan`, `Shadowsocks`, `VMess` и нативную подписку SyncVPN);
- **hev-socks5-tunnel** (`tun0`, безопасный MTU `1400` под PPPoE/L2TP, TCP + UDP);
- встроенный DNS-прокси (`:53`) без утечек;
- нашу единую **веб-панель** (`:8710`), доступную прямо по IP роутера (`http://192.168.88.1:8710`).

Скрипт `.rsc` для RouterOS сразу решает все типовые проблемы MikroTik:
- добавляет `connection-mark=no-mark` в правило **FastTrack** (иначе FastTrack обходит mangle и трафик не попадает в туннель);
- включает **TCP MSS clamping** (`clamp-to-pmtu`) для провайдеров на PPPoE/L2TP;
- управляет списком устройств через `address-list=syncvpn_clients`.

## Шаг 1. Включить контейнеры на MikroTik

1. Установите дополнительный пакет **`container`** для вашей версии RouterOS (из *Extra packages* на сайте MikroTik) и перезагрузите роутер.
2. Включите режим контейнеров в терминале (роутер попросит нажать кнопку Reset на корпусе или переподключить питание):
   ```mikrotik
   /system/device-mode/update container=yes
   ```
3. Подключите USB-флешку или NVMe (`ext4`) — не размещайте root-dir контейнера на встроенной NAND-памяти.

## Шаг 2. Сгенерировать и применить `.rsc`

Вы можете использовать готовый [setup-mikrotik.rsc](../mikrotik/setup-mikrotik.rsc) или сгенерировать скрипт под свою подсеть, диск и ключ:

```bash
python3 mikrotik/generate-rsc.py \
  --disk usb1 \
  --lan-subnet 192.168.88.0/24 \
  --router-ip 192.168.88.1 \
  --dns-proxy \
  --sub-url 'ВАША_ССЫЛКА_ИЛИ_КЛЮЧ' \
  -o my-mikrotik.rsc
```

> На **RouterOS 7.20+** добавьте флаг `--ros-720` (использует новый синтаксис `list=` / `envlists=` для `/container/envs`).

Вставьте содержимое `.rsc` в терминал RouterOS (WinBox → New Terminal). После скачивания образа запустите контейнер:

```mikrotik
/container/start [find comment="syncvpn"]
```

## Шаг 3. Управление

- Откройте веб-панель: `http://192.168.88.1:8710` (если `--sub-url` не указывали — добавьте ключ прямо в браузере).
- Чтобы пустить через VPN **только отдельные устройства** (например, Smart TV `192.168.88.50`), замените `syncvpn_clients`:
  ```mikrotik
  /ip/firewall/address-list remove [find list=syncvpn_clients]
  /ip/firewall/address-list add list=syncvpn_clients address=192.168.88.50 comment="syncvpn"
  ```
- Удаление всех правил и контейнера: [uninstall-mikrotik.rsc](../mikrotik/uninstall-mikrotik.rsc).

## Сборка собственного multi-arch образа

```bash
docker buildx build --platform linux/arm64,linux/arm/v7,linux/amd64 \
  -f router/mikrotik/Dockerfile -t ghcr.io/<org>/router-mikrotik:latest router/ --push
```

[Получить бесплатный тест SyncVPN →](https://t.me/SyncVPN_robot?start=s_router__m_docs)
