//
//  PreferencesStorage.swift
//  iTorrent
//
//  Created by Daniil Vinogradov on 07/11/2023.
//

import Combine
import Foundation
import LibTorrent
import MvvmFoundation
import UIKit
import Network

class PreferencesStorage: Resolvable {
    private init() {
        #if !IS_SUPPORT_LOCATION_BG && !os(tvOS)
        // Location mode is not allowed by Apple policy
        backgroundMode = .audio
        #endif

        // Sanity check for defaultStorage if something went wrong
        if defaultStorage != nil, !storageScopes.contains(where: { $0.key == defaultStorage }) { defaultStorage = nil }

        // Fix sorting array in case new status appeared
        if torrentListGroupsSortingArray.count != Self.defaultTorrentListGroupsSortingArray.count {
            torrentListGroupsSortingArray = Self.defaultTorrentListGroupsSortingArray
        }

        // TODO: REMOVE LATER!!!
        isStorageRulesAccepted = false


    }

    private var disposeBag: [AnyCancellable] = []
    static let shared = PreferencesStorage()

    static let defaultTorrentListGroupsSortingArray: [TorrentHandle.State] = [
        .checkingFiles,
        .downloadingMetadata,
        .downloading,
        .seeding,
        .finished,
        .checkingResumeData,
        .paused,
        .storageError
    ]

    @UserDefaultItem("torrentDefaultStorage", nil) var defaultStorage: UUID?
    @UserDefaultItem("torrentIsStorageRulesAccepted", false) var isStorageRulesAccepted: Bool
    @UserDefaultItem("torrentStorageScopes", [:]) var storageScopes: [UUID: StorageModel]

    #if !os(tvOS)
    @UserDefaultItem("torrentListSortType", .alphabetically) var torrentListSortType: TorrentListViewModel.Sort
    #endif
    @UserDefaultItem("torrentListSortReverced", false) var torrentListSortReverced: Bool
    @UserDefaultItem("torrentListIsGroubedByState", false) var torrentListGroupedByState: Bool

    @UserDefaultItem("torrentListGroupsSortingArray", PreferencesStorage.defaultTorrentListGroupsSortingArray)
    var torrentListGroupsSortingArray: [TorrentHandle.State]

    @UserDefaultItem("preferencesAllocateMemory", false) var allocateMemory: Bool

    @UserDefaultItem("preferencesStopSeedingOnFinish", false) var stopSeedingOnFinish: Bool

    @UserDefaultItem("preferencesMaxActiveTorrents", 4) var maxActiveTorrents: Int
    @UserDefaultItem("preferencesMaxDownloadingTorrents", 3) var maxDownloadingTorrents: Int
    @UserDefaultItem("preferencesMaxUploadingTorrents", 3) var maxUploadingTorrents: Int
    /// KB/s. Downloads slower than this do not take a queue slot. 0 = off.
    @UserDefaultItem("preferencesSlowTorrentThreshold", 10) var slowTorrentThreshold: Int

    // Daily schedule (times are minutes since midnight)
    @UserDefaultItem("preferencesScheduleEnabled", false) var isScheduleEnabled: Bool
    @UserDefaultItem("preferencesScheduleStart", 60) var scheduleStartMinutes: Int
    @UserDefaultItem("preferencesScheduleStop", 420) var scheduleStopMinutes: Int
    @UserDefaultItem("preferencesScheduleHandledStart", nil) var scheduleHandledStart: Date?
    @UserDefaultItem("preferencesScheduleHandledStop", nil) var scheduleHandledStop: Date?
    @UserDefaultItem("preferencesScheduleSavedOrder", []) var scheduleSavedOrder: [String]

    // Busy network: outside the schedule window, limit speed when the Wi-Fi
    // has at least `busyNetworkDeviceLimit` other devices (speeds in bytes/s)
    @UserDefaultItem("preferencesBusyNetworkEnabled", false) var isBusyNetworkLimitEnabled: Bool
    @UserDefaultItem("preferencesBusyNetworkDeviceLimit", 6) var busyNetworkDeviceLimit: Int
    @UserDefaultItem("preferencesBusyNetworkDownload", 500 * 1024) var busyNetworkMaxDownloadSpeed: UInt
    @UserDefaultItem("preferencesBusyNetworkUpload", 100 * 1024) var busyNetworkMaxUploadSpeed: UInt
    @UserDefaultItem("preferencesBusyNetworkIgnored", []) var busyNetworkIgnoredDevices: [String]
    /// Not saved: true while the busy-network limit is applied (set by BusyNetworkService)
    let isBusyNetworkLimitActive = CurrentValueSubject<Bool, Never>(false)

    @UserDefaultItem("preferencesMaxUploadSpeed", 0) var maxUploadSpeed: UInt
    @UserDefaultItem("preferencesMaxDownloadSpeed", 0) var maxDownloadSpeed: UInt

    @UserDefaultItem("preferencesTrackersAutoaddingEnabled", false) var isTrackersAutoaddingEnabled: Bool

    @UserDefaultItem("preferencesIsCellularEnabled", false) var isCellularEnabled: Bool
    @UserDefaultItem("preferencesUseAllAvailableInterfaces", false) var useAllAvailableInterfaces: Bool

    @UserDefaultItem("preferencesConnectionDht", true) var isDhtEnabled: Bool
    @UserDefaultItem("preferencesConnectionLsd", true) var isLsdEnabled: Bool
    @UserDefaultItem("preferencesConnectionUtp", true) var isUtpEnabled: Bool
    @UserDefaultItem("preferencesConnectionUpnp", true) var isUpnpEnabled: Bool
    @UserDefaultItem("preferencesConnectionNatPmp", true) var isNatEnabled: Bool

    @UserDefaultItem("preferencesEncryptionPolicy", .enabled) var encryptionPolicy: Session.Settings.EncryptionPolicy
    @UserDefaultItem("preferencesValidateHttpsTrackers", true) var validateHttpsTrackers: Bool


    @UserDefaultItem("preferencesUseDefaultPort", true) var useDefaultPort: Bool
    @UserDefaultItem("preferencesPort", 6881) var port: Int
    @UserDefaultItem("preferencesPortBindRetries", 10) var portBindRetries: Int

    @UserDefaultItem("preferencesProxyType", .none) var proxyType: Session.Settings.ProxyType
    @UserDefaultItem("preferencesProxyHostname", "") var proxyHostname: String
    @UserDefaultItem("preferencesProxyHostPort", 8080) var proxyHostPort: Int
    @UserDefaultItem("preferencesProxyAuthRequired", false) var proxyAuthRequired: Bool
    @UserDefaultItem("preferencesProxyUsername", "") var proxyUsername: String
    @UserDefaultItem("preferencesProxyPassword", "") var proxyPassword: String
    @UserDefaultItem("preferencesProxyPeerConnections", true) var proxyPeerConnections: Bool

    #if !os(tvOS)
    @UserDefaultItem("preferencesApplicationAppearance", .unspecified) var appAppearance: UIUserInterfaceStyle
    @NSUserDefaultItem("preferencesTintColor", .accent) var tintColor: UIColor
    #endif

    @UserDefaultItem("preferencesNotificationsDownload", true) var isDownloadNotificationsEnabled: Bool
    @UserDefaultItem("preferencesNotificationsSeed", true) var isSeedNotificationsEnabled: Bool

    #if !os(tvOS)
    @UserDefaultItem("preferencesBackgroundDownloadEnabled", true) var isBackgroundDownloadEnabled: Bool
    @UserDefaultItem("preferencesBackgroundMode", .audio) var backgroundMode: BackgroundService.Mode
    @UserDefaultItem("preferencesBackgroundAllowSeeding", false) var isBackgroundSeedingEnabled: Bool
    @UserDefaultItem("preferencesBackgroundLocationIndicator", false) var isBackgroundLocationIndicatorEnabled: Bool
    #endif

    @UserDefaultItem("preferencesIsFileSharingEnabled", false) var isFileSharingEnabled: Bool
    @UserDefaultItem("preferencesIsWebServerEnabled", false) var isWebServerEnabled: Bool
    @UserDefaultItem("preferencesIsWebDavServerEnabled", false) var isWebDavServerEnabled: Bool
    @UserDefaultItem("preferencesWebServerPort", 80) var webServerPort: Int
    @UserDefaultItem("preferencesWebDavServerPort", 81) var webDavServerPort: Int
    @UserDefaultItem("preferencesWebServerLogin", "") var webServerLogin: String
    @UserDefaultItem("preferencesWebServerPassword", "") var webServerPassword: String

    #if !os(tvOS)
    @UserDefaultItem("preferencesPatreonAccount", nil) var patreonAccount: PatreonAccount?
    @UserDefaultItem("preferencesPatreonToken", nil) var patreonToken: PatreonToken?
    @UserDefaultItem("preferencesPatreonCredentials", nil) var patreonCredentials: PatreonCredentials?
    @UserDefaultItem("preferencesPatreonSupporters", []) var patreonSupporters: [Supporter]
    #endif

    @UserDefaultItem("initialSetupCellularPassed", false) var initialSetupCellularPassed: Bool

    var settingsUpdatePublisher: AnyPublisher<Void, Never> {
        Just<Void>(())
            .combineLatest($maxActiveTorrents)
            .combineLatest($maxDownloadingTorrents)
            .combineLatest($maxUploadingTorrents)
            .combineLatest($maxUploadSpeed)
            .combineLatest($maxDownloadSpeed)
            .combineLatest($isDhtEnabled)
            .combineLatest($isLsdEnabled)
            .combineLatest($isUtpEnabled)
            .combineLatest($isUpnpEnabled)
            .combineLatest($isNatEnabled)
            .combineLatest($encryptionPolicy)
            .combineLatest($validateHttpsTrackers)
            .combineLatest($useDefaultPort)
            .combineLatest($port)
            .combineLatest($portBindRetries)
            .combineLatest($proxyType)
            .combineLatest($proxyHostname)
            .combineLatest($proxyHostPort)
            .combineLatest($proxyAuthRequired)
            .combineLatest($proxyUsername)
            .combineLatest($proxyPassword)
            .combineLatest($proxyPeerConnections)
            .combineLatest($useAllAvailableInterfaces)
            .combineLatest(isBusyNetworkLimitActive.removeDuplicates())
            .combineLatest($busyNetworkMaxDownloadSpeed)
            .combineLatest($busyNetworkMaxUploadSpeed)
            .map { _ in /* ignore result */ }
            .eraseToAnyPublisher()
    }
}

extension Session.Settings {
    static func fromPreferences(interfaceNames: [String]) -> Self {
        let settings = Self()
        let preferences = PreferencesStorage.shared

        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        settings.agentName = "iTorrent/\(appVersion)"
        settings.peerFingerprint = peerFingerprint(for: appVersion)

        settings.maxActiveTorrents = preferences.maxActiveTorrents
        settings.maxDownloadingTorrents = preferences.maxDownloadingTorrents
        settings.maxUploadingTorrents = preferences.maxUploadingTorrents

        settings.maxUploadSpeed = preferences.maxUploadSpeed
        settings.maxDownloadSpeed = preferences.maxDownloadSpeed
        if preferences.isBusyNetworkLimitActive.value {
            // Busy network: use the lower of the normal and the busy limit (0 = unlimited)
            settings.maxUploadSpeed = lowerLimit(preferences.maxUploadSpeed, preferences.busyNetworkMaxUploadSpeed)
            settings.maxDownloadSpeed = lowerLimit(preferences.maxDownloadSpeed, preferences.busyNetworkMaxDownloadSpeed)
        }

        settings.isDhtEnabled = preferences.isDhtEnabled
        settings.isLsdEnabled = preferences.isLsdEnabled
        settings.isUtpEnabled = preferences.isUtpEnabled
        settings.isUpnpEnabled = preferences.isUpnpEnabled
        settings.isNatEnabled = preferences.isNatEnabled

        settings.encryptionPolicy = preferences.encryptionPolicy
        settings.validateHttpsTrackers = preferences.validateHttpsTrackers

        settings.port = preferences.useDefaultPort ? 6881 : preferences.port
        settings.portBindRetries = preferences.portBindRetries

        settings.proxyType = preferences.proxyType
        settings.proxyHostname = preferences.proxyHostname
        settings.proxyHostPort = preferences.proxyHostPort
        settings.proxyAuthRequired = preferences.proxyAuthRequired
        settings.proxyUsername = preferences.proxyUsername
        settings.proxyPassword = preferences.proxyPassword
        settings.proxyPeerConnections = preferences.proxyPeerConnections

        // Listen on the IP addresses of the allowed networks: the primary one
        // (Wi-Fi when it is connected), or all of them if the user chose so.
        // Not on device names (en0, pdp_ip0...): libtorrent on iOS then treats
        // those sockets as unable to reach the internet over UDP, so DHT never
        // starts, UDP trackers are never contacted and uTP peers can't connect
        // (torrents stay at 0 B/s). Not on 0.0.0.0 either: that also listens
        // on cellular, and peers would download over cellular while it is off.
        let names = preferences.useAllAvailableInterfaces ? interfaceNames : Array(interfaceNames.prefix(1))
        let addresses = NetworkMonitoringService.routableAddresses(of: names)
        if addresses.isEmpty {
            // No allowed network (offline, or only cellular while cellular is
            // not allowed): keep libtorrent off the network.
            settings.outgoingInterfaces = "lo0"
            settings.listenInterfaces = "lo0:\(settings.port)"
        } else {
            settings.outgoingInterfaces = ""
            settings.listenInterfaces = addresses
                .map { $0.contains(":") ? "[\($0)]:\(settings.port)" : "\($0):\(settings.port)" }
                .joined(separator: ",")
        }

        print("--- \(settings.listenInterfaces)")

        return settings
    }

    private static func lowerLimit(_ first: UInt, _ second: UInt) -> UInt {
        if first == 0 { return second }
        if second == 0 { return first }
        return min(first, second)
    }

    private static func peerFingerprint(for version: String) -> String {
        var components = version.split(separator: ".").prefix(4).map { component in
            let numericPrefix = component.prefix { $0.isNumber }
            return min(Int(numericPrefix) ?? 0, 35)
        }
        components.append(contentsOf: repeatElement(0, count: 4 - components.count))

        let versionCharacters = components.map { value -> Character in
            if value < 10 {
                return Character(String(value))
            }
            return Character(UnicodeScalar(65 + value - 10)!)
        }

        return "-IT\(String(versionCharacters))-"
    }
}
