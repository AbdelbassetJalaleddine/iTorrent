//
//  PreferencesViewModel.swift
//  iTorrent
//
//  Created by Daniil Vinogradov on 06/11/2023.
//

import Combine
import MvvmFoundation
import SwiftUI

class PreferencesViewModel: BasePreferencesViewModel, @unchecked Sendable {
    required init() {
        super.init()
        binding()
        reload()
    }

    private let colorPickerVM = PRColorPickerViewModel()
    private let storageVM = PRStorageViewModel()

    @Injected private var preferences: PreferencesStorage
    @Injected private var webServerService: WebServerService
}

private extension PreferencesViewModel {
    func binding() {
        disposeBag.bind {
            preferences.$backgroundMode
                .receive(on: .main)
                .sink { [weak self] _ in
                    self?.reload()
                }
        }
    }

    func reload() {
        title.send(%"preferences")

        var sections: [MvvmCollectionSectionModel] = []
        defer { self.sections.send(sections) }

        sections.append(.init(id: "appearance", header: %"preferences.appearance") {
#if !os(visionOS)
            PRButtonViewModel(with: .init(title: %"preferences.appearance.theme", value: preferences.$appAppearance.map(\.name).eraseToAnyPublisher(), accessories: [
                .popUpMenu(
                    .init(title: %"preferences.appearance.theme.action", children: [
                        uiAction(from: .unspecified),
                        uiAction(from: .light),
                        uiAction(from: .dark),
                    ]), options: .init(tintColor: .tintColor)
                ),
            ]))
#endif
            colorPickerVM
            PRButtonViewModel(with: .init(title: %"preferences.appearance.order", accessories: [.disclosureIndicator()]) { [unowned self] in
                navigate(to: PreferencesSectionGroupingViewModel.self, by: .show)
            })
        })

        sections.append(.init(id: "memory", header: %"preferences.storage") {
            storageVM
            PRButtonViewModel(with: .init(title: %"preferences", accessories: [.disclosureIndicator()]) { [unowned self] in
                navigate(to: StoragePreferencesViewModel.self, by: .show)
            })
//            PRButtonViewModel(with: .init(title: "preferences2", accessories: [.disclosureIndicator()]) { [unowned self] in
//                navigate(to: StoragePreferencesViewModel.self, by: .show)
////                navigate(to: SUIStoragePreferencesViewModel.self, by: .show)
//            })
        })

#if IS_SUPPORT_LOCATION_BG
        sections.append(.init(id: "background", header: %"preferences.background") {
            PRSwitchViewModel(with: .init(title: %"preferences.background.enable", value: preferences.$isBackgroundDownloadEnabled.binding))
            PRButtonViewModel(with: .init(title: %"preferences.background.mode", value: preferences.$backgroundMode.map(\.name).eraseToAnyPublisher(), accessories: [
                .popUpMenu(
                    .init(title: %"preferences.background.mode.action", children: [
                        uiAction(from: .audio),
                        uiAction(from: .location),
                    ]), options: .init(tintColor: .tintColor)
                ),
            ]))

            if preferences.backgroundMode == .location {
                PRSwitchViewModel(with: .init(title: %"preferences.background.location.indicator.enable", value: preferences.$isBackgroundLocationIndicatorEnabled.binding))
            }
        })
#endif

        sections.append(.init(id: "seeding", header: %"preferences.seeding") {
            PRSwitchViewModel(with: .init(title: %"preferences.seeding.stopOnFinish", value: preferences.$stopSeedingOnFinish.binding, isDangerous: true))
        })

        sections.append(.init(id: "schedule", header: PreferencesViewModel.scheduleHeader, footer: PreferencesViewModel.scheduleFooter) {
            PRSwitchViewModel(with: .init(title: PreferencesViewModel.scheduleEnabledTitle, value: preferences.$isScheduleEnabled.binding))
            PRButtonViewModel(with: .init(title: PreferencesViewModel.scheduleStartTitle, value: preferences.$scheduleStartMinutes.map { TorrentService.scheduleTimeString($0) }.eraseToAnyPublisher()) { [unowned self] in
                textInput(title: PreferencesViewModel.scheduleStartTitle, message: PreferencesViewModel.scheduleTimeHint, placeholder: "01:00", defaultValue: TorrentService.scheduleTimeString(preferences.scheduleStartMinutes), type: .numbersAndPunctuation) { [unowned self] res in
                    dismissSelection.send()
                    guard let res, let minutes = TorrentService.scheduleMinutes(from: res) else { return }
                    preferences.scheduleStartMinutes = minutes
                }
            })
            PRButtonViewModel(with: .init(title: PreferencesViewModel.scheduleStopTitle, value: preferences.$scheduleStopMinutes.map { TorrentService.scheduleTimeString($0) }.eraseToAnyPublisher()) { [unowned self] in
                textInput(title: PreferencesViewModel.scheduleStopTitle, message: PreferencesViewModel.scheduleTimeHint, placeholder: "07:00", defaultValue: TorrentService.scheduleTimeString(preferences.scheduleStopMinutes), type: .numbersAndPunctuation) { [unowned self] res in
                    dismissSelection.send()
                    guard let res, let minutes = TorrentService.scheduleMinutes(from: res) else { return }
                    preferences.scheduleStopMinutes = minutes
                }
            })
            PRButtonViewModel(with: .init(title: PreferencesViewModel.scheduleAutomationTitle, value: Just("").eraseToAnyPublisher(), selectAction: { [unowned self] in
                dismissSelection.send()
                showAutomationSetup()
            }))
        })

        sections.append(.init(id: "busyNetwork", header: BusyNetworkText.header, footer: BusyNetworkText.footer) {
            PRSwitchViewModel(with: .init(title: BusyNetworkText.enabled, value: preferences.$isBusyNetworkLimitEnabled.binding))
            PRButtonViewModel(with: .init(title: BusyNetworkText.deviceLimit, value: preferences.$busyNetworkDeviceLimit.map { "\($0)" }.eraseToAnyPublisher()) { [unowned self] in
                textInput(title: BusyNetworkText.deviceLimit, message: BusyNetworkText.deviceLimitHint, placeholder: "6", defaultValue: "\(preferences.busyNetworkDeviceLimit)", type: .numberPad) { [unowned self] res in
                    dismissSelection.send()
                    guard let res, let value = Int(res), value > 0 else { return }
                    preferences.busyNetworkDeviceLimit = value
                }
            })
            PRButtonViewModel(with: .init(title: BusyNetworkText.download, value: preferences.$busyNetworkMaxDownloadSpeed.map { $0 == 0 ? %"preferences.speedLimits.unlimited" : UInt64($0).bitrateToHumanReadable }.eraseToAnyPublisher()) { [unowned self] in
                textInput(title: BusyNetworkText.download, message: %"preferences.speedLimits.hint", placeholder: %"preferences.speedLimits.unlimited", defaultValue: "\(preferences.busyNetworkMaxDownloadSpeed / 1024)", type: .numberPad) { [unowned self] res in
                    dismissSelection.send()
                    guard let res else { return }
                    preferences.busyNetworkMaxDownloadSpeed = (UInt(res) ?? 0).multipliedReportingOverflow(by: 1024).partialValue
                }
            })
            PRButtonViewModel(with: .init(title: BusyNetworkText.upload, value: preferences.$busyNetworkMaxUploadSpeed.map { $0 == 0 ? %"preferences.speedLimits.unlimited" : UInt64($0).bitrateToHumanReadable }.eraseToAnyPublisher()) { [unowned self] in
                textInput(title: BusyNetworkText.upload, message: %"preferences.speedLimits.hint", placeholder: %"preferences.speedLimits.unlimited", defaultValue: "\(preferences.busyNetworkMaxUploadSpeed / 1024)", type: .numberPad) { [unowned self] res in
                    dismissSelection.send()
                    guard let res else { return }
                    preferences.busyNetworkMaxUploadSpeed = (UInt(res) ?? 0).multipliedReportingOverflow(by: 1024).partialValue
                }
            })
            PRButtonViewModel(with: .init(id: "busyNetworkDevices", title: BusyNetworkText.devices, value: BusyNetworkService.shared.statusPublisher, accessories: [.disclosureIndicator()]) { [unowned self] in
                navigate(to: BusyNetworkDevicesViewModel.self, by: .show)
            })
        })

        sections.append(.init(id: "torrentQueueLimits", header: %"preferences.queueLimits") {
            PRButtonViewModel(with: .init(title: %"preferences.queueLimits.active", value: preferences.$maxActiveTorrents.map { $0 == 0 ? %"preferences.speedLimits.unlimited" : "\($0)" }.eraseToAnyPublisher()) { [unowned self] in
                textInput(title: %"preferences.queueLimits.active", placeholder: %"preferences.speedLimits.unlimited", defaultValue: "\(preferences.maxActiveTorrents)", type: .numberPad) { [unowned self] res in
                    dismissSelection.send()
                    guard let res else { return }
                    preferences.maxActiveTorrents = Int(res) ?? 0
                }
            })
            PRButtonViewModel(with: .init(title: %"preferences.queueLimits.downloading", value: preferences.$maxDownloadingTorrents.map { $0 == 0 ? %"preferences.speedLimits.unlimited" : "\($0)" }.eraseToAnyPublisher()) { [unowned self] in
                textInput(title: %"preferences.queueLimits.downloading", placeholder: %"preferences.speedLimits.unlimited", defaultValue: "\(preferences.maxDownloadingTorrents)", type: .numberPad) { [unowned self] res in
                    dismissSelection.send()
                    guard let res else { return }
                    preferences.maxDownloadingTorrents = Int(res) ?? 0
                }
            })
            PRButtonViewModel(with: .init(title: PreferencesViewModel.slowThresholdTitle, value: preferences.$slowTorrentThreshold.map { $0 <= 0 ? PreferencesViewModel.slowThresholdOff : "\($0) KB/s" }.eraseToAnyPublisher()) { [unowned self] in
                textInput(title: PreferencesViewModel.slowThresholdTitle, message: PreferencesViewModel.slowThresholdMessage, placeholder: PreferencesViewModel.slowThresholdOff, defaultValue: "\(preferences.slowTorrentThreshold)", type: .numberPad) { [unowned self] res in
                    dismissSelection.send()
                    guard let res else { return }
                    preferences.slowTorrentThreshold = max(0, Int(res) ?? 0)
                }
            })
            PRButtonViewModel(with: .init(title: %"preferences.queueLimits.uploading", value: preferences.$maxUploadingTorrents.map { $0 == 0 ? %"preferences.speedLimits.unlimited" : "\($0)" }.eraseToAnyPublisher()) { [unowned self] in
                textInput(title: %"preferences.queueLimits.uploading", placeholder: %"preferences.speedLimits.unlimited", defaultValue: "\(preferences.maxUploadingTorrents)", type: .numberPad) { [unowned self] res in
                    dismissSelection.send()
                    guard let res else { return }
                    preferences.maxUploadingTorrents = Int(res) ?? 0
                }
            })
        })

        sections.append(.init(id: "speed limits", header: %"preferences.speedLimits") {
            PRButtonViewModel(with: .init(title: %"preferences.speedLimits.download", value: preferences.$maxDownloadSpeed.map { $0 == 0 ? %"preferences.speedLimits.unlimited" : UInt64($0).bitrateToHumanReadable }.eraseToAnyPublisher()) { [unowned self] in
                textInput(title: %"preferences.speedLimits.download", message: %"preferences.speedLimits.hint", placeholder: %"preferences.speedLimits.unlimited", defaultValue: "\(preferences.maxDownloadSpeed / 1024)", type: .numberPad) { [unowned self] res in
                    dismissSelection.send()
                    guard let res else { return }
                    preferences.maxDownloadSpeed = (UInt(res) ?? 0).multipliedReportingOverflow(by: 1024).partialValue
                }
            })
            PRButtonViewModel(with: .init(title: %"preferences.speedLimits.upload", value: preferences.$maxUploadSpeed.map { $0 == 0 ? %"preferences.speedLimits.unlimited" : UInt64($0).bitrateToHumanReadable }.eraseToAnyPublisher()) { [unowned self] in
                textInput(title: %"preferences.speedLimits.upload", message: %"preferences.speedLimits.hint", placeholder: %"preferences.speedLimits.unlimited", defaultValue: "\(preferences.maxUploadSpeed / 1024)", type: .numberPad) { [unowned self] res in
                    dismissSelection.send()
                    guard let res else { return }
                    preferences.maxUploadSpeed = (UInt(res) ?? 0).multipliedReportingOverflow(by: 1024).partialValue
                }
            })
        })

        sections.append(.init(id: "filesharing", header: .init(%"preferences.sharing"), footer: webServerService.connectionHint) {
            PRSwitchViewModel(with: .init(id: "filesharingswitch", title: %"common.enable", value: preferences.$isFileSharingEnabled.binding))
            PRButtonViewModel(with: .init(id: "filesharingbutton", title: %"preferences", accessories: [.disclosureIndicator()]) { [unowned self] in
                navigate(to: FileSharingPreferencesViewModel.self, by: .show)
            })
            PRButtonViewModel(with: .init(id: "shizukubutton", title: String(localized: "shizuku.title", defaultValue: "Android TV (Shizuku)"), accessories: [.disclosureIndicator()]) { [unowned self] in
                navigate(to: ShizukuPreferencesViewModel.self, by: .show)
            })
        })

        sections.append(.init(id: "network", header: %"preferences.network") {
            PRButtonViewModel(with: .init(title: %"preferences.network.proxy", accessories: [.disclosureIndicator()]) { [unowned self] in
                navigate(to: ProxyPreferencesViewModel.self, by: .show)
            })
            PRButtonViewModel(with: .init(title: %"preferences.network.trackers", accessories: [.disclosureIndicator()]) { [unowned self] in
                navigate(to: TrackersListPreferencesViewModel.self, by: .show)
            })
            PRButtonViewModel(with: .init(title: %"preferences.network.connection", accessories: [.disclosureIndicator()]) { [unowned self] in
                navigate(to: ConnectionPreferencesViewModel.self, by: .show)
            })
        })

        sections.append(.init(id: "notifications", header: %"preferences.notifications") {
            PRSwitchViewModel(with: .init(title: %"preferences.notifications.download", value: preferences.$isDownloadNotificationsEnabled.binding))

            // Finish seeding automatically is not possible for now
//            PRSwitchViewModel(with: .init(title: %"preferences.notifications.seed", value: preferences.$isSeedNotificationsEnabled.binding))
        })

        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"
        let libtorrentVersion = TorrentService.version
        let version = "iTorrent: v\(appVersion)-\(appBuild) | LibTorrent: v\(libtorrentVersion)"
        sections.append(.init(id: "version", header: %"preferences.version", footer: version, style: .insetGrouped) {
            PRButtonViewModel(with: .init(title: %"preferences.version.github", value: Just(%"common.open").eraseToAnyPublisher(), selectAction: { [unowned self] in
                UIApplication.shared.open(.init(string: "https://github.com/XITRIX/iTorrent")!)
                dismissSelection.send()
            }))
        })

        sections.append(.init(id: "donations", header: %"preferences.donations") {
            PRButtonViewModel(with: .init(title: %"preferences.donations.patreon", accessories: [.disclosureIndicator()]) { [unowned self] in
                navigate(to: PatreonPreferencesViewModel.self, by: .show)
            })
        })
    }

    func uiAction(from interfaceStyle: UIUserInterfaceStyle) -> UIAction {
        UIAction(title: interfaceStyle.name, state: preferences.appAppearance == interfaceStyle ? .on : .off) { [unowned self] _ in
            updateAppearance(with: interfaceStyle)
        }
    }

    func uiAction(from backgroundMode: BackgroundService.Mode) -> UIAction {
        UIAction(title: backgroundMode.name, state: preferences.backgroundMode == backgroundMode ? .on : .off) { [preferences] _ in
            preferences.backgroundMode = backgroundMode
        }
    }

    func updateAppearance(with interfaceStyle: UIUserInterfaceStyle) {
        guard let vc = navigationService?(),
              let window = vc.view.window
        else { // Dirty way to access VC
            preferences.appAppearance = interfaceStyle
            return
        }

        let currentAppTheme = window.traitCollection.userInterfaceStyle
        let currentDeviceTheme = window.windowScene!.traitCollection.userInterfaceStyle

        let animationNeeded: Bool
        if interfaceStyle == .unspecified {
            animationNeeded = currentAppTheme != currentDeviceTheme
        } else {
            animationNeeded = currentAppTheme != interfaceStyle
        }

        guard animationNeeded else {
            preferences.appAppearance = interfaceStyle
            return
        }

        window.isUserInteractionEnabled = false
        DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.2) { [self] in
            CircularAnimation.animate(startingPoint: .init(x: window.frame.width / 2, y: -60)) {
                preferences.appAppearance = interfaceStyle
            } completion: {
                window.isUserInteractionEnabled = true
            }
        }
    }
}

private extension UIUserInterfaceStyle {
    var name: String {
        switch self {
        case .unspecified:
            return %"preferences.appearance.theme.system"
        case .light:
            return %"preferences.appearance.theme.light"
        case .dark:
            return %"preferences.appearance.theme.dark"
        @unknown default:
            assertionFailure("Unregistered \(Self.self) enum value is not allowed: \(self)")
            return ""
        }
    }
}

private extension BackgroundService.Mode {
    var name: String {
        switch self {
        case .audio:
            return %"preferences.background.mode.audio"
        case .location:
            return %"preferences.background.mode.location"
        }
    }
}

// MARK: - Slow torrents
private extension PreferencesViewModel {
    static var slowThresholdTitle: String {
        String(localized: "preferences.queueLimits.slowThreshold", defaultValue: "Slow torrent speed")
    }

    static var slowThresholdOff: String {
        String(localized: "preferences.queueLimits.slowThreshold.off", defaultValue: "Off")
    }

    static var slowThresholdMessage: String {
        String(localized: "preferences.queueLimits.slowThreshold.message", defaultValue: "In KB/s. Downloads slower than this don't take a download slot, so the next queued torrent starts next to them. They keep running and take a slot again if they speed up. 0 turns this off.")
    }
}

// MARK: - Schedule
private extension PreferencesViewModel {
    /// iOS doesn't let apps create automations, so show the steps with the
    /// user's start time and open the Shortcuts app.
    func showAutomationSetup() {
        let time = TorrentService.scheduleTimeString(preferences.scheduleStartMinutes)
        let message = String(localized: "preferences.schedule.automation.steps", defaultValue: """
        In the Shortcuts app:

        1. Open the Automation tab and tap +
        2. Choose Time of Day
        3. Set \(time), Daily, and Run Immediately
        4. Tap Next, then New Blank Automation
        5. Add "Check RSS Feeds" (optional), then "Start Scheduled Torrents" (search iTorrent)
        6. Tap Done

        iTorrent will then start your downloads at \(time) every day, even when the phone is locked.
        """)

        alert(title: PreferencesViewModel.scheduleAutomationTitle, message: message, actions: [
            .init(title: String(localized: "common.cancel"), style: .cancel),
            .init(title: String(localized: "preferences.schedule.automation.open", defaultValue: "Open Shortcuts"), style: .default, isPrimary: true, action: {
                guard let url = URL(string: "shortcuts://") else { return }
                UIApplication.shared.open(url)
            })
        ])
    }

    static var scheduleAutomationTitle: String {
        String(localized: "preferences.schedule.automation", defaultValue: "Set Up Automation…")
    }

    static var scheduleHeader: String {
        String(localized: "preferences.schedule", defaultValue: "Schedule")
    }

    static var scheduleEnabledTitle: String {
        String(localized: "preferences.schedule.enabled", defaultValue: "Daily Schedule")
    }

    static var scheduleStartTitle: String {
        String(localized: "preferences.schedule.start", defaultValue: "Start Time")
    }

    static var scheduleStopTitle: String {
        String(localized: "preferences.schedule.stop", defaultValue: "Stop Time")
    }

    static var scheduleTimeHint: String {
        String(localized: "preferences.schedule.timeHint", defaultValue: "24-hour time, for example 01:00 or 23:30")
    }

    static var scheduleFooter: String {
        String(localized: "preferences.schedule.footer", defaultValue: "Every day at the start time, all paused torrents that aren't finished start (following the queue limits). At the stop time, all torrents pause. You can still start torrents manually at any time. iOS can't wake iTorrent by itself: tap Set Up Automation to add a Shortcuts automation so downloads always start on time.")
    }
}

// MARK: - Busy network
private enum BusyNetworkText {
    static var header: String {
        String(localized: "preferences.busyNetwork", defaultValue: "Busy Network")
    }

    static var enabled: String {
        String(localized: "preferences.busyNetwork.enabled", defaultValue: "Limit Speed When Busy")
    }

    static var deviceLimit: String {
        String(localized: "preferences.busyNetwork.deviceLimit", defaultValue: "Device Limit")
    }

    static var deviceLimitHint: String {
        String(localized: "preferences.busyNetwork.deviceLimit.hint", defaultValue: "Speed is limited when at least this many other devices are on your Wi-Fi.")
    }

    static var download: String {
        String(localized: "preferences.busyNetwork.download", defaultValue: "Limited Download Speed")
    }

    static var upload: String {
        String(localized: "preferences.busyNetwork.upload", defaultValue: "Limited Upload Speed")
    }

    static var devices: String {
        String(localized: "preferences.busyNetwork.devices", defaultValue: "Devices")
    }

    static var footer: String {
        String(localized: "preferences.busyNetwork.footer", defaultValue: "Outside your schedule window, when your Wi-Fi has at least this many other devices, iTorrent uses the limited speeds. Inside the schedule window it always uses full speed. The network is checked every 3 minutes while something is downloading or seeding.")
    }
}
