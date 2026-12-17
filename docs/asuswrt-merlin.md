# VPN на роутерах ASUS (Asuswrt-Merlin + Entware)

Поддерживаются роутеры ASUS с прошивкой **Asuswrt-Merlin** (384.x – 3006.x) и установленным **Entware** на USB-флешке: RT-AX58U, RT-AX86U / Pro, RT-AX88U / Pro, TUF-AX3000 / AX5400, GT-AX6000, RT-AC86U, RT-AC68U, RT-BE88U и совместимые.

## Шаг 1. Подготовка роутера

1. Откройте веб-интерфейс ASUS (`http://192.168.50.1` или `http://router.asus.com`).
2. Перейдите в **Администрирование → Система**:
   - **Enable JFFS custom scripts and configs** → **Да (Yes)**;
   - **Enable SSH** → **LAN only**;
   - нажмите **Применить**.
3. Подключитесь по SSH и установите Entware через встроенный менеджер `amtm` (пункт `ep` на `ext4`-флешку).

## Шаг 2. Установка SyncVPN Router

```sh
opkg update; opkg install curl && curl -fsSLo /tmp/syncvpn.sh https://syncvpn.net/dl/router/syncvpn.sh && sh /tmp/syncvpn.sh install 'ВАША_ССЫЛКА_ИЛИ_КЛЮЧ'
```

Модуль автоматически:
- установит Xray нужной архитектуры (с автопроверкой `armv7` / `armv5` и `arm64`);
- определит доступность `xt_TPROXY` и при отсутствии модуля в ядре сам перейдёт в режим `REDIRECT` (TCP + DNS + отключение QUIC UDP/443);
- пропишет хуки в `/jffs/scripts/` (`firewall-start`, `nat-start`, `services-start`, `post-mount`);
- настроит автообновление и сторожа через встроенный планировщик **`cru`**;
- поднимет веб-панель на `http://192.168.50.1:8710` (или `http://router.asus.com:8710`).

## Шаг 3. Broadcom Flow Cache / Runner (важно для ASUS)

Аппаратное ускорение Broadcom (`Flow Cache` / `Runner`) на многих моделях ASUS перехватывает пакеты в обход `iptables`/`TPROXY`, из-за чего трафик идёт напрямую мимо VPN или обрывается.

Если `syncvpn doctor` предупреждает о Flow Cache или сайты открываются мимо VPN, отключите ускорение через SSH:

```sh
nvram set fc_disable_force=1
nvram set runner_disable_force=1
nvram commit
reboot
```

Чтобы вернуть аппаратное ускорение обратно:

```sh
nvram unset fc_disable_force
nvram unset runner_disable_force
nvram commit
reboot
```

## Диагностика и удаление

```sh
syncvpn doctor       # полная проверка (время, TPROXY/REDIRECT, Flow Cache, DNS, выход)
syncvpn uninstall    # чисто удаляет модуль, хуки в /jffs/scripts и задания cru
```

[Получить бесплатный тест SyncVPN →](https://t.me/SyncVPN_robot?start=s_router__m_docs)
