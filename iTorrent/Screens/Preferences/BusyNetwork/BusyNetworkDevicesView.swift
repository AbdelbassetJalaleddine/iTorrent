//
//  BusyNetworkDevicesView.swift
//  iTorrent
//
//  Shows the devices found on the Wi-Fi network, lets the user choose which
//  ones count towards the busy-network limit, and rescan on demand.
//

import Combine
import MvvmFoundation
import SwiftUI

class BusyNetworkDevicesViewModel: BaseViewModel, ObservableObject, @unchecked Sendable {
    let service = BusyNetworkService.shared
    private var cancellable: AnyCancellable?

    required init() {
        super.init()
        cancellable = service.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    func rescan() {
        Task { await service.scanNow() }
    }
}

struct BusyNetworkDevicesView<VM: BusyNetworkDevicesViewModel>: MvvmSwiftUIViewProtocol {
    @ObservedObject var viewModel: VM
    var title: String = String(localized: "busyNetwork.devices.title", defaultValue: "Devices on Wi-Fi")

    init(viewModel: VM) {
        self.viewModel = viewModel
    }

    private var service: BusyNetworkService { viewModel.service }

    var body: some View {
        List {
            Section {
                summaryRow
                Button {
                    viewModel.rescan()
                } label: {
                    Label {
                        Text(verbatim: String(localized: "busyNetwork.devices.scan", defaultValue: "Scan Now"))
                    } icon: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(service.isScanning)
            } footer: {
                Text(verbatim: String(localized: "busyNetwork.devices.footer", defaultValue: "Your iPhone and the router are not counted. Devices that are asleep may not show up. Turn off \"Count\" for anything you don't want counted, like a device your router doesn't list."))
            }

            if let failure = service.lastScanFailure {
                Section {
                    Label {
                        Text(verbatim: failure)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            } else if service.lastScanDate != nil, service.devices.isEmpty, !service.isScanning {
                Section {
                    Text(verbatim: String(localized: "busyNetwork.devices.none", defaultValue: "No devices found. If this is wrong, allow Local Network for iTorrent in Settings › Privacy & Security › Local Network."))
                        .foregroundStyle(.secondary)
                }
            }

            if !service.countedDevices.isEmpty {
                Section {
                    ForEach(service.countedDevices) { deviceRow($0) }
                } header: {
                    Text(verbatim: String(localized: "busyNetwork.devices.counted", defaultValue: "Counted") + " (\(service.countedDevices.count))")
                }
            }

            if !service.ignoredDevices.isEmpty {
                Section {
                    ForEach(service.ignoredDevices) { deviceRow($0) }
                } header: {
                    Text(verbatim: String(localized: "busyNetwork.devices.ignored", defaultValue: "Not counted") + " (\(service.ignoredDevices.count))")
                }
            }
        }
        .refreshable {
            await service.scanNow()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    viewModel.rescan()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(service.isScanning)
            }
        }
    }

    @ViewBuilder
    private var summaryRow: some View {
        if service.isScanning {
            HStack(spacing: 12) {
                ProgressView()
                Text(verbatim: String(localized: "busyNetwork.status.scanning", defaultValue: "Scanning…"))
            }
        } else if let date = service.lastScanDate {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: summaryText)
                    .font(.headline)
                HStack(spacing: 4) {
                    Text(verbatim: String(localized: "busyNetwork.devices.lastScan", defaultValue: "Last scan"))
                    Text(date, style: .relative)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        } else {
            Text(verbatim: String(localized: "busyNetwork.status.notScanned", defaultValue: "Not scanned yet"))
        }
    }

    private var summaryText: String {
        let count = service.countedDevices.count
        let limit = PreferencesStorage.shared.busyNetworkDeviceLimit
        var text = String(localized: "busyNetwork.devices.summary", defaultValue: "\(count) devices counted (limit \(limit))")
        if !PreferencesStorage.shared.isBusyNetworkLimitEnabled {
            text += " · " + String(localized: "busyNetwork.devices.off", defaultValue: "rule is off")
        } else if service.isInsideScheduleWindow {
            text += " · " + String(localized: "busyNetwork.status.schedule", defaultValue: "schedule, full speed")
        } else {
            text += " · " + (service.isLimitActive
                ? String(localized: "busyNetwork.status.limited", defaultValue: "limited speed")
                : String(localized: "busyNetwork.status.full", defaultValue: "full speed"))
        }
        return text
    }

    private func deviceRow(_ device: ScannedDevice) -> some View {
        Toggle(isOn: Binding(
            get: { service.isCounted(device) },
            set: { service.setCounted($0, for: device) }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: device.displayName)
                Text(verbatim: details(of: device))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func details(of device: ScannedDevice) -> String {
        let methods = ScannedDevice.Method.allCases
            .filter { device.methods.contains($0) }
            .map { method -> String in
                switch method {
                case .ping: return String(localized: "busyNetwork.method.ping", defaultValue: "ping")
                case .bonjour: return String(localized: "busyNetwork.method.bonjour", defaultValue: "Bonjour")
                case .port: return String(localized: "busyNetwork.method.port", defaultValue: "open port")
                }
            }
            .joined(separator: ", ")
        var parts: [String] = []
        if device.name != nil { parts.append(device.ip) }
        parts.append(methods)
        return parts.joined(separator: " · ")
    }
}
