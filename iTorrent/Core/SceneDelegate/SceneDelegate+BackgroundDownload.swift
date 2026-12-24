//
//  SceneDelegate+BackgroundDownload.swift
//  iTorrent
//
//  Created by Даниил Виноградов on 05.04.2024.
//

import Combine
import LibTorrent
import UIKit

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
            .filter { $0.oldSnapshot.friendlyState != $0.handle?.snapshot.friendlyState }
            .sink { [weak self] _ in
                guard !BackgroundService.isBackgroundNeeded else {
                    // A torrent started after the background mode was already
                    // stopped, while iOS still lets the app run: turn it on again.
                    if !BackgroundService.shared.isRunning, UIApplication.shared.applicationState == .background {
                        self?.startBackgroundIfNeeded()
                    }
                    return
                }
                guard BackgroundService.shared.isRunning else { return }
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
