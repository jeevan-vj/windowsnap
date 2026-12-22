import Foundation
#if ENABLE_SPARKLE
import Sparkle
#endif

/// Owns Sparkle's standard update UI for configured distribution bundles.
@MainActor
final class UpdateManager {
    static let shared = UpdateManager()

    #if ENABLE_SPARKLE
    private var controller: SPUStandardUpdaterController?
    #endif

    private init() {}

    /// Show the menu action only after the updater has started successfully.
    var isAvailable: Bool {
        #if ENABLE_SPARKLE
        controller != nil
        #else
        false
        #endif
    }

    /// Start once and let Sparkle manage consent and scheduled checks.
    func initialize() {
        #if ENABLE_SPARKLE
        guard controller == nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        guard Self.hasValidConfiguration(Bundle.main.infoDictionary) else {
            AppLog.updates.error("Missing or invalid Sparkle feed or public key")
            return
        }

        let candidate = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        do {
            try candidate.updater.start()
            controller = candidate
        } catch {
            AppLog.updates.error("Sparkle startup failed: \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }

    /// Present a user-initiated check when Sparkle can accept one.
    func checkForUpdates() {
        #if ENABLE_SPARKLE
        guard let controller, controller.updater.canCheckForUpdates else { return }
        controller.checkForUpdates(nil)
        #endif
    }

    /// Accept only the production feed and a canonical base64 Ed25519 public key.
    nonisolated static func hasValidConfiguration(_ info: [String: Any]?) -> Bool {
        guard let feed = info?["SUFeedURL"] as? String,
              feed == "https://github.com/jeevan-vj/windowsnap/releases/latest/download/appcast.xml",
              let key = info?["SUPublicEDKey"] as? String,
              let bytes = Data(base64Encoded: key) else { return false }
        return bytes.count == 32 && bytes.base64EncodedString() == key
    }
}
