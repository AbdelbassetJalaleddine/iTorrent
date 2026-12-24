//
//  SceneDelegate+BackgroundDownload.swift
//  iTorrent
//
//  Created by Даниил Виноградов on 05.04.2024.
//

import Combine
import LibTorrent

extension SceneDelegate {
    func startBackgroundIfNeeded() {
        if PreferencesStorage.shared.isBackgroundDownloadEnabled, BackgroundService.isBackgroundNeeded {
            BackgroundService.shared.start()
        }
    }

    func stopBackground() {
        BackgroundService.shared.stop()
    }

    var backgroundStateObserverBind: AnyCancellable {
        TorrentService.shared.updateNotifier
            .filter { _ in BackgroundService.shared.isRunning }
            .filter { $0.oldSnapshot.friendlyState != $0.handle?.snapshot.friendlyState }
            .sink { _ in
                guard !BackgroundService.isBackgroundNeeded else { return }
                // Don't stop right away: when a download finishes, the queue
                // starts the next torrent a moment later. Stopping now would
                // let iOS suspend the app first, and nothing would start
                // until the app is opened again.
                backgroundStopGeneration += 1
                let generation = backgroundStopGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                    guard generation == backgroundStopGeneration,
                          BackgroundService.shared.isRunning,
                          !BackgroundService.isBackgroundNeeded
                    else { return }
                    BackgroundService.shared.stop()
                }
            }
    }
}

/// Lets a newer "maybe stop" check replace an older one.
private var backgroundStopGeneration = 0
