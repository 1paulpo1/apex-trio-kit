/// One record of a journal answer: the frame as it came and the record decoded from it.
public struct ApexRead<Record> {

    public let frame: ApexResponseFrame
    public let record: Record

    public init(_ frame: ApexResponseFrame, _ record: Record) {
        self.frame = frame
        self.record = record
    }
}

/// One answer to a journal read: its records in arrival order, newest first, and the record count
/// the pump declared. A count above the records sent says the answer is the newest part only.
/// `lost`: the places of the answer whose record did not come or could not be read.
public struct ApexJournalAnswer<Record> {

    public let entries: [ApexRead<Record>]
    public let recordCount: Int
    public let lost: Int

    public init(_ entries: [ApexRead<Record>], recordCount: Int, lost: Int = 0) {
        self.entries = entries
        self.recordCount = recordCount
        self.lost = lost
    }

    /// True when as many records came as the pump said it holds: nothing of a whole journal was lost on the way.
    public var cameWhole: Bool { entries.count == recordCount }

    /// The pump said it holds no record: the journal is empty. A state of the pump, not a silence.
    public var empty: Bool { recordCount == 0 }
}
