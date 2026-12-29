import Observation

/// Whether the page of the running recording is open, or put aside for the bar at the foot of the other pages. The recording itself doesn't know.
@MainActor
@Observable
final class RecordingPage {
    var isOpen = false
    /// Goes up when a Live Activity, a widget or a notification asks for the page. Once the recording is over they mean its own.
    private(set) var requests = 0
    /// Open and drawn. A page asked for under another sheet waits until that one closes.
    @ObservationIgnored var isShown = false
    /// Stop was pressed on the bar, so the recording opens on its own page once it is saved, unless something else was opened since.
    @ObservationIgnored var opensWhenSaved = false
    @ObservationIgnored let sound = TakeSound()

    func ask() { requests += 1 }
}
