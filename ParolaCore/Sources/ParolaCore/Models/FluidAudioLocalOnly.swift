import Foundation
import FluidAudio

/// FluidAudio loads only what Parola's own downloader put on disk and never fetches a file itself. Every load applies it.
package enum FluidAudioLocalOnly {
    package static func apply() { _ = applied }

    private static let applied: Void = {
        ModelHub.offlineMode = true
        // A request that misses the offlineMode check stays on this device all the same, as 0.18.7's for Pocket's voice files did.
        ModelRegistry.baseURL = "file:///dev/null"
    }()
}
