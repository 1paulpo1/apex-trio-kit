# Сессия 14.12.2026: разбор недельных логов Trio, фиксы ApexKit, баг окклюзии

Дата сессии: 2026-12-14. Ветка: ApexKit `feat/dec14-fixes` (база `dev@32b911c`).
Логи: `Trio Logs 2026-12-14 1530` (окно 07.12 15:31 – 14.12 15:30 +03:00, 200 057 строк)
и `Trio Logs 2026-12-14 1708` (экспорт в 17:08 того же дня, инцидент окклюзии ~17:00).
Протокол помпы: локальный клон `apex-trucare-III-protocol` (`PROTOCOL_EN.md`, `OBJECTS_EN.md`).

## 1. Как разбирался недельный лог

Сегментация — по маркерам `Trio started:` в логе (17 запусков), 4 сборки:

| Окно (+03:00) | Trio | ApexKit | `Pump status:` строк* |
|---|---|---|---:|
| 07.12 15:31 – 09.12 17:41 | `.110`, commit `7a3cfce` | `90d956f` | 685 |
| 09.12 17:41 – 13.12 19:00 | `.110`, commit `7a3cfce` | `aa87ff6` | 1057 |
| 13.12 19:00–23:26 | `.109` bench `4a63019` | `e7b25bf` | 14 |
| 13.12 23:26 – 14.12 15:30 | `.133`, commit `5aad2dd` | `27bdcf0` | 205 |

\* Определённая в доке метрика прокси-циклов: строки `Trio [Pump] Pump status:` по сборке.

### Находки по сборкам (сверено с `Docs/2026-12-09-seven-day-log-observations.md`)

- **Rate-table warnings** (`Temp basal X U/h is not on the pump's rate table`, генерирует
  Trio `APSManager.performBasal`): `90d956f` — 51, из них **29 ложных** (на точном шаге помпы
  0.025 U/h: 0.6×4, 0.3×3, 0.7×3, 0.725×3, … — артефакт умножения на 0.025 в `onStep`), 22 честно вне шага;
  `aa87ff6` — 60 (0 ложных); `27bdcf0` — 17 (0 ложных). Фикс `aa87ff6` (деление на 40 вместо умножения
  на 0.025) подтверждён в поле. Остальные warning — честные «вне шага» (сотые vs шаг 0.025),
  драйвер округляет при отправке; доставка не страдала (enacted 123/128; 5 исключений — попытки
  во время блокировки 03:28–03:33).
- **`no answer to read 0x00`** (чтение Status V1): 45/36/2/8 инцидентов по сборкам, всего 91;
  каждый — пара строк (`no answer…` + `asked again, 2 of 3`), восстановление ≤10 мин, команд не терялось;
  87/91 на секунде `:09`. Не исправлено ни в одной сборке; классифицировано как monitor-only.
- **Ложный short-bolus 07.12 20:03** (`90d956f`): completion frame потерян, сообщение «delivered 0.075 of 0.2»
  при фактически доставленных 0.2 U (finalized 20:05:11). Фикс `274e24f` входит только в `27bdcf0`
  (не в `aa87ff6` — потомок); в окне после него триггера не было.
- **Heartbeat overdue 273 s 07.12 22:49** (`90d956f`): помпа в refill mode, watchdog восстановил период за 128 мс;
  Reservoir 95.95 → 306.0 U. Отказ болюса 0x12 07.12 22:57 — controlled refill-тест, обработан корректно.
- **Одно-heartbeat кластеры линка** (все восстановились к следующему heartbeat, без потери доставки):
  08.12 12:32 daily statistics 9/10 + retries not sent; 11.12 10:00 link lost на Status V1 read;
  11.12 12:16 control `0x33` not sent ×2; 11.12 17:58 no answer to control `0x33` + heartbeat off-grid
  11.12 18:03 (`minute 3, not on the grid of 5 min; miss 1 of 2`); 12.12 19:35 bolus history 6/10 missing +
  unsolicited answer «another client is on this link». Suspend/resume: по 2 цикла на сборку, все ручные.
  `pump_down`/`oursNoRecord`: 0 за всё окно.

### Ночной инцидент 14.12 на `27bdcf0` (03:25–03:37)

- 01:01 операторская смена BT-пароля (`pumpSettings` «new Bluetooth password»), Pump removed 01:01:42 →
  set 01:02:18 → whole journal из 128 записей принят 01:02:41. Лупы с 01:03.
- 02:41:08 линк лёг на записи heartbeat period (`0x33`); с 02:44:12 по 03:20:12 (36 мин) помпа отвечает
  «bolus journal is empty» (×7, `emptyTooSoon` hold 5 ч — отложить, команды не блокируются;
  TBR и SMB в 03:23 проходили). Причина по логу не установлена: оператор сообщил о вмешательстве
  в батарею/питание в окне 02:41–03:00; устойчивое чтение батареи 7% → 63% — в 03:00:10, внутри пустого окна.
- 03:25:15 / 03:30:18 / 03:34:52 / 03:35:20 — `CodeFault`: `the whole bolus journal, 128 records, does not lay
  over the cells and the pump held 128 records before`. Команды заблокированы: TBR failed ×4, bolus failed ×5,
  Loop failed ×4 (`the pump was not reconciled yet, no command goes before it`). Ранее назначенный
  TBR 0.48 U/h × 30 min с 03:23 на помпе продолжался.
- 03:35–03:36 операторский re-setup (Pump removed/set) → 03:36:38 whole settle → `journalMismatch`:
  bolus field дня 6.4 U, записи дают 0.175 U, **6.225 U без записи** → `accountOpen` до подтверждения.
  Подтверждения 03:37:21/22, доставка с 03:37:29 (Reservoir 160.825 → 160.525). TDD без задвоения
  (bolus 14.28 → 14.58 ровно на доставленный 0.3 U). Дальше до 15:30 — только benign `no answer 0x00`.
- Декод кадров дампа 03:25: latest-bolus запись 0 — 14.12 03:23:59, 0.175/0.175 U; записи 1–8 —
  12.12 16:28–17:03; запись 9 — spliced (штамп 14:57:59, asked 127×0.025=3.175 U, delivered 128×0.025=3.2 U);
  daily slot 0 — 14.12, bolus 6.4 U; слоты 1–9 — даты с месяцем `09`. Целые cells (положены 01:02 и 02:40:08)
  содержат записи 13–14.12, которых в ответе помпы нет в накладываемом порядке.
- Классификация: сработал ранее существовавший fail-safe (`WholeJournal.check`/`emptyTooSoon`/`CodeFault`
  не менялись между `90d956f`→`aa87ff6`→`27bdcf0`); первый триггер — не регрессия wave3 по коду.
  Цена дизайна: нет самовосстановления — нужен ручной re-setup + ack.

## 2. План, независимое ревью плана, rulings

Спека: `Docs/superpowers/specs/2026-12-14-apex-dec14-fixes-design.md`; план:
`Docs/superpowers/plans/2026-12-14-apex-dec14-fixes.md`. Независимый ревьюер перепроверил план
по оригинальному логу и воспроизвёл **4 блокера** v1 в scratch-копии:

1. Счётчик поломок внутри транзакции откатывался внешней транзакцией `Reconciliation.run`
   (`MemoryStore` snapshot semantics) — в проде не сохранялся никогда.
2. Forced settle перечитывал whole journal; тесты ставили один ответ в очередь — retry получал nil.
3. Ожидания тестов (rows 3/0.3 + mismatch) были неверны при филлер-записях «сегодня»:
   фактически rows 10, mismatch не рисовался (`WholeJournalDays` пропускает today при `oldestDay == today`).
4. Hex spliced-кадра в Task 1 был на байт короче (нет `0C`) — тест не мог пройти.

Rulings контроллера (спека старше плана): nil-settle не чистит счётчик; «judged» = журнал, оценённый
в этой попытке, кэш по serial; Task 4 (Trio) descoped решением пользователя (см. §5).

## 3. Что починили в ApexKit (точные сигнатуры и поля)

Ветка `feat/dec14-fixes`, коммиты поверх `32b911c`:

| Коммит | Содержание |
|---|---|
| `054c578` | docs: spec + plan |
| `b8d94a9` | docs: переработка Task 2 по независимому ревью |
| `b0084d0` | test: replay-фикстуры 03:25 |
| `f46775d` | fix(core): self-heal после 3 идентичных поломок |
| `297e127` | fix(core): judged = this attempt (fix round 1) |
| `9232615` | feat: APXT trace читаемо только по opt-in |
| `3289cce` | feat(ui): тоггл на экране помпы |
| `a3e8527` | docs: observations 09–14.12 + status.md |
| `2ff11f7` | test: wiring `tracePublic` |
| `31ba9ca` | docs: branch-tip цитаты «at/after `3289cce`» |

### Task 1 — replay-фикстуры (только тесты)

- `Tests/ApexCoreTests/Support/Fakes.swift:404`:
  `static func day(bolusRaw: Int, dayOfMonth: Int, index: Int, month: Int = 11, basalRaw: Int = 0, tbrRaw: Int = 0) -> ApexRead<ApexDailyRecord>`
  (`raw[13] = UInt8(month)`; существующие вызовы без параметра не изменились).
- Новые тесты: `ApexBolusRecordTests.testTheAnswerOf20261214Decode` (кадры newest/12.12/spliced — hex дословно
  из лога, включая исправленный spliced `AA 16 80 A3 21 09 1A 0C 0C 0E 39 3B 7F 00 80 00 00 00 00 00 59 9D`),
  `ApexDailyRecordTests.testTheAnswerOf20261214Decode` (slot0: bolus 6.4 U, день 2026-12-14;
  slot1: 19.825 U, день 2026-09-12),
  `BrokenRecordTests.testClosedDaysThatNoLongerMatchTheCopyAtTheStartAreBroken` (`brokenDay(..., closedToo: true)`
  → recordIndex `[1, 2, 3]`).

### Task 2 — self-heal CodeFault

- `BolusReconciliation.settle(_:_:days:offsetMs:nowMs:comparedAtMs:allDays:forceWhole:)` —
  добавлен параметр `forceWhole: Bool = false` (обратная совместимость вызывающих);
  приватный `settleRows(_:_:days:offsetMs:nowMs:comparedAtMs:allDays:forceWhole:)`.
- Константы (`Sources/ApexCore/Bolus/BolusReconciliation.swift:21-23`):
  `static let wholeBreakLimit = 3`, `static let breakHashKey = "bolusJournalBreakHash"`,
  `static let breakCountKey = "bolusJournalBreakCount"`.
- Кэш judged-whole: `private var judgedWhole: (serial: String, whole: ApexJournalAnswer<ApexBolusRecord>)?`
  под `NSLock`; ставится непосредственно перед `try table.check`, чистится после его возврата и на входе
  non-forced попытки; `judgedWholeJournal(for:) -> ApexJournalAnswer<ApexBolusRecord>?` возвращает nil при чужом serial.
- Хэш: `private func wholeBreakHash(_ whole: ApexJournalAnswer<ApexBolusRecord>) -> String` —
  FNV-1a 64 (`0xcbf2_9ce4_8422_2325`, prime `0x0000_0100_0000_01b3`) по `recordCount` (8 байт LE) и всем
  `entry.frame.raw`; daily statistics в хэш не входят.
- Хелперы: `func noteWholeBreak(serial: String) -> Int` (своя транзакция; 0 при отсутствии judged-whole
  или ошибке стора — forced никогда не срабатывает без сохранённого счёта),
  `func clearWholeBreaks(serial: String)` (ошибки логируются и проглатываются).
- `Reconciliation.run(_:_:offsetMs:withPeriod:)` (`Sources/ApexCore/Pulse/Reconciliation.swift:81-97`):
  catch `CodeFaultError` **вне** транзакции → `noteWholeBreak` → при `count >= wholeBreakLimit` лог
  `Apex: the bolus journal broke the reconciliation \(count) times with the same records: it is taken whole as new`
  → retry с `forceWhole: true` в новой транзакции, переиспользуя кэш (без перечитывания);
  `clearWholeBreaks` — только при `result.succeeded` в обоих путях; nil-settle счётчик не трогает.
- Тесты (`StartFaultsTests.WholeJournalTests`, 5 + 3 fix-round):
  `testTheForcedSettleReusesTheWholeJournalTheFailingAttemptRead` (queued whole ровно 1, `wholeReads == 1`),
  `testTheThirdIdenticalBreakThroughReconciliationSettles`,
  `testAChangedWholeJournalRestartsTheCount`,
  `testASuccessfulReconciliationClearsTheCount`,
  `testTheCountSurvivesFreshInstancesOverTheSameStore` (persisted `"2"` между инстансами),
  `testANilSettleDoesNotClearTheBreakCount`,
  `testASuccessfulWholeSettleLeavesNoJudgedWholeToNote`,
  `testTheForcedSettleWithNoJudgedWholeRunsTheCheck`.
  Филлер: `JournalBench.ten(minutesBeforeTwo: 900).prefix(7)` (вчера, вне 5-часового acting window).
- Хелперы бенча: `settleForced(_:dayRaw:nowMs:recordCount:)`, `noteBreak() -> Int`,
  `reconcile(_:dayRaw:)`, `reconcileFresh(_:dayRaw:)`.

### Task 3 — opt-in читаемый APXT trace

- Протокол (`Sources/ApexCore/Host/ApexLog.swift`): добавлено требование `func trace(_ message: String)`;
  default в extension: `func trace(_ message: String) { info(message) }` — существующие conformers
  (`NoLog`, `CollectingLog`, `TestLog`) не тронуты.
- `ApexTrace.event` (`Sources/ApexCore/Trace/ApexTrace.swift:81`): `log.info(body)` → `log.trace(body)`.
- Адаптер (`ApexKit/ApexPumpManagerState.swift`): `ApexManagerLog` — `var tracePublic = false` (:439) и

  ```swift
  func trace(_ message: String) {
      if tracePublic { system.notice("\(message, privacy: .public)") }
      else { system.info("\(message, privacy: .private)") }
      keep("I", message)
  }
  ```

  Ветки `debug/info/warn/error` не изменились (`.private`, `keep("D"/"I"/"W"/"E", …)`; warn/error — `onProblem`).
- Состояние: `ApexManagerState.tracePublicInLog: Bool = false` (:82), coding key `tracePublicInLog`,
  decode `try c.decodeIfPresent(Bool.self, forKey: .tracePublicInLog) ?? false` (:135),
  encode unconditional (:161), **без** bump `currentSchemaVersion`. Преференс трейса в ядре:
  `ApexPreferences.traceEnabled: Bool { get }` (`HostSeams.swift:47`), в адаптере — `state.traceEnabled` (default `true`).
- Проводка: `ApexKit/ApexPumpManager.swift:75` init-seed `log.tracePublic = settings.state.tracePublicInLog`
  и `:105` тот же присваиватель первым в `settings.onChange`.
- UI (`ApexKitUI/ApexPumpScreen.swift`): `@Published var tracePublicInLog: Bool` (:26), init из state (:48),
  `func setTracePublicInLog(_ value: Bool)` (:170) → `settings.update { $0.tracePublicInLog = value }`,
  `Toggle("Readable trace in exported log", isOn: Binding(get:set:))` (:796) в секции Heartbeat.
  Отклонение от литерального сниппета плана (`$model.tracePublicInLog`): binding без `settings.update`
  не персистил бы состояние — исправлено исполнителем и отмечено в коммите.
- Аудит Step 1: из `pump_changed` (`Sources/ApexCore/Manager/ApexManager.swift:448`) удалены поля
  `was`/`now` с серийником → `["reason": "serial_changed"]`; reservoir-поля оставлены по осознанной политике
  (уже есть в каждом экспорте строками Trio `[Pump] Reservoir …`); `sessionOpen` reasons — только фикс-токены
  (`start`, `command`, `pairing`, `watch`, `again`, `bluetooth on`); password-полей в трейсе нет.
- Тесты: `SmallRulesTests.testTraceEventsGoThroughTheTraceChannel` (spy: `trace` — 1, `info` — 0, тело содержит `APXT|`);
  `CollectingLog.trace` пишет `"I " + message` (совместимость `tracedEvents()`);
  `ApexManagerStateTests` — legacy JSON без ключа → `false`, round-trip `true`;
  fix-wave: `testManagerSeedsAndRefreshesLogTracePublicFromState` (production `ApexPumpManager(state:passwords:)`,
  init-seed + flip через `settings.update`).
- **Step-9 capture check НЕ выполнен** (нет устройства/harness в ворктри): гейт записан как pending operator
  в теле коммита `9232615` и в `Docs/status.md` Known issues. До мёрджа: включить тоггл (+ `traceEnabled`),
  один heartbeat, экспорт, `grep -c "APXT|"` > 0 и не `<private>`; при нуле — чинить capture scope/level, не приватность.

### Task 5 — документация

Создан `Docs/2026-12-14-seven-day-log-observations.md`, обновлён `Docs/status.md`
(Last updated 2026-12-14; baseline `dev@32b911c` + waves 1–4; Known issues: self-heal и opt-in с гейтом).

### Проверка (фактические прогоны)

| Этап | Результат |
|---|---|
| Baseline `dev@32b911c` | `swift test` 562 pass |
| После Task 1 | 565 pass |
| После Task 2 + fix round 1 | 570 → 573 pass (`WholeJournalTests` 15/15) |
| После Task 3 | `swift test` 574; xcodebuild `ApexCoreTests` 558 pass; `ApexKitTests` 65 pass (схема ApexKit) |
| Финальный прогон на tip `31ba9ca` | `swift test` **574 passed, 0 failures** |

Финальное whole-branch ревью: **Ready to merge: With fixes** — 0 Critical; единственный Important —
невыполненный Step-9 capture gate (операторский, recorded-as-pending); fix-wave (`2ff11f7`, `31ba9ca`)
закрыл оба Minor, scoped re-review чистый.

## 4. Баг окклюзии (найден после фиксов, в экспорте 17:08)

### Факты из лога

- 17:00:36 manual bolus **2.375 U** принят (`Bolus enacted`); 17:01:29.782 —
  `Pump [error] Apex: the bolus of 2.375 U is over by its time, its completion frame did not come`
  и больше ничего: ни отказа, ни алерта. Единственный Pump-error инцидент в окне 15:30–17:08 помимо
  benign `no answer 0x00`.
- Помпа **доставила 1.900 U и остановилась** (Reservoir 149.1 → 147.175 → 146.3; алерт 17:05:08:
  `the pump did not write the record of one bolus near 17:00. Its amount, 1.900 U, was taken from the
  pump's daily statistics`). Записи в журнале болюса нет; в дневной статистике движение есть.
- 17:05:08 reconciliation: `the bolus rows give 2.750000000000001 U, the statistics moved 2.8000000000000007 U:
  the difference goes to the rows` + `journalFault-1797256836472` (ack 17:05:21). Учёт исправился сам,
  но через ~3.5 мин и после ручного удаления строки пользователем.
- Экран помпы (со слов оператора): в Alarm History **3 записи в 17:01, все `NODELIVE`**; детали записи
  помпа не показывает — по протоколу в записи `a3/03` только время (6 байт) и код (u16LE), деталей нет.

### Что говорит реверс-протокол

- Completion: нотификации `a1/a0` (progress, accumulated dose u16LE×0.025) → `a1/aa` (final dose u16LE×0.025)
  через 1–3 с; «does not arrive for a canceled bolus; at this same moment a record appears in the a3/21 log»
  (`PROTOCOL_EN.md` §5, таблица команд `0x12`).
- Alarm history `a3/03`: запись 8 байт — time `YY MM DD HH MM SS` (0..5) + code u16LE (6..7);
  коды: 1/2/8 — предположения 🟡, 3/5/13 верифицированы по экрану, 14 — по лейблу. **8 = «no delivery, occlusion» (🟡)**.
  Экранное `NODELIVE` подтверждает код 8 фирменным именем.
- Активные алармы: предположительно `a3/00` off56 (код1), off57 (флаг1), off58 (код2), off59 (флаг2) — все 🟡.
  Драйвер читает корректные байты: `Offset.alarmSlotFirst = 58`, `alarmSlotSecond = 60` в координатах
  `byteAt` (= raw[4+offset]) → data off56/off58; фильтр `!= 0`, флаг-байты не проверяются.
- Тайминги болюса (`BolusTiming`, `ApexOutcomes.swift`): normal — `firstMs=800`, `portionMs=1_000`;
  slow — `slowFirstMs=5_200`, `slowPortionMs=5_000`; `afterEndMs=5_000`; `maxPortions=150`.
  Для 2.375 U: 48 порций ×0.05; normal-only длительность 0.8+47×1.0 = 47.8 с + grace 5 с ≈ окно факт. 53 с
  ⇒ скорость normal, окклюзия ≈ после 38-й порции (1.900 U) ≈ **17:01:14**, дальше ~15 с без прогресса до таймаута.

### Почему не было ни алерта, ни отказа (корень — в драйвере)

Путь команды (`ApexBolusDelivery.bolus(units:durationMs:onAccepted:onUncertain:onProgress:onHeartbeat:) -> ApexBolusOutcome`,
`Sources/ApexCore/Command/ApexBolusDelivery.swift`): при отсутствии completion к `overBy` — break с логом
выше и outcome `.delivered(Delivered(reportedUnits:completed:cancelled:frames:cancelPressed:))`
(`ApexOutcomes.swift:25-31`: `reportedUnits: Double, cancelled: Bool, completed: Bool, frames: Int, cancelPressed: Bool`).
Дальше `BolusCommand.reportsShort(ordered:reported:completed:cancelled:)` требует `completed` ⇒ `false`;
`Result(success: !uncertain, enacted: true, deliveredUnits:, failure: nil)` ⇒ адаптер `bolusEnded`
(`ApexKit/ApexPumpManager+Commands.swift`) отвечает Trio успехом (completion в Trio уже ушёл на acceptance:
`Bolus enacted` 17:00:36). `BolusAccount.seenRow` тоже nil: `lastWordSeen = completed || (cancelAccepted && frames > 0)`
(`ApexStore.swift:107`). Строка остаётся на заказанные 2.375 U до reconciliation — дизайн `274e24f`
(«без completion-Frame последний progress — не конец, журнал рассудит») не различает «фрейм потерян на здоровой помпе»
и «помпа встала по окклюзии и запись не писала».

Путь аларма: `ApexPumpManager.swift:344` — дельта `ApexPumpAlarmDelta.between(old:new:)` по
`driver.pumpState.activeAlarmCodes` → `ApexAlerts.pumpAlarm(code:)` (`ApexKit/ApexAlerts.swift:32-35`,
`urgent: true`, interruptionLevel `.critical`; generic title/body для неизвестных кодов).
Лейблы сейчас: 3 button error, 5 battery depleted, 13 reservoir empty, 14 daily limit; **код 8 не размечен**
(упадёт в generic, если придёт). В экспорте 17:08 `pumpAlarm` — 0 совпадений: на чтениях Trio кода 8
в активных слотах не было (либо помпа его туда для окклюзии не ставит, либо снят до чтения 17:01:29;
V2 читается только на получасовых картинках — `PictureReader.swift:122`).

### Запроектированный (не реализованный) фикс

1. **Решение об успехе после reconciliation**: при missing completion запускать heartbeat-картинку+settle
   сразу по таймауту (сейчас — только если heartbeat пришёл во время болюса). Есть запись журнала → успех;
   нет записи + статистика двинулась частично → failure + `journalFault` немедленно, строка на фактическое.
2. **Чтение alarm history `a3/03`** при аборте болюса: кода драйвера для этого объекта сейчас нет
   (в `HistoryOpcode` только `0x01/0x21/0x27/0x06/0x26`); свежая запись кода 8 у момента остановки →
   алерт «no delivery (occlusion)» и атрибуция failure.
3. **Лейбл кода 8** в `ApexPumpAlarm` («no delivery (occlusion)») — тривиально в любом случае.

Статус на момент документа: баг воспроизведён и классифицирован; фикс **не реализован** — выбор объёма
(полный/быстрый/только лейбл) за пользователем. Ветка `feat/dec14-fixes` завершена по исходному плану;
решение о мёрджe — за пользователем (меню финиша висит открытым).

## 5. Scope и Trio

- Работа — **только репозиторий ApexKit**. Task 4 (удаление warning в Trio `APSManager.performBasal` +
  Apex в parity-списках) descoped решением пользователя: это логика Trio, не наша область.
  Частичные незакоммиченные правки в Trio-ворктри были показаны пользователю diff'ом, откачены;
  ворктри и ветка `fix/dec14-rate-warning` удалены, коммитов в Trio не было.
- Уточнённая граница (решение пользователя): Trio можно трогать только в направлении интеграции помпы
  (подвязка: submodule pin, включение помпы в приложение), логику Trio под себя менять нельзя.
  Остающийся интеграционный шаг: поднять submodule-pin на Trio-ветке `apex-kit` до `feat/dec14-fixes`
  + bench-build по `AGENTS.md` основного чекаута; там же операторская проверка Step-9 capture.
  Новых файлов в ApexKit задачами 1–3/5 не добавлялось (кроме тестов и доков) — правок проекта Trio не требуется.

## 6. Итоговое состояние

- Ветка `feat/dec14-fixes` @ `31ba9ca`: 10 коммитов, дерево чистое, `swift test` 574/574 (свежий прогон при финише).
- Незакрыто: (а) выбор по меню финиша (merge в `dev` / PR / keep); (б) Step-9 capture gate на устройстве;
  (в) фикс окклюзии по §4 — на выбор объёма; (г) Trio submodule-pin после мёрджа в `dev`.
