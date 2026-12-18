<p align="center">
  <img src="assets/github-banner.jpg" alt="SyncVPN Router — Universal Xray Router Gateway & Web UI" width="100%">
</p>

<h1 align="center">SyncVPN Router</h1>

<p align="center">
  <b>Универсальный прозрачный VPN-шлюз на ядре Xray с красивой веб-панелью для домашних роутеров</b><br>
  OpenWrt · Keenetic / Netcraze · Asuswrt-Merlin · MikroTik RouterOS 7 · Padavan · Linux
</p>

<p align="center">
  <a href="https://t.me/SyncVPN_robot?start=s_router__m_github"><img src="https://img.shields.io/badge/SyncVPN-3_дня_бесплатно-e85d35?style=for-the-badge&logo=telegram&logoColor=white" alt="Попробовать SyncVPN 3 дня бесплатно"></a>
  <a href="https://t.me/SyncVPN_robot?startapp=go_partner"><img src="https://img.shields.io/badge/Мастерам_Авито-30%25_RevShare-16a34a?style=for-the-badge" alt="Партнёрка для мастеров"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-3b82f6?style=for-the-badge" alt="MIT License"></a>
  <a href="https://github.com/sonn49/syncvpn-router/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/sonn49/syncvpn-router/ci.yml?style=for-the-badge&label=CI" alt="CI Status"></a>
  <img src="https://img.shields.io/badge/Xray--core-26.10.31-6366f1?style=for-the-badge" alt="Xray-core 26.10.31">
</p>

<p align="center">
  <a href="#быстрая-установка">Быстрая установка</a> ·
  <a href="#скриншоты-веб-панели">Скриншоты</a> ·
  <a href="#поддерживаемые-роутеры">Роутеры и гайды</a> ·
  <a href="#свой-ключ-vs-подписка-syncvpn">SyncVPN vs свой ключ</a> ·
  <a href="docs/masters-avito.md">Мастерам и продавцам (Авито)</a> ·
  <a href="https://t.me/SyncVPN_NEWS">Новости</a>
</p>

---

## Зачем нужен SyncVPN Router

Настройка Xray на роутере обычно превращается в квест: разные правила для `fw4`/`fw3`, отсутствие `TPROXY` на части прошивок, утечки DNS/IPv6, зависания из-за аппаратного ускорения (`Flow Offloading`, Broadcom `Flow Cache`, MikroTik `FastTrack`), нехватка RAM на роутерах со 128 МБ и отсутствие нормального интерфейса для семьи.

**SyncVPN Router** закрывает всё это одной командой:

- **Целевые платформы** OpenWrt (`fw4` и `fw3`), Keenetic / Netcraze (с XKeen или полностью автономно, включая KeeneticOS 5.2+), Asuswrt-Merlin, MikroTik RouterOS 7+, Padavan, GL.iNet и Linux-шлюзы.
- **Открытый и универсальный:** поддерживает ключи и подписки — `vless://` (Reality, XHTTP, WS, gRPC), `hysteria2://`/`hy2://`, `trojan://`, `ss://`, `vmess://`, стандартные base64-подписки и нативная подписка SyncVPN.
- **Проверки при установке и работе**
  - сам определяет `nftables` (`fw4`) или `iptables` (`fw3`).
  - проверяет модули ядра вживую и при отсутствии `TPROXY` сам переходит в совместимый режим `REDIRECT` (TCP + DNS + отключение QUIC UDP/443).
  - предупреждает о конфликтующих ускорителях (`Flow Offloading`, `bridger`, `ECM`, Broadcom `Flow Cache`).
  - проверяет время, настраивает фильтрацию внешнего IPv6 и порта 853 на шлюзах с собственным перехватом
  - при 128 МБ выбирает `lite`. На OpenWrt использование squashfs и zram зависит от места и пакетов.
  - встроенный сторож (`watchdog`) каждые 5 минут следит за туннелем и сам переводит на «Автовыбор», если выбранный сервер упал.
  - команда `syncvpn doctor` (и кнопка «Диагностика» в веб-панели) проверяет состояние ядра, перехват и доступ в интернет. Сетевые проверки могут занимать десятки секунд.

> **Нужен стабильный VPN без возни с арендой и настройкой серверов?**
> [Пробный доступ в Telegram](https://t.me/SyncVPN_robot?start=s_router__m_github) на 3 дня для новых пользователей при доступности предложения. Проверьте стоимость и условия продления перед подтверждением. Стандартный тариф на 360 дней за 2 160 ₽ соответствует 180 ₽ за 30 дней. Актуальные условия указаны в кабинете.

---

## Скриншоты веб-панели

Единый интерфейс со светлой и тёмной темой — доступен в **LuCI → Службы → SyncVPN** (OpenWrt) и по адресу **`http://<IP_роутера>:8710`** (Keenetic, ASUS, MikroTik, Padavan, Linux).

<table>
  <tr>
    <td width="50%">
      <b>Главная · Серверы и Автовыбор (тёмная тема)</b><br><br>
      <img src="assets/ui-servers-dark.png" alt="Веб-панель SyncVPN Router — Серверы и Автовыбор">
    </td>
    <td width="50%">
      <b>Самодиагностика и смена темы</b><br><br>
      <img src="assets/ui-doctor-dark.png" alt="Веб-панель SyncVPN Router — Диагностика и настройки">
    </td>
  </tr>
  <tr>
    <td colspan="2" align="center">
      <b>Экран быстрого старта (светлая тема · удобно при преднастройке роутеров <code>--no-key</code>)</b><br><br>
      <img src="assets/ui-onboarding-light.png" alt="Веб-панель SyncVPN Router — Быстрое подключение ключа" width="75%">
    </td>
  </tr>
</table>

---

## Поддерживаемые роутеры

| Платформа | Популярные модели | Перехват трафика | Веб-панель | Пошаговый гайд |
|---|---|---|---|---|
| **OpenWrt 22.03 – 25.x** (`fw4`) | Xiaomi AX3000T / AX6000, Cudy WR3000 / TR3000, TP-Link AX23 / C6, Netis NX31, ImmortalWrt | `nft` TPROXY → авто-откат `REDIRECT` | LuCI «Службы → SyncVPN» | [Xiaomi](docs/xiaomi-ax3000t.md) · [Cudy](docs/cudy-wr3000.md) · [TP-Link](docs/tp-link.md) |
| **OpenWrt 19.07 – 21.02 / GL.iNet 4.x** (`fw3`) | GL.iNet Beryl AX (MT3000), Flint 2 (MT6000), Slate AX, старые сборки OpenWrt | `ipt` TPROXY → авто-откат `REDIRECT` | LuCI или `:8710` | [GL.iNet](docs/glinet.md) |
| **Keenetic / Netcraze** (Entware) | Giga, Ultra, Hopper, Sprinter, Viva, Peak, Extra (128 МБ), KeeneticOS 4.x – 5.2+ | Автономно или поверх XKeen | `http://<роутер>:8710` | [Keenetic / Netcraze](docs/keenetic.md) |
| **Asuswrt-Merlin** (Entware) | ASUS RT-AX58U, RT-AX86U, RT-AX88U, TUF-AX3000, RT-AC86U | `ipt` TPROXY → авто-откат `REDIRECT` | `http://<роутер>:8710` | [Asuswrt-Merlin](docs/asuswrt-merlin.md) |
| **MikroTik RouterOS 7+** | hAP ax2 / ax3 / ac3, RB5009, L009, Chateau, CHR | Контейнер (`xray` + `hev-socks5-tunnel`) + `.rsc` | `http://<роутер>:8710` | [MikroTik](docs/mikrotik.md) |
| **Padavan / Linux-шлюз** | Xiaomi 3G / ASUS N56U (Padavan), Raspberry Pi, Orange Pi, Armbian, Debian/Ubuntu/Alpine | `nft` / `ipt` TPROXY или `REDIRECT` | `http://<роутер>:8710` | Ниже |

---

## Быстрая установка

Перед установкой сохраните настройки и обеспечьте локальный доступ к роутеру. На OpenWrt первая активация останавливает конфликтующие прокси. Отдельная панель на порту 8710 работает по HTTP без пароля. Разрешайте доступ только с доверенных устройств, закройте порт для WAN и гостевых сетей. Не передавайте ключ мастеру и не прикладывайте его к отчётам.

### 1. OpenWrt (Xiaomi, Cudy, GL.iNet, TP-Link, ImmortalWrt)

Подключитесь к роутеру по SSH (`ssh root@192.168.1.1`) и выполните:

```sh
wget -qO /tmp/syncvpn.sh https://syncvpn.net/dl/router/syncvpn.sh && sh /tmp/syncvpn.sh install 'ВАША_ССЫЛКА_ИЛИ_КЛЮЧ'
```

### 2. Keenetic / Netcraze, Asuswrt-Merlin, Padavan (Entware)

```sh
opkg update; opkg install curl && curl -fsSLo /tmp/syncvpn.sh https://syncvpn.net/dl/router/syncvpn.sh && sh /tmp/syncvpn.sh install 'ВАША_ССЫЛКА_ИЛИ_КЛЮЧ'
```

### 3. Установка без ключа (удобно для настройки через браузер или продажи роутеров)

```sh
wget -qO /tmp/syncvpn.sh https://syncvpn.net/dl/router/syncvpn.sh && sh /tmp/syncvpn.sh install --no-key
```

Откройте `http://192.168.1.1` → **Службы → SyncVPN** (OpenWrt) или **`http://<IP_роутера>:8710`** — вставьте поддерживаемый ключ или перейдите в Telegram за тестом. Если LuCI отсутствует, используйте порт 8710. Для Entware замените аргумент с ключом в команде выше на `--no-key`.

### 4. MikroTik RouterOS 7+

[Инструкция для MikroTik](docs/mikrotik.md). Предварительная сборка для ARM64, ARMv7 и amd64 требует пакета container и архива на диске. Перед включением клиентов вручную проверьте FastTrack, IPv6 и внешний адрес.

---

## Возможности

- **3 режима маршрутизации:**
  - `all` — всё через VPN, российские сайты напрямую (банки, Госуслуги, маркетплейсы, локальные сервисы без задержек).
  - `full` — через VPN идёт и российский трафик. Остаются локальные исключения, личные правила и правила протоколов из подписки.
  - `list` — через VPN только заблокированные сервисы + Telegram + ваш список доменов.
- **Гибкие правила в 1 клик:** «Всегда через VPN», «Всегда напрямую», «Блокировать», «Через конкретный сервер» (например, ChatGPT/Claude через США, а YouTube через Финляндию).
- **Выбор устройств:** по MAC, IP или IPv4-подсети (режим «Все, кроме…» или «Только выбранные» — например, только Smart TV и PlayStation).
- **Живой журнал и метрики:** график скорости в реальном времени, пинг серверов по реальному соединению, журнал подключений в RAM (без износа флеш-памяти роутера).
- **Несколько LAN-сетей:** поддержка гостевых Wi-Fi и VLAN (`syncvpn lan br-lan br-guest`).
- **Диагностика `syncvpn doctor`:** в один клик проверяет платформу, память, NTP, модули ядра, offload/ускорение, cron, перехват и доступность сети. Для проверки выходного IP выполните `syncvpn check`.

---

## Границы перехвата

- TPROXY обрабатывает TCP и UDP. REDIRECT перехватывает TCP и DNS, блокирует внешний UDP/443. Остальной UDP может идти напрямую. Приложения без перехода с QUIC на TCP могут перестать работать.
- В собственном перехвате модуля внешний IPv6 блокируется для выбранных устройств. Для точного выбора используйте MAC. В режиме `only` присутствие IPv4 или CIDR приводит к блокировке внешнего IPv6 всей указанной LAN. В режиме `all` исключение IPv4 не освобождает от блокировки IPv6. Политики XKeen и RouterOS настраиваются отдельно.
- Шифрованный DNS внутри приложений и запросы к локальному резолверу могут следовать другим правилам. Диагностика роутера не проверяет DNS и IPv6 каждого клиента. При остановке ядра возможен прямой выход в интернет.
- Для gRPC нужен полный Xray. Параметр `insecure` без проверяемого сертификата не поддерживается, для закрепления сертификата используйте `pcs` с правильным SHA-256. Подписку с неподдерживаемой настройкой модуль отклонит целиком.
- На Linux проверьте `syncvpn lan` и задайте интерфейс клиентской сети явно при нескольких мостах. Порты и маршруты сверяйте после перезагрузки. Перед обновлением модуля скачайте резервную копию настроек.

## Свой ключ и подписка SyncVPN

Модуль полностью открыт под лицензией MIT и работает с любыми совместимыми ключами (`vless://`, `hy2://`, `trojan://`, `ss://`, `vmess://` и base64-подписками). При использовании подписки **SyncVPN** автоматически раскрываются серверные возможности:

| Функция | Сторонний ключ / подписка | Подписка SyncVPN |
|---|---|---|
| Веб-панель, правила, устройства, журнал, `doctor` | Да | Да |
| Протоколы VLESS Reality / Hysteria2 / Trojan / SS | Зависит от вашего сервера | Зависит от состава подписки |
| Серверный «Автовыбор» с балансировкой и резервом | Выбор по задержке | Полный, с автопереключением |
| Оптимизированный Hysteria2 под сложные сети | Не гарантировано | Да, из коробки |
| Резервные каналы для роутеров с SIM-картой («Обход LTE») | Нет | Да |
| Умная маршрутизация сервисов (YouTube без рекламы и др.) | Ручная настройка | Из коробки |
| Срок подписки, трафик и продление прямо в панели роутера | Зависит от заголовков | Да |

> Доступность серверов, протоколов и правил зависит от подписки и прошивки.
>
> **[Забрать 3 дня бесплатно в @SyncVPN_robot →](https://t.me/SyncVPN_robot?start=s_router__m_github)** · **[Сайт syncvpn.net →](https://syncvpn.net/)**

---

## Для мастеров настройки и продавцов роутеров (Авито / Ozon / WB)

Настраиваете роутеры и Smart TV клиентам или продаёте уже прошитые Xiaomi / Cudy / Keenetic?

- Модуль можно предустановить без доступа к ключу клиента.
- **Режим `--no-key --ref ВАШ_СЛАГ`** — ставите модуль заранее без ключа, а ваша партнёрская ссылка (`https://syncvpn.net/p/ВАШ_СЛАГ`) автоматически вшивается в кнопку «Получить бесплатный тест SyncVPN» прямо в веб-панели роутера.
- При одобренной модели RevShare стандартная ставка для мастеров составляет 30% от учитываемых оплат новых привлечённых клиентов. Ставку и условия проверяйте в кабинете.
- Перед сдачей заказа проверьте `syncvpn doctor` и подключение с устройства клиента.

👉 **[Подробный гайд для мастеров и продавцов](docs/masters-avito.md)** · **[Открыть партнёрский кабинет →](https://t.me/SyncVPN_robot?startapp=go_partner)** · **[Онлайн-генератор команд](https://sonn49.github.io/syncvpn-router/tools/master-cmd.html)**

---

## Команды CLI

```sh
syncvpn status | doctor | check | update | restart | on | off | uninstall
syncvpn server [auto | '<имя>']         # Автовыбор или конкретный сервер
syncvpn servers | ping [srv-N | auto]   # список серверов и пинг
syncvpn key '<ссылка или ключ>'         # смена подписки/ключа
syncvpn mode all | full | list          # режим маршрутизации
syncvpn direct | proxy | block add|del <сайт|IP>
syncvpn via add|del <сайт> '<сервер>'   # сайт через конкретный сервер
syncvpn devices all | only              # режим выбора устройств
syncvpn skip | only add|del <IP|MAC|CIDR>
syncvpn lan [br-lan br-guest]           # LAN-интерфейсы для перехвата
syncvpn edition [auto | full | lite]    # режим ядра по памяти
syncvpn journal on | off | show         # журнал соединений в RAM
```

---

## Сборка и тестирование из исходников

Исходный код разбит на 12 POSIX-модулей в [`src/`](src/) и собирается в единый скрипт `syncvpn.sh`:

```sh
python3 build.py                        # собрать syncvpn.sh из src/*.sh
python3 build.py --check                # проверить, что syncvpn.sh актуален
python3 build.py --ui /tmp/ui           # локально собрать HTML/LuCI веб-панели
node --test tests/devices.test.js       # тесты UI, валидаторов, MikroTik и POSIX-гвардов
sh tests/regression.sh                  # регрессия логики роутера (Linux/BusyBox + jq)
XRAY_BIN=/path/to/xray sh tests/xray-config.sh  # проверка конфигов без сетевого доступа
# На отдельном тестовом Linux с nftables, iptables, iproute2 и unshare
sudo sh tests/firewall.sh               # выделяет временное сетевое пространство имён
```

---

## Поддержка и ссылки

- **Telegram-бот (3 дня бесплатно):** [@SyncVPN_robot](https://t.me/SyncVPN_robot?start=s_router__m_github)
- **Официальный сайт:** [syncvpn.net](https://syncvpn.net/)
- **Партнёрский кабинет (для мастеров и блогеров):** [Открыть в Telegram](https://t.me/SyncVPN_robot?startapp=go_partner) · [В браузере](https://syncvpn.net/cabinet/partner)
- **Новости и обновления:** [@SyncVPN_NEWS](https://t.me/SyncVPN_NEWS)
- **Поддержка:** [@syncvpn_support](https://t.me/syncvpn_support)
- **Вопросы и баги по роутерам:** открывайте [Issues](../../issues) — укажите модель роутера, прошивку и вывод `syncvpn doctor`.

---

## Лицензия

[MIT](LICENSE)
