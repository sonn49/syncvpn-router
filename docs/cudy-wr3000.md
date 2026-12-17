# VPN и YouTube на Cudy WR3000 / WR3000H / TR3000 / WR1300 (OpenWrt)

Линейка **Cudy** (WR3000, WR3000H, WR3000S, TR3000, M3000, WR1300) популярна тем, что производитель официально разрешает установку **OpenWrt** прямо из веб-интерфейса роутера (через промежуточный образ Cudy → OpenWrt).

## Установка за 2 минуты

1. После перехода на OpenWrt подключитесь по SSH:
   ```sh
   ssh root@192.168.1.1
   ```
2. Выполните установку:
   ```sh
   wget -qO /tmp/syncvpn.sh https://syncvpn.net/dl/router/syncvpn.sh && sh /tmp/syncvpn.sh install 'ВАША_ССЫЛКА_ИЛИ_КЛЮЧ'
   ```
3. Откройте **LuCI (`http://192.168.1.1`) → Службы → SyncVPN**.

## Особенности моделей Cudy

- **Cudy WR3000 / WR3000H / TR3000 (256–512 МБ RAM, MT7981B):** работают в полном режиме (`full`), тянут Hysteria2 и VLESS Reality на высоких скоростях. Если в LuCI включён **Flow Offloading**, отключите его в *Сеть → Межсетевой экран*.
- **Cudy WR1300 (128 МБ RAM, 16 МБ Flash):** модуль автоматически включит лёгкий режим (`lite` + `squashfs` + `zram`).
- **Гостевой Wi-Fi / второй VLAN:** если нужно проксировать несколько интерфейсов сразу:
  ```sh
  syncvpn lan br-lan br-guest
  ```

## Проверка работы

```sh
syncvpn doctor
```

[Получить бесплатный тест SyncVPN →](https://t.me/SyncVPN_robot?start=s_router__m_docs)
