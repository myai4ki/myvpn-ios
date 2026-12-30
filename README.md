# MyVPN (iOS · Xray-core)

VPN/прокси-клиент для iPhone/iPad (iOS 16+) на **SwiftUI + NetworkExtension**, вдохновлённый архитектурой и визуальным стилем [Chumpy](https://github.com/ChumpyXray/Chumpy) (MIT).

Ядро: полный **Xray-core** через [`wanliyunyan/LibXray`](https://github.com/wanliyunyan/LibXray) (API v3, `26.12.22`) + [`Tun2SocksKit`](https://github.com/EbrahimTahernejad/Tun2SocksKit) (`HevSocks5Tunnel`, `5.20.0`).

---

## Возможности

- **Все основные протоколы**: VLESS (TLS / REALITY / WS / gRPC / XHTTP / HTTPUpgrade / mKCP), VMess (JSON и URI), Trojan, Shadowsocks (SIP002 + legacy + obfs-http), Hysteria2 (salamander + port hopping), WireGuard (URI и `.conf`), SOCKS5, HTTP/HTTPS, а также балансировщики из raw JSON-конфигов.
- **Подписки**:
  - Поддержка заголовков и `#комментариев` в теле: `profile-title`, `content-disposition`, `subscription-userinfo`, `profile-update-interval`, `profile-logo`, `profile-web-page-url`, `support-url`, `announce`, `routing` (GeoIP/GeoSite URL).
  - Совместимость с панелями **Happ** и **INCY** (User-Agent, `x-hwid`, `x-device-*`, генерация и хранение стабильного ID/HWID).
  - Поддержка вложенных подписок и диплинков `<url-scheme>://add/https://...` (а также `chumpy://add/...`).
- **Импорт**: вставка из буфера, ручной ввод, нативный **QR-сканер** (камера), импорт файла (`.txt`, `.json`, `.conf`).
- **Маршрутизация**:
  - Весь трафик (VPN), Правила подписки, региональные пресеты (`RU`, `CN`, `IR`, `TR`, `ID`, `AF`, `BR`).
  - **Своя маршрутизация** с редактируемыми списками (`Блокировать` / `Напрямую` / `Через прокси`) и изменением порядка стадий.
  - Обход LAN (`excludedRoutes`), блокировка QUIC (UDP 443).
  - Встроенная загрузка `geoip.dat` и `geosite.dat` в общий App Group контейнер.
- **Мониторинг и пинг**:
  - Реальный замер задержки через `LibXray` (`pingBatch`) — по одному серверу и пакетно (pull-to-refresh).
  - Живой таймер сессии, текущая скорость ↑/↓, Exit IP (скрывается по тапу).
  - График трафика по дням на **Swift Charts**.
- **Интерфейс в стиле Chumpy**:
  - Плавающая нижняя панель-пилюля (4 вкладки: Главная, Серверы, Статистика, Настройки).
  - Кнопка подключения-орб с пульсирующей анимацией и тактильным откликом.
  - Темы: Системная, Светлая, Тёмная, **AMOLED** (чисто чёрная).
  - 8 акцентных цветов (по умолчанию фирменный небесно-голубой `#6FACED`).
  - Компактный список, скрытие адресов, закрепление и скрытие серверов.

---

## Быстрый ребрендинг

Все идентификаторы вынесены в **один файл** — [`Config.xcconfig`](Config.xcconfig):

```ini
APP_DISPLAY_NAME = MyVPN
APP_BUNDLE_ID = com.example.myvpn
TUNNEL_BUNDLE_ID = com.example.myvpn.tunnel
APP_GROUP_ID = group.com.example.myvpn
APP_URL_SCHEME = myvpn
DEVELOPMENT_TEAM =
```

1. Поменяйте имя, Bundle ID, App Group и URL-схему в `Config.xcconfig`.
2. Замените иконку `App/Assets.xcassets/AppIcon.appiconset/AppIcon.png` (1024×1024 PNG без прозрачности).

---

## Сборка `.ipa` без Mac (через GitHub Actions)

1. Создайте репозиторий на GitHub и запушьте эту папку.
2. Откройте вкладку **Actions** → **Build iOS IPA** → **Run workflow**.
   - При желании можно сразу передать `app_name`, `bundle_id` и `url_scheme` прямо при запуске workflow.
3. Дождитесь завершения сборки (обычно 5–10 минут на `macos-15`).
4. Скачайте артефакт **`MyVPN-unsigned-ipa`** (`MyVPN-unsigned.ipa`).

### Установка на iPhone

> **Важно про Network Extension на iOS:**  
> Для запуска системного VPN-туннеля (`PacketTunnel`) приложению требуются права **Network Extensions (`packet-tunnel-provider`)** и **App Groups**, прописанные в Provisioning Profile.
> - **TrollStore** (если поддерживается вашей версией iOS) — ставит неподписанный `.ipa` напрямую со всеми entitlements.
> - **Сертификат разработчика (платный Apple Developer / p12 + mobileprovision)** — подпишите `.ipa` через Feather / ESign / Sideloadly / zsign с включёнными Network Extension + App Groups.
> - **Бесплатный Apple ID** (AltStore / SideStore / бесплатный Xcode) — Apple **не выдаёт** entitlement `packet-tunnel-provider` на бесплатных аккаунтах, поэтому само приложение установится, но старт VPN-туннеля будет блокироваться iOS.

---

## Сборка на Mac в Xcode

```bash
brew install xcodegen
xcodegen generate
open MyVPN.xcodeproj
```

Укажите ваш **Team** (Signing & Capabilities) и убедитесь, что `APP_BUNDLE_ID`, `TUNNEL_BUNDLE_ID` и `APP_GROUP_ID` зарегистрированы в Apple Developer Portal с включёнными возможностями **Network Extensions** и **App Groups** для обоих таргетов (`VPNApp` и `PacketTunnel`).

> Тестировать `PacketTunnel` необходимо на **физическом iPhone** — iOS Simulator не запускает сетевой туннель.

---

## Структура проекта

```text
VPNClientiOS/
├── Config.xcconfig                  # Единый файл ребрендинга и signing-настроек
├── project.yml                      # Конфигурация XcodeGen
├── .github/workflows/build-ios.yml  # CI-сборка неподписанного .ipa на macos-15
├── Shared/                          # Общий код (VPNApp + PacketTunnel)
│   ├── AppBrand.swift               # Читает брендинг и пути App Group
│   ├── Models.swift                 # Профили, подписки, настройки, маршруты
│   ├── LinkParsers.swift            # Парсеры vless/vmess/trojan/ss/hy2/wg/socks/http
│   ├── SubscriptionHeaders.swift    # Заголовки подписок + Happ/INCY spoof
│   ├── SubscriptionParser.swift     # Base64, raw Xray JSON, балансировщики, .conf
│   ├── XrayConfigBuilder.swift      # Сборка JSON-конфига Xray + правила маршрутизации
│   └── LibXrayRuntime.swift         # Типизированная обёртка LibXrayInvoke (API v3)
├── PacketTunnel/                    # Network Extension таргет
│   ├── PacketTunnelProvider.swift   # Мост NEPacketTunnelProvider ↔ Tun2SocksKit ↔ LibXray
│   ├── PacketTunnel.entitlements
│   └── Info.plist
└── App/                             # SwiftUI-приложение
    ├── VPNApp.swift
    ├── Services/
    │   ├── VPNManager.swift         # Управление туннелем, скорость, Exit IP
    │   └── DataStore.swift          # Хранилище, подписки, pingBatch, geo-базы
    ├── Views/
    │   ├── RootView.swift           # Тема, палитра, FloatingTabBar
    │   ├── HomeView.swift           # Орб-кнопка, статус, чипы, карточка сервера
    │   ├── ServersView.swift        # Подписки, поиск, сортировка, список серверов
    │   ├── StatsView.swift          # Swift Charts + сессионная/общая статистика
    │   ├── SettingsView.swift       # Темы, акценты, маршрутизация, geo, spoof
    │   ├── AddConfigSheet.swift     # Вставка, QR-сканер, импорт файла
    │   └── QRScannerView.swift      # Нативный сканер на AVFoundation
    └── Assets.xcassets/
```

---

## Благодарности

- [Chumpy](https://github.com/ChumpyXray/Chumpy) (MIT) — архитектура парсеров, подписок, маршрутизации и визуальная концепция.
- [Xray-core](https://github.com/XTLS/Xray-core) / [libXray](https://github.com/XTLS/libXray) / [wanliyunyan/LibXray](https://github.com/wanliyunyan/LibXray).
- [Tun2SocksKit](https://github.com/EbrahimTahernejad/Tun2SocksKit) / [hev-socks5-tunnel](https://github.com/heiher/hev-socks5-tunnel).
