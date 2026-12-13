/// The driver broke on an error of its own code: the reconciliation keeps nothing, see `CodeFault`.
public struct CodeFaultError: Error, Equatable, CustomStringConvertible {

    public let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var description: String { text }
}

/// One record of the journal read whole: what it gives and when, our bolus it is the record of. `faulty`: the pump cannot
/// have written it, or its date is faulty, see `WholeJournal`. `candidate`: stamped before a sound record below it,
/// its dose faulty only when its day does not agree with the statistics, see `WholeJournalDays.checkDays`.
final class JournalLine {

    let record: JournalEntry
    let bolus: ApexBolusRecord
    let action: Action?
    var faulty: Bool
    let candidate: Bool
    var units: Double
    var atMs: Int

    /// The window between the sound records around it: where it starts, and its middle, where a faulty record stands.
    var windowFromMs: Int
    var middleMs: Int
    /// A window across midnight: the part before the first midnight, start and middle; `middleMs` is then in the part after the last one.
    var earlyFromMs: Int?
    var earlyMiddleMs: Int?
    /// True: the host app holds the row of its key, the line stands at the time of that row, see `WholeJournal`.
    var held = false

    init(_ record: JournalEntry, _ bolus: ApexBolusRecord, action: Action?, faulty: Bool, candidate: Bool, units: Double, atMs: Int) {
        self.record = record
        self.bolus = bolus
        self.action = action
        self.faulty = faulty
        self.candidate = candidate
        self.units = units
        self.atMs = atMs
        windowFromMs = atMs
        middleMs = atMs
    }

    /// Where a sound line stands for the window of its neighbours: the time of its row in the app, else its stamp.
    var soundMs: Int { held ? atMs : record.atMs }

    /// The moment that gives its day: a record that may be faulty belongs to the day of its place in the journal. A held
    /// one belongs to the day of its stamp, as the pump counts it, even when its row stands in the day before.
    var placeMs: Int {
        if faulty || candidate { return middleMs }
        return held ? record.atMs : atMs
    }
}

/// The days of the journal read whole, held against the bolus field of the statistics. Our bolus with no record counts
/// at what we saw, or the order, until its day is checked: then the field sets it, see `checkDays`.
final class WholeJournalDays {

    private let log: ApexLog
    private let trace: ApexTrace

    /// What our open boluses with no record count at, by the id of their cell.
    private(set) var ours: [Int: Double]

    init(_ log: ApexLog, _ trace: ApexTrace, ours: [Int: Double]) {
        self.log = log
        self.trace = trace
        self.ours = ours
    }

    /// What the check of the days left: the notices, and the rest no record could take, U, of the data from `leftFromMs`.
    struct Checked {
        let notices: [HostWrite]
        let leftUnits: Double
        let leftFromMs: Int?
    }

    /// The line drawn last, see `MismatchLine`: in its day only what came after it counts, the days before it are closed.
    private var mark: MismatchLine.Mark?
    private var offsetMs = 0

    private func counted(_ atMs: Int) -> Bool {
        guard let mark else { return true }
        return StatisticsDays.dayOf(atMs: atMs, offsetMs: offsetMs) != mark.day || atMs >= mark.atMs
    }

    /// The bolus field of `day`, counted from the line when the line is in that day.
    private func fieldOf(_ newestFirst: [ApexDailyRecord], _ day: Int) -> Double? {
        guard let field = StatisticsDays.bolusOfDay(newestFirst, dayClockSeconds: day) else { return nil }
        if let mark, mark.day == day { return ApexProtocol.signedOnStep(field - mark.fieldUnits) }
        return field
    }

    /// A suspect record whose window crosses midnight stands in the day the statistics give it. Each day's field
    /// tells whether the day still misses a dose:
    /// - the later day misses one: the record is there;
    /// - else the earlier day misses one: the record is there;
    /// - else the later day is whole: the record cannot be in it, so it stands in the earlier one;
    /// - the statistics tell nothing of the later day: the later one, so that its insulin stays in IOB.
    func pickDays(_ lines: [JournalLine], open: [Action], newestFirst: [ApexDailyRecord], dayOf: (Int) -> Int) {
        func rest(_ day: Int) -> Double? {
            fieldOf(newestFirst, day).map { ApexProtocol.signedOnStep($0 - soundOfDay(day, lines, open, dayOf)) }
        }
        for line in lines {
            guard let earlyMs = line.earlyMiddleMs, let earlyFromMs = line.earlyFromMs else { continue }
            let late = rest(dayOf(line.middleMs))
            let early = rest(dayOf(earlyMs))
            let pick =
                if let late, late >= ApexProtocol.halfStep {
                    false
                } else if let early, early >= ApexProtocol.halfStep {
                    true
                } else {
                    late != nil
                }
            if pick {
                line.windowFromMs = earlyFromMs
                line.middleMs = earlyMs
            }
            if line.faulty { line.atMs = line.middleMs }
            log.info("Apex: whole journal, record \(line.record.seq): its window crosses midnight, the day after is short by \(late.map { "\($0)" } ?? "?") U, the day before by \(early.map { "\($0)" } ?? "?") U: it stands at \(line.middleMs)")
        }
    }

    /// What the sound records and `open` boluses placed in `day` give, U.
    private func soundOfDay(_ day: Int, _ lines: [JournalLine], _ open: [Action], _ dayOf: (Int) -> Int) -> Double {
        let ofLines = lines
            .filter { !$0.faulty && !$0.candidate && dayOf($0.placeMs) == day && counted($0.placeMs) }
            .reduce(0.0) { $0 + $1.units }
        let ofOurs = open
            .filter { dayOf($0.acceptedAtMs) == day && counted($0.acceptedAtMs) }
            .reduce(0.0) { $0 + (ours[$1.id] ?? 0.0) }
        return ofLines + ofOurs
    }

    /// Hold today, and yesterday when it has a record from `fromMs` on, against the bolus field of `newestFirst`,
    /// each when the journal holds it whole: its oldest record is of an earlier day. The candidates of the day stay
    /// as they are when the field holds them; else they are faulty. What the sound records of the day leave goes
    /// first to our `open` boluses of the day, each up to its order, then to its faulty records, the most to the
    /// first; more than one faulty record is a notice. What none of them can take is left, for a line, see
    /// `MismatchLine`. A candidate of a day not checked stays as it is. With a line drawn, `line`, the days
    /// before it are closed and its day counts from it.
    func checkDays(
        _ lines: [JournalLine], open: [Action], newestFirst: [ApexDailyRecord], offsetMs: Int, fromMs: Int, line: MismatchLine.Mark?
    ) -> Checked {
        mark = line
        self.offsetMs = offsetMs
        let none = Checked(notices: [], leftUnits: 0.0, leftFromMs: nil)
        guard let first = StatisticsDays.datesOf(newestFirst).first, let today = first else { return none }
        let yesterday = today - ApexClock.daySeconds
        let dayOf: (Int) -> Int = { StatisticsDays.dayOf(atMs: $0, offsetMs: offsetMs) }
        guard let oldestDay = lines.filter({ !$0.faulty && !$0.candidate }).map({ dayOf($0.record.atMs) }).min() else { return none }
        pickDays(lines, open: open, newestFirst: newestFirst, dayOf: dayOf)
        var checked = [today]
        if lines.contains(where: { dayOf($0.placeMs) == yesterday && $0.placeMs >= fromMs }) { checked.append(yesterday) }
        var notices: [HostWrite] = []
        var left = 0.0
        var leftFromMs: Int?
        for day in checked where day > oldestDay && (line == nil || day >= (line?.day ?? day)) {
            guard let field = fieldOf(newestFirst, day) else { continue }
            let ofDay = lines.filter { dayOf($0.placeMs) == day && counted($0.placeMs) }
            let oursOfDay = open.filter { dayOf($0.acceptedAtMs) == day && counted($0.acceptedAtMs) }
            let sound = soundOfDay(day, lines, open, dayOf)
            let candidates = ofDay.filter { $0.candidate }
            let candidateUnits = candidates.reduce(0.0) { $0 + $1.units }
            var rest = ApexProtocol.signedOnStep(field - sound)
            let held = !candidates.isEmpty && abs(rest - candidateUnits) < ApexProtocol.halfStep
            if held {
                rest = ApexProtocol.signedOnStep(rest - candidateUnits)
            } else {
                for candidate in candidates {
                    candidate.faulty = true
                    candidate.units = 0.0
                    candidate.atMs = candidate.middleMs
                }
            }
            // A candidate the field holds keeps its dose; the others that are faulty take what is left.
            let faulty = ofDay.filter { $0.faulty && !(held && $0.candidate) }
            log.info(
                "Apex: whole journal, day \(day): the bolus field \(field) U, the sound records and ours \(sound) U, \(candidates.count) candidate(s) " +
                    "\(held ? "the field holds" : "faulty"), \(oursOfDay.count) of ours with no record, \(faulty.count) faulty record(s), \(rest) U to give"
            )
            trace.event(.state, "bolus_start_day", [
                "day": day, "field": field, "sound": sound, "candidates": candidates.count, "held": held,
                "faulty": faulty.count, "rest": rest
            ])
            // What the sound records leave goes first to our boluses with no record, each up to its order, then
            // to the faulty records, see FaultyCell.give. Ours stand at what we saw: the rest is counted from it.
            var units = oursOfDay.map { ours[$0.id] ?? 0.0 } + faulty.map { $0.units }
            rest = FaultyCell.give(&units, ceilings: oursOfDay.map { $0.amount } + faulty.map { _ in FaultyCell.noCeiling }, rest: rest)
            for (index, action) in oursOfDay.enumerated() { ours[action.id] = units[index] }
            for (index, record) in faulty.enumerated() { record.units = units[oursOfDay.count + index] }
            if let firstFaulty = faulty.first, let notice = FaultyCell.sharedNotice(faultyCount: faulty.count, units: firstFaulty.units, atMs: firstFaulty.atMs) {
                notices.append(.notice(notice))
            }
            if rest == 0.0 { continue }
            log.error("Apex: whole journal, day \(day): the bolus records do not sum to the bolus field \(field) U, \(rest) U is left with no faulty record to take it")
            left += abs(rest)
            let dayStartMs = ApexClock.momentOf(day, offsetMs)
            leftFromMs = min(leftFromMs ?? Int.max, max(dayStartMs, line?.atMs ?? dayStartMs))
        }
        return Checked(notices: notices, leftUnits: left, leftFromMs: leftFromMs)
    }
}
