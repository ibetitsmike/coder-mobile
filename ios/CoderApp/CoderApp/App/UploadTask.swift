import BackgroundTasks
import ConversationFeature
import os
import UIKit

/// One continued processing task, which keeps the app running while files
/// upload. iOS shows it with its progress and a way to stop it.
@MainActor
final class UploadTask {
    private static let units: Int64 = 1_000_000
    private static let log = Logger(subsystem: "com.coder.ios", category: "Uploads")

    static func activate() {
        BackgroundUploads.shared.start = { status, stop in
            let task = UploadTask(status: status, stop: stop)
            return BackgroundUploads.Activity(update: task.update, end: task.end)
        }
    }

    private var status: BackgroundUploads.Status
    private let stop: @MainActor () -> Void
    private var task: BGContinuedProcessingTask?
    /// The request the system has, whether its task runs yet or not.
    private var requestID: String?
    private var delay: Task<Void, Never>?
    private var leaving: (any NSObjectProtocol)?
    /// Covers the first seconds, and the cleanup after the system's stop.
    private var endAssertion: @MainActor () -> Void

    private init(status: BackgroundUploads.Status, stop: @escaping @MainActor () -> Void) {
        self.status = status
        self.stop = stop
        endAssertion = SignedInSession.beginBackgroundTask("Uploads")
        // iOS takes the request only from an app on screen. A short upload
        // needs none, so it goes out after a moment or when the user leaves.
        delay = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            self?.request()
        }
        leaving = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.request() }
        }
    }

    private func update(_ status: BackgroundUploads.Status) {
        let isNewText = status.title != self.status.title || status.subtitle != self.status.subtitle
        self.status = status
        guard let task else { return }
        task.progress.completedUnitCount = Int64(status.fraction * Double(Self.units))
        if isNewText { task.updateTitle(status.title, subtitle: status.subtitle) }
    }

    private func end(success: Bool) {
        delay?.cancel()
        if let leaving { NotificationCenter.default.removeObserver(leaving) }
        if let task {
            if success { task.progress.completedUnitCount = Self.units }
            task.setTaskCompleted(success: success)
        } else if let requestID {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: requestID)
        }
        (task, requestID) = (nil, nil)
        endAssertion()
    }

    private func request() {
        guard requestID == nil, let bundleID = Bundle.main.bundleIdentifier else { return }
        // An identifier can be registered only once.
        let id = "\(bundleID).upload.\(UUID().uuidString)"
        let isRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] task in
            guard let task = task as? BGContinuedProcessingTask else { return }
            MainActor.assumeIsolated {
                guard let self, self.requestID == id else { return task.setTaskCompleted(success: true) }
                self.run(task)
            }
        }
        guard isRegistered else { return }
        do {
            try BGTaskScheduler.shared.submit(BGContinuedProcessingTaskRequest(identifier: id, title: status.title, subtitle: status.subtitle))
            requestID = id
        } catch {
            Self.log.error("Asking to upload in the background failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func run(_ task: BGContinuedProcessingTask) {
        self.task = task
        task.progress.totalUnitCount = Self.units
        task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.expire() }
        }
        update(status)
    }

    private func expire() {
        guard let task else { return }
        (self.task, requestID) = (nil, nil)
        // On screen the upload needs no task. Leaving asks for a new one.
        if UIApplication.shared.applicationState == .background {
            endAssertion()
            endAssertion = SignedInSession.beginBackgroundTask("Uploads")
            stop()
        }
        task.setTaskCompleted(success: false)
    }
}
