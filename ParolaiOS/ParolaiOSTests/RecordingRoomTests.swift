import Foundation
import Testing
@testable import Parola

@Suite("Room for a recording")
struct RecordingRoomTests {
    private static func free(minutes: Double) -> Int64 { RecordingRoom.spareBytes + Int64(minutes * 60 * RecordingRoom.bytesPerSecond) }

    @Test("it is said only when less than two hours fit, in round figures, and never for more than there is", arguments: [
        (121.0, nil), (119, "1 hour, 55 minutes"), (43, "40 minutes"), (7.9, "7 minutes"), (1.2, "1 minute"),
    ] as [(Double, String?)])
    func said(minutes: Double, time: String?) {
        let note = RecordingRoom.note(free: Self.free(minutes: minutes), locale: Locale(identifier: "en"))
        #expect(note == time.map { String(localized: "Room for \($0).") })
    }

    @Test("a full phone says so, and one that can't be read says nothing")
    func edges() {
        #expect(RecordingRoom.note(free: 0) == String(localized: "Room for less than a minute."))
        #expect(RecordingRoom.note(free: Self.free(minutes: 0.5)) == String(localized: "Room for less than a minute."))
        #expect(RecordingRoom.note(free: nil) == nil)
    }
}
