# Apex TruCare III pump driver for iOS loops (work in progress)

This is the Apex pump driver of
[aaps-apex-driver](https://github.com/russoturisto2026-create/aaps-apex-driver) (version 4 for AAPS),
moved to Swift. The aim is a pump kit for [Trio](https://github.com/nightscout/Trio).

## State

**Not ready. Not tested on a pump. Not for use on a person.**

- Done: the core, a plain Swift package `ApexCore` with no Apple frameworks in it. It holds the
  protocol, the account of boluses and basal, the daily statistics, the pump clock, the
  reconciliation at the pump's heartbeat, the request and answer exchange and the commands.
  It builds, and its tests pass (see the Actions tab).
- Not done yet: the Bluetooth link (CoreBluetooth), the store on disk, the LoopKit `PumpManager`
  and its screens, the build inside Trio.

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

- Сделано: ядро, обычный Swift-пакет `ApexCore` без библиотек Apple. В нём протокол, учёт болюсов
  и базала, суточная статистика, часы помпы, сверка на пульсе помпы, обмен «запрос — ответ» и
  команды. Оно собирается, и его тесты проходят (см. вкладку Actions).
- Ещё не сделано: связь по Bluetooth (CoreBluetooth), хранилище на диске, `PumpManager` для LoopKit
  и его экраны, сборка внутри Trio.

Сторона приложения отделена протоколами в `Sources/ApexCore/Host`: связь (`ApexLink`), хранилище
(`ApexStore`), настройки, уведомления и история приложения.

Драйвер работает с помпами протокола 4.10–4.12 (прошивки 1.0.6.25–1.1.1.0). Описание протокола
помпы: [apex-trucare-III-protocol](https://github.com/russoturisto2026-create/apex-trucare-III-protocol).

## Как собрать

```
swift build
swift test
```

## Лицензия

GNU Affero General Public License, версия 3: см. [LICENSE](LICENSE).

## Отказ от ответственности

См. [DISCLAIMER.md](DISCLAIMER.md).
