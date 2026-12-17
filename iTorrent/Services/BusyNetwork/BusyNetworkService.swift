//
//  BusyNetworkService.swift
//  iTorrent
//
//  "Busy network" speed limit: outside the daily schedule window, when the
//  Wi-Fi has at least N other devices on it, download and upload speeds are
//  limited. Inside the schedule window iTorrent always uses full speed.
//
//  The network is scanned every 3 minutes, only when it matters (the rule is
//  on, outside the schedule window and a torrent is running), when the app
//  is opened, and on demand from the Devices screen.
//

import Combine
import Foundation
import LibTorrent
import UIKit

final class BusyNetworkService: ObservableObject {
    static let shared = BusyNetworkService()

    /// How often the network is scanned while the rule matters.
    static let scanInterval: TimeInterval = 3 * 60

    @Published private(set) var devices: [ScannedDevice] = []
    @Published private(set) var isScanning = false
    @Published private(set) var lastScanDate: Date?
    @Published private(set) var lastScanFailure: String?
    @Published private(set) var isLimitActive = false
    @Published private(set) var ignoredKeys: Set<String>

    private let preferences = PreferencesStorage.shared
    private let scanner = LocalNetworkScanner()
    private var cancellables = Set<AnyCancellable>()

    init() {
        ignoredKeys = Set(preferences.busyNetworkIgnoredDevices)

        Timer.publish(every: 30, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.tick() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.tick(appBecameActive: true) }
            .store(in: &cancellables)

        // Rule turned on/off or limit changed: decide again right away.
        preferences.$isBusyNetworkLimitEnabled
            .combineLatest(preferences.$busyNetworkDeviceLimit)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled, _ in
                guard let self else { return }
                evaluate()
                if enabled, lastScanDate == nil { Task { await self.scanNow() } }
            }
            .store(in: &cancellables)

        DispatchQueue.main.async { [weak self] in self?.tick(appBecameActive: true) }
    }
}

// MARK: - Public
extension BusyNetworkService {
    /// Devices that count towards the limit.
    var countedDevices: [ScannedDevice] {
        devices.filter { !ignoredKeys.contains($0.ignoreKey) }
    }

    var ignoredDevices: [ScannedDevice] {
        devices.filter { ignoredKeys.contains($0.ignoreKey) }
    }

    func isCounted(_ device: ScannedDevice) -> Bool {
        !ignoredKeys.contains(device.ignoreKey)
    }

    func setCounted(_ counted: Bool, for device: ScannedDevice) {
        if counted {
            ignoredKeys.remove(device.ignoreKey)
        } else {
            ignoredKeys.insert(device.ignoreKey)
        }
        preferences.busyNetworkIgnoredDevices = ignoredKeys.sorted()
        evaluate()
    }

    var isInsideScheduleWindow: Bool {
        TorrentService.shared.isInsideScheduleWindow()
    }

    /// Scan the Wi-Fi network now (refresh button / pull to refresh).
    func scanNow() async {
        guard !isScanning else { return }
        isScanning = true
        let result = await scanner.scan()
        devices = result.devices
        lastScanFailure = result.failure
        lastScanDate = Date()
        isScanning = false
        evaluate()
    }

    /// Short status for Preferences, e.g. "7 devices · limited speed".
    var statusPublisher: AnyPublisher<String, Never> {
        Publishers.CombineLatest4($devices, $isScanning, $isLimitActive, $ignoredKeys)
            .combineLatest($lastScanDate, preferences.$isBusyNetworkLimitEnabled)
            .map { [weak self] values, lastScan, enabled in
                let (devices, scanning, limited, ignored) = values
                if scanning {
                    return String(localized: "busyNetwork.status.scanning", defaultValue: "Scanning…")
                }
                guard lastScan != nil else {
                    return String(localized: "busyNetwork.status.notScanned", defaultValue: "Not scanned yet")
                }
                let count = devices.filter { !ignored.contains($0.ignoreKey) }.count
                let devicesText = String(localized: "busyNetwork.status.devices", defaultValue: "\(count) devices")
                guard enabled else { return devicesText }
                if self?.isInsideScheduleWindow == true {
                    return devicesText + " · " + String(localized: "busyNetwork.status.schedule", defaultValue: "schedule, full speed")
                }
                return devicesText + " · " + (limited
                    ? String(localized: "busyNetwork.status.limited", defaultValue: "limited speed")
                    : String(localized: "busyNetwork.status.full", defaultValue: "full speed"))
            }
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }
}

// MARK: - Private
private extension BusyNetworkService {
    var hasRunningTorrents: Bool {
        TorrentService.shared.torrents.values.contains { !$0.snapshot.isPaused }
    }

    func tick(appBecameActive: Bool = false) {
        evaluate()
        guard preferences.isBusyNetworkLimitEnabled, !isScanning else { return }

        let age = lastScanDate.map { Date().timeIntervalSince($0) } ?? .infinity
        let matters = !isInsideScheduleWindow && hasRunningTorrents
        if (matters && age >= Self.scanInterval) || (appBecameActive && age >= 60) {
            Task { await scanNow() }
        }
    }

    /// Applies or removes the limit.
    func evaluate() {
        let limit = max(1, preferences.busyNetworkDeviceLimit)
        let active = preferences.isBusyNetworkLimitEnabled
            && !isInsideScheduleWindow
            && lastScanDate != nil
            && countedDevices.count >= limit

        if isLimitActive != active { isLimitActive = active }
        if preferences.isBusyNetworkLimitActive.value != active {
            print("[BusyNetwork] \(active ? "Limiting" : "Full") speed (\(countedDevices.count) devices, limit \(limit))")
            preferences.isBusyNetworkLimitActive.send(active)
        }
    }
}
