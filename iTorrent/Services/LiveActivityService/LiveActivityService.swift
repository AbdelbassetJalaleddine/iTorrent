//
//  LiveActivityService.swift
//  iTorrent
//
//  Created by Даниил Виноградов on 06.04.2024.
//

#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
@preconcurrency import ActivityKit
#endif

import Combine
import LibTorrent
import MvvmFoundation
import UIKit

/// Shows one Live Activity per downloading torrent.
///
/// Runs on the main thread: every decision (show, update, end) is made in
/// the order the torrent updates arrive, with no waiting in between. Before,
/// several updates of the same torrent could check "is there an activity?" at
/// the same time and each create one (duplicates), or an old "downloading"
/// update could run after the "finished" one and bring the activity back.
final class LiveActivityService {
    init() {
        disposeBag.bind {
#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
            TorrentService.shared.updateNotifier
                .sink { [weak self] updateModel in
                    self?.handle(updateModel)
                }

            // Safety net: remove activities of finished, paused or removed
            // torrents and duplicates, whatever caused them.
            Timer.publish(every: 15, on: .main, in: .common)
                .autoconnect()
                .sink { [weak self] _ in
                    self?.reconcile()
                }

            NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
                .sink { [weak self] _ in
                    self?.reconcile()
                }
#endif
        }
    }

    private static let throttleDuration: TimeInterval = 5
    private var lastUpdate: [String: (date: Date, state: UInt)] = [:]
#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
    /// Activities requested by this process, in case ActivityKit doesn't list
    /// a just-requested activity yet.
    private var requested: [String: Any] = [:]
#endif
    private let disposeBag = DisposeBag()
}

extension LiveActivityService {
    static func endPreviousLiveActivities() {
#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
        if #available(iOS 16.1, *) {
            // Capture the previous process's activities before scene setup can
            // start new ones for the restored downloads.
            let activities = Activity<ProgressWidgetAttributes>.activities
            guard !activities.isEmpty else { return }
            let backgroundTask = LiveActivityBackgroundTask()
            Task.detached {
                defer { backgroundTask.end() }
                await dismiss(activities)
            }
        }
#endif
    }

    static func endAllLiveActivities() {
#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
        if #available(iOS 16.1, *) {
            let activities = Activity<ProgressWidgetAttributes>.activities
            guard !activities.isEmpty else { return }
            let semaphore = DispatchSemaphore(value: 0)
            Task.detached(priority: .high) {
                await dismiss(activities)
                semaphore.signal()
            }
            // UIKit gives termination callbacks limited time. Never wait
            // indefinitely if ActivityKit cannot finish before the process exits.
            _ = semaphore.wait(timeout: .now() + 2)
        }
#endif
    }

#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
    @available(iOS 16.1, *)
    fileprivate static func dismiss(_ activities: [Activity<ProgressWidgetAttributes>]) async {
        await withTaskGroup(of: Void.self) { group in
            for activity in activities {
                group.addTask {
                    if #available(iOS 16.2, *) {
                        await activity.end(nil, dismissalPolicy: .immediate)
                    } else {
                        await activity.end(using: nil, dismissalPolicy: .immediate)
                    }
                }
            }
        }
    }
#endif
}

#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
private final class LiveActivityBackgroundTask: @unchecked Sendable {
    private let application: UIApplication = .shared
    private let lock = NSLock()
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private var hasEnded = false

    init() {
        let identifier = application.beginBackgroundTask(withName: "Live Activity dismissal") { [weak self] in
            self?.end()
        }

        lock.lock()
        // Expiration can arrive before beginBackgroundTask returns.
        if hasEnded {
            lock.unlock()
            if identifier != .invalid { application.endBackgroundTask(identifier) }
        } else {
            self.identifier = identifier
            lock.unlock()
        }
    }

    func end() {
        lock.lock()
        hasEnded = true
        let identifier = self.identifier
        self.identifier = .invalid
        lock.unlock()

        if identifier != .invalid { application.endBackgroundTask(identifier) }
    }
}

private extension LiveActivityService {
    func handle(_ updateModel: TorrentService.TorrentUpdateModel) {
        guard #available(iOS 16.1, *) else { return }
        let hash = updateModel.oldSnapshot.infoHashes.best.hex
        let snapshot = updateModel.handle?.snapshot
        let show = snapshot.map(Self.shouldShowLiveActivity) ?? false

        // Acquire execution time before the background service can stop,
        // so the activity is really removed.
        let backgroundTask = show ? nil : LiveActivityBackgroundTask()
        apply(hash: hash, snapshot: show ? snapshot : nil, backgroundTask: backgroundTask)
    }

    /// Only active downloads have a Live Activity. Seeding, finished, paused
    /// and slow torrents (below the "Slow torrent speed" setting) don't.
    static func shouldShowLiveActivity(_ snapshot: TorrentHandle.Snapshot) -> Bool {
        guard snapshot.friendlyState.shouldShowLiveActivity else { return false }
        return !TorrentService.shared.slowHashes.contains(snapshot.infoHashes.best.hex)
    }

    @available(iOS 16.1, *)
    func activities(for hash: String) -> [Activity<ProgressWidgetAttributes>] {
        var result = Activity<ProgressWidgetAttributes>.activities.filter { $0.attributes.hash == hash }
        if let own = requested[hash] as? Activity<ProgressWidgetAttributes>,
           !result.contains(where: { $0.id == own.id }),
           own.activityState == .active
        {
            result.insert(own, at: 0)
        }
        return result
    }

    @available(iOS 16.1, *)
    func apply(hash: String, snapshot: TorrentHandle.Snapshot?, backgroundTask: LiveActivityBackgroundTask?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            backgroundTask?.end()
            return
        }

        let existing = activities(for: hash)
        guard let snapshot else {
            // Not downloading anymore: remove every activity of this torrent.
            requested[hash] = nil
            lastUpdate[hash] = nil
            end(existing, backgroundTask: backgroundTask)
            return
        }

        if let activity = existing.first {
            // Keep one activity per torrent.
            end(Array(existing.dropFirst()), backgroundTask: nil)
            update(activity, hash: hash, with: snapshot.toLiveActivityState)
        } else {
            request(hash: hash, snapshot: snapshot)
        }
        backgroundTask?.end()
    }

    /// Ends activities of torrents that shouldn't have one, and duplicates.
    func reconcile() {
        guard #available(iOS 16.1, *) else { return }
        var shown = Set<String>()
        for handle in TorrentService.shared.torrents.values where Self.shouldShowLiveActivity(handle.snapshot) {
            shown.insert(handle.snapshot.infoHashes.best.hex)
        }

        var kept = Set<String>()
        var toEnd: [Activity<ProgressWidgetAttributes>] = []
        for activity in Activity<ProgressWidgetAttributes>.activities {
            let hash = activity.attributes.hash
            if shown.contains(hash), !kept.contains(hash) {
                kept.insert(hash)
            } else {
                toEnd.append(activity)
            }
        }
        for hash in requested.keys where !shown.contains(hash) {
            requested[hash] = nil
            lastUpdate[hash] = nil
        }
        guard !toEnd.isEmpty else { return }
        end(toEnd, backgroundTask: LiveActivityBackgroundTask())
    }

    @available(iOS 16.1, *)
    func update(_ activity: Activity<ProgressWidgetAttributes>, hash: String, with state: ProgressWidgetAttributes.ContentState) {
        // Progress updates at most every few seconds; state changes right away.
        if let last = lastUpdate[hash],
           last.state == state.state.rawValue,
           Date.now.timeIntervalSince(last.date) <= Self.throttleDuration
        { return }
        lastUpdate[hash] = (Date.now, state.state.rawValue)

        Task {
            if #available(iOS 16.2, *) {
                await activity.update(.init(state: state, staleDate: .now + 10, relevanceScore: state.state.relevanceScore))
            } else {
                await activity.update(using: state)
            }
        }
    }

    @available(iOS 16.1, *)
    func end(_ activities: [Activity<ProgressWidgetAttributes>], backgroundTask: LiveActivityBackgroundTask?) {
        guard !activities.isEmpty else {
            backgroundTask?.end()
            return
        }
        Task {
            defer { backgroundTask?.end() }
            await Self.dismiss(activities)
        }
    }

    @available(iOS 16.1, *)
    func request(hash: String, snapshot: TorrentHandle.Snapshot) {
        let attributes = ProgressWidgetAttributes(hash: hash)
        let state = snapshot.toLiveActivityState
        do {
            let activity = try Activity<ProgressWidgetAttributes>.request(attributes: attributes, contentState: state, pushType: .none)
            requested[hash] = activity
            lastUpdate[hash] = (Date.now, state.state.rawValue)
        } catch {
            print(error.localizedDescription)
        }
    }
}

private extension ProgressWidgetAttributes.State {
    var relevanceScore: Double {
        switch self {
        case .checkingFiles:
            2
        case .downloadingMetadata:
            3
        case .downloading:
            5
        case .finished:
            0
        case .seeding:
            4
        case .checkingResumeData:
            1
        case .paused:
            0
        case .storageError:
            0
        }
    }
}

private extension TorrentHandle.Snapshot {
    var toLiveActivityState: ProgressWidgetAttributes.ContentState {
        let color = PreferencesStorage.shared.tintColor
        let data = try? NSKeyedArchiver.archivedData(withRootObject: color, requiringSecureCoding: true)

        return .init(name: name,
              state: friendlyState.toState,
              progress: progress,
              downSpeed: downloadRate,
              upSpeed: uploadRate,
              timeRemainig: timeRemains,
              timeStamp: Date(), 
              color: data)
    }
}

private extension TorrentHandle.State {
    var toState: ProgressWidgetAttributes.State {
        switch self {
        case .checkingFiles:
            return .checkingFiles
        case .downloadingMetadata:
            return .downloadingMetadata
        case .downloading:
            return .downloading
        case .finished:
            return .finished
        case .seeding:
            return .seeding
        case .checkingResumeData:
            return .checkingResumeData
        case .paused:
            return .paused
        case .storageError:
            return .storageError
        @unknown default:
            fatalError("\(ProgressWidgetAttributes.State.self) has no such case \(self)")
        }
    }

    var shouldShowLiveActivity: Bool {
        // Only while downloading; not when finished, seeding, paused or failed.
        let show: [Self] = [.checkingFiles, .downloadingMetadata, .downloading]
        return show.contains(self)
    }
}
#endif
