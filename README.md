# Apex TruCare III pump driver for iOS loops (work in progress)

This is the Apex pump driver of
[aaps-apex-driver](https://github.com/russoturisto2026-create/aaps-apex-driver) (version 4 for AAPS),
moved to Swift. The aim is a pump kit for [Trio](https://github.com/nightscout/Trio).

## State

**Not ready. Not tested on a pump. Not for use on a person.**

- Done and tested: the core, a plain Swift package `ApexCore` with no Apple frameworks in it. It
  holds the protocol, the account of boluses and basal, the daily statistics, the pump clock, the
  reconciliation at the pump's heartbeat, the request and answer exchange and the commands.
  It builds, and its tests pass (see the Actions tab).
- Written, builds, not tried on a pump: the Bluetooth link on CoreBluetooth, `ApexBluetooth`.
- Written, not tried: the Trio side in `ApexKit/` and `ApexKitUI/` (the LoopKit `PumpManager`,
  the store on disk, the pairing screen and the pump screen). It is built by `ApexKit.xcodeproj`
  as the `ApexKit` framework; `ApexKitPlugin` packages it for the Loop plugin loader. The
  `ApexKit` and `ApexKitPlugin` targets are built from Trio's workspace, because they need LoopKit.
- Not done yet: tests on a pump.

The app's side is behind protocols in `Sources/ApexCore/Host`: the link (`ApexLink`), the store
(`ApexStore`), the settings, the alerts and the host's history.

The driver works with pumps of protocol 4.10 to 4.12 (firmware 1.0.6.25 to 1.1.1.0). The pump
protocol is described at
[apex-trucare-III-protocol](https://github.com/russoturisto2026-create/apex-trucare-III-protocol).

## How to build

```
swift build
swift test
```

The core framework and its tests also build from the checked-in Xcode project:

```bash
xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' test
```

## License

GNU Affero General Public License, version 3: see [LICENSE](LICENSE).

## Disclaimer

See [DISCLAIMER.md](DISCLAIMER.md).

---

# Драйвер помпы Apex TruCare III для петель на iOS (работа не закончена)

Это драйвер помпы Apex из
[aaps-apex-driver](https://github.com/russoturisto2026-create/aaps-apex-driver) (версия 4 для AAPS),
перенесённый на Swift. Цель — набор помпы для [Trio](https://github.com/nightscout/Trio).

## Состояние

**Не готов. Не проверен на помпе. Не для использования на человеке.**

- Сделано и проверено тестами: ядро, обычный Swift-пакет `ApexCore` без библиотек Apple. В нём
  протокол, учёт болюсов и базала, суточная статистика, часы помпы, сверка на пульсе помпы, обмен
  «запрос — ответ» и команды. Оно собирается, и его тесты проходят (см. вкладку Actions).
- Написано, собирается, на помпе не проверено: связь по Bluetooth на CoreBluetooth, `ApexBluetooth`.
- Написано, не проверено: сторона Trio в `ApexKit/` и `ApexKitUI/` (`PumpManager` для LoopKit,
  хранилище на диске, экран подключения и экран помпы). Собирается проектом `ApexKit.xcodeproj`
  как фреймворк `ApexKit`; `ApexKitPlugin` упаковывает его для загрузчика плагинов Loop. Цели
  `ApexKit` и `ApexKitPlugin` собираются из workspace Trio, потому что им нужен LoopKit.
- Ещё не сделано: проверка на помпе.

Сторона приложения отделена протоколами в `Sources/ApexCore/Host`: связь (`ApexLink`), хранилище
(`ApexStore`), настройки, уведомления и история приложения.

Драйвер работает с помпами протокола 4.10–4.12 (прошивки 1.0.6.25–1.1.1.0). Описание протокола
помпы: [apex-trucare-III-protocol](https://github.com/russoturisto2026-create/apex-trucare-III-protocol).

## Как собрать

```
swift build
swift test
```

Основной фреймворк и его тесты также собираются из проекта Xcode, лежащего в репозитории:

```bash
xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' test
```

## Лицензия

GNU Affero General Public License, версия 3: см. [LICENSE](LICENSE).

## Отказ от ответственности

См. [DISCLAIMER.md](DISCLAIMER.md).
