# VPN и YouTube на Xiaomi AX3000T / AX6000 / Redmi AX6 (OpenWrt)

Роутеры **Xiaomi AX3000T**, **Redmi AX6000**, **Xiaomi AX3600**, **AX6S** и **Mi Router 4A Gigabit** на прошивке OpenWrt (MediaTek Filogic / MT7621) отлично подходят под Xray: 256–512 МБ RAM дают сотни мегабит скорости без тормозов, а на моделях со 128 МБ (например, 4A Gigabit) автоматически включается лёгкий режим (`lite` + `zram`).

> На заводской китайской/глобальной прошивке Xiaomi сторонние модули не ставятся — сначала прошейте официальный **OpenWrt 23.05 / 24.10** (или ImmortalWrt) для вашей ревизии.

## Установка за 2 минуты

1. Подключитесь к роутеру по SSH:
   ```sh
   ssh root@192.168.1.1
   ```
2. Запустите установку (поддерживается подписка SyncVPN или любой ключ `vless://`, `hy2://`, `trojan://`, `ss://`):
   ```sh
   wget -qO /tmp/syncvpn.sh https://syncvpn.net/dl/router/syncvpn.sh && sh /tmp/syncvpn.sh install 'ВАША_ССЫЛКА_ИЛИ_КЛЮЧ'
   ```
   Если ключа ещё нет, установите без него и добавьте позже через браузер:
   ```sh
   wget -qO /tmp/syncvpn.sh https://syncvpn.net/dl/router/syncvpn.sh && sh /tmp/syncvpn.sh install --no-key
   ```
3. Откройте веб-панель управления: **LuCI (`192.168.1.1`) → Службы → SyncVPN**.

## Важно для MediaTek Filogic (AX3000T / AX6000)

На MediaTek Filogic аппаратное ускорение (`Hardware Flow Offloading` / `bridger`) может пускать часть трафика мимо прозрачного прокси:
1. В LuCI откройте **Сеть → Межсетевой экран → Разгрузка маршрутизации** и снимите галочки с программного и аппаратного Flow Offloading.
2. Проверьте состояние одной командой:
   ```sh
   syncvpn doctor
   ```

## Частые вопросы

- **Мало места во флеше (16 МБ, например 4A Gigabit):** модуль сам перейдёт в режим `lite` и подключит сжатый образ ядра `squashfs` + `zram-swap`.
- **Нужно пустить VPN только на телевизор:** откройте вкладку **Устройства → Только включённые ниже** и отметьте Smart TV.
- **Российские банки и Госуслуги:** в режиме по умолчанию (`Всё, кроме российских сайтов`) они идут напрямую, а YouTube, Instagram, Discord и ChatGPT — через VPN.

[Получить бесплатный тест SyncVPN →](https://t.me/SyncVPN_robot?start=s_router__m_docs)
