import Foundation

/// The pump's wall clock against UTC. The pump has a clock and no zone; the driver sets the clock to
/// the phone's local time and keeps the offset it set it in. Every stamp the pump gives is a key,
/// seconds of the wall clock read on a UTC calendar; the key becomes a moment through the offset,
/// once, when the record is imported. A stamp made before a clock write belongs to the offset before
/// it: a bolus record by its number against the count the write found, any other stamp by the span
/// of the clock log it falls in.
public enum ApexClock {

    /// The moment, UTC milliseconds, of a wall clock key under `offsetMs`.
    public static func momentOf(_ clockSeconds: Int, _ offsetMs: Int) -> Int {
        clockSeconds * 1000 - offsetMs
    }

    /// The phone's offset from UTC at `utcMs`, milliseconds: what the pump's clock is written in.
    public static func phoneOffsetMs(_ utcMs: Int) -> Int {
        TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: Double(utcMs) / 1000.0)) * 1000
    }

    /// The start of the minute `ms` falls in.
    public static func minuteStart(_ ms: Int) -> Int {
        ms - floorMod(ms, minuteMs)
    }

    /// The wall clock key the pump shows at `utcMs` under `offsetMs`.
    public static func clockSecondsOf(_ utcMs: Int, _ offsetMs: Int) -> Int {
        floorDiv(utcMs + offsetMs, 1000)
    }

    /// The offset the pump's clock stands in: the one stored at the last clock write, or, before the
    /// driver has written the clock once, the phone's own `phoneOffsetMs`.
    public static func offsetMs(_ store: ApexStore, _ serial: String, phoneOffsetMs: Int) -> Int {
        store.clock(serial)?.offsetMs ?? phoneOffsetMs
    }

    /// Remember that the clock was just written in `offsetMs`, with `bolusCount` records seen so far; the log keeps the old value.
    public static func clockWritten(_ store: ApexStore, _ serial: String, offsetMs: Int, atMs: Int, reason: String, bolusCount: Int) {
        store.saveClock(serial, ClockOffset(offsetMs: offsetMs, writtenAtMs: atMs, reason: reason), bolusCount: bolusCount)
        store.pruneClockLog(serial, olderThanMs: atMs - clockLogKeepMs)
    }

    /// Drop the lines of the clock log that counted more bolus records than the driver has seen, `topSeq`:
    /// the count only grows, so such a line is not of this count and would give its offset to new records.
    /// How many went.
    public static func dropLogAhead(_ store: ApexStore, _ serial: String, topSeq: Int) -> Int {
        store.dropClockLogAbove(serial, bolusCount: topSeq)
    }

    /// The offset bolus record number `seq` was stamped in: the one before the first clock write that
    /// had already counted it, else `currentOffsetMs`.
    public static func offsetOfBolusRecord(_ store: ApexStore, _ serial: String, seq: Int, currentOffsetMs: Int) -> Int {
        guard let entry = store.clockLog(serial).first(where: { $0.bolusCount >= seq }) else { return currentOffsetMs }
        return entry.oldOffsetMs ?? entry.newOffsetMs
    }

    /// The moment of a wall clock stamp whose place in the clock log is not known by number: the
    /// offset of each span of the log is tried, newest first, and the first that puts the stamp
    /// inside its own span wins. A stamp that fits no span takes `currentOffsetMs`.
    ///
    /// A span starts at the minute of its write, not at the second: the pump stamps a temporary basal
    /// to the minute, and one started a few seconds after the write is stamped before it. What the
    /// pump stamped before the write in that minute, in the old offset, still fits the span before.
    ///
    /// The newest span ends at `nowMs`, with the slack of `stampAheadMs`: no stamp lies after now.
    /// After the zone moved back, a stamp of the old clock fits the new span too, an hour or more
    /// ahead; it is the temporary basal the driver ended to write the clock, read at the next
    /// heartbeat. It belongs to the span before. `notAfterMs`: a moment the stamp cannot lie after, as the
    /// next record of a journal: a span that puts it later does not win.
    public static func momentOfStamp(
        _ store: ApexStore, _ serial: String, clockSeconds: Int, currentOffsetMs: Int, nowMs: Int, notAfterMs: Int = Int.max
    ) -> Int {
        var end = nowMs + stampAheadMs
        for entry in store.clockLog(serial).reversed() {
            let moment = momentOf(clockSeconds, entry.newOffsetMs)
            // Zones stand whole minutes apart: the minute of the write is the same on every clock.
            let startMs = minuteStart(entry.writtenAtMs)
            if moment >= startMs && moment < end && moment <= notAfterMs { return moment }
            end = entry.writtenAtMs
        }
        return momentOf(clockSeconds, currentOffsetMs)
    }

    public static let minuteMs = 60_000
    public static let minuteSeconds = 60
    public static let daySeconds = 86_400
    public static let hourMs = 60 * minuteMs
    public static let dayMs = 24 * hourMs

    /// How far past now a stamp may stand and still be taken as now: the pump's clock may run ahead of the phone until the driver writes it.
    public static let stampAheadMs = 2 * minuteMs

    /// How long the clock log is kept.
    public static let clockLogKeepMs = 90 * dayMs
}
