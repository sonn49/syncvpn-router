# VPN на TP-Link Archer AX23 / C6 / C7 (OpenWrt)

На заводской прошивке TP-Link запуск Xray невозможен, но популярные модели (**Archer AX23 v1, C6 v3, C7 v5, C6U, MR600** и другие из таблицы совместимости OpenWrt) поддерживают официальный **OpenWrt**.

## Установка после прошивки на OpenWrt

1. Подключитесь к роутеру по SSH:
   ```sh
   ssh root@192.168.1.1
   ```
2. Выполните установку:
   ```sh
   wget -qO /tmp/syncvpn.sh https://syncvpn.net/dl/router/syncvpn.sh && sh /tmp/syncvpn.sh install 'ВАША_ССЫЛКА_ИЛИ_КЛЮЧ'
   ```
3. Откройте **LuCI (`http://192.168.1.1`) → Службы → SyncVPN**.

## Советы для TP-Link со 128 МБ RAM (Archer AX23 / C6 / C7)

- Модуль автоматически включит **лёгкий режим (`lite`)**: установит облегчённое ядро Xray (через `squashfs`, если мало флеша), настроит `zram-swap` и ограничит потребление памяти Go (`GOMEMLIMIT`).
- Если на устройстве всего 64 МБ RAM (старые ревизии C6 v2 / WR841N) — для Xray этого недостаточно; рекомендуем модели от 128–256 МБ RAM (Xiaomi AX3000T, Cudy WR3000).
- Проверьте, что **Flow Offloading** отключён в *LuCI → Сеть → Межсетевой экран*, и прогоните `syncvpn doctor`.

[Получить бесплатный тест SyncVPN →](https://t.me/SyncVPN_robot?start=s_router__m_docs)
