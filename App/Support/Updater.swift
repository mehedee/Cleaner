import Sparkle
import SwiftUI

/// Sparkle finds, checks and installs updates. This decides when to look, and never lets a restart cut work short.
@Observable final class Updater: NSObject, SPUUpdaterDelegate {
    static let shared = Updater()

    private(set) var status = ""
    private(set) var ready = false
    /// Once a day while Cleaner stays open. Sparkle keeps this choice and its schedule.
    var daily = true { didSet { if ready, daily != oldValue { controller.updater.automaticallyChecksForUpdates = daily } } }

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)

    func start(_ model: AppModel) {
        #if DEMO
        status = "Updates are off in the test build"
        #else
        guard !ready else { return }
        self.model = model
        do { try controller.updater.start() } catch { status = "Updates are not available: \(error.localizedDescription)"; return }
        daily = controller.updater.automaticallyChecksForUpdates
        ready = true
        showLastCheck()
        // Sparkle asks for this call to come straight after start().
        if Settings.shared.updateOnOpen { status = "Checking for updates…"; controller.updater.checkForUpdatesInBackground() }
        #endif
    }

    func check() {
        guard ready else { return }
        status = "Checking for updates…"
        controller.checkForUpdates(nil)
    }

    private func showLastCheck() {
        status = controller.updater.lastUpdateCheckDate.map { "Last checked \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not checked yet"
    }

    // MARK: Sparkle

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) { status = "Cleaner \(item.displayVersionString) is available" }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        guard let error = error as NSError? else { return }
        switch (error.domain, error.code) {
        case (SUSparkleErrorDomain, Int(SUError.noUpdateError.rawValue)): status = "Cleaner is up to date. Checked \(Date.now.formatted(date: .omitted, time: .shortened))"
        case (SUSparkleErrorDomain, Int(SUError.installationCanceledError.rawValue)): showLastCheck()
        default: status = "Could not update: \(error.localizedDescription)"
        }
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard let model, model.isWorking else { return false }
        status = "The update installs when the current work is done"
        model.notify("The update installs when this is done.", undo: false)
        Task {
            while model.isWorking { try? await Task.sleep(for: .milliseconds(200)) }
            installHandler()
        }
        return true
    }
}
