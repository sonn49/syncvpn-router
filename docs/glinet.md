# VPN на GL.iNet Beryl AX (MT3000) / Flint 2 (MT6000) / Slate AX

Роутеры **GL.iNet** работают на базе OpenWrt:
- **GL.iNet Firmware 4.x (MT3000, Slate AX, Opal и др.):** использует OpenWrt 21.02 (`fw3` / `iptables`).
- **GL.iNet Firmware 4.6+ / чистый OpenWrt (MT6000 Flint 2 и др.):** использует OpenWrt 23.05+ (`fw4` / `nftables`).

Модуль **SyncVPN Router** автоматически определяет обе ветки (`fw3` и `fw4`) и сам выбирает рабочий перехват (`TPROXY` или запасной `REDIRECT`, если в ядре прошивки нет модуля TPROXY).

## Подготовка на стоковой прошивке GL.iNet

1. Откройте веб-панель GL.iNet (`http://192.168.8.1`).
2. Отключите встроенный VPN-клиент GL.iNet (WireGuard / OpenVPN), чтобы не было двойного туннелирования.
3. Откройте **Приложения → Сетевое ускорение (Network Acceleration)** и **выключите** аппаратное ускорение (ECM / HWNAT), иначе часть трафика будет обходить прокси.

## Установка

1. Подключитесь по SSH (пароль — тот же, что в веб-панели GL.iNet):
   ```sh
   ssh root@192.168.8.1
   ```
2. Запустите установку:
   ```sh
   wget -qO /tmp/syncvpn.sh https://syncvpn.net/dl/router/syncvpn.sh && sh /tmp/syncvpn.sh install 'ВАША_ССЫЛКА_ИЛИ_КЛЮЧ'
   ```
3. Панель управления:
   - если установлен LuCI: `http://192.168.8.1/cgi-bin/luci/admin/services/syncvpn` (**Система → Дополнительные настройки → LuCI → Службы → SyncVPN**);
   - если LuCI не установлен: `http://192.168.8.1:8710`.

## Диагностика

```sh
syncvpn doctor
```

Команда сразу покажет, какой бэкенд активен (`ipt/tproxy`, `nft/tproxy` или `redirect`), и проверит, выключено ли ускорение ECM/Flow Offloading.

[Получить бесплатный тест SyncVPN →](https://t.me/SyncVPN_robot?start=s_router__m_docs)
