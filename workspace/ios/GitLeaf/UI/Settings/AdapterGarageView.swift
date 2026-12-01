import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct NearbyDeviceList: View {
    @EnvironmentObject var vm: GitLeafViewModel

    var body: some View {
        ForEach(vm.nearbyDevices) { device in
            Button {
                vm.connectDiscovered(device.id)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name)
                            .font(.subheadline.weight(.semibold))
                        Text(device.matched ? "Known adapter" : "Tap to connect this device")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(device.rssi)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct AdapterGarageView: View {
    @EnvironmentObject var vm: GitLeafViewModel

    var body: some View {
        NavigationStack {
            List {
                Section("About") {
                    LabeledContent("Version", value: AppBuildInfo.current.display)
                    LabeledContent("Build", value: AppBuildInfo.current.buildNumber)
                    LabeledContent("Commit", value: AppBuildInfo.current.gitCommit)
                    #if canImport(UIKit)
                    LabeledContent("iOS", value: UIDevice.current.systemVersion)
                    LabeledContent("Device", value: UIDevice.current.model)
                    #endif
                }

                Section("Known limitations") {
                    ForEach(KnownLimitations.items, id: \.self) { item in
                        Text(item)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Connection Status") {
                    HStack {
                        Label(vm.isConnected ? "Connected (\(vm.adapterTier.rawValue))" : "Disconnected",
                              systemImage: vm.isConnected ? "checkmark.circle.fill" : "bolt.slash")
                            .foregroundStyle(vm.isConnected ? .mint : .secondary)
                        Spacer()
                        if vm.isConnected {
                            Button("Disconnect", role: .destructive) {
                                vm.disconnect()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    if let warning = vm.adapterWarning {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                if vm.demoEnabled { DemoModeBanner() }
                Toggle("Not listed? Scan all Bluetooth devices", isOn: $vm.scanAllBluetooth)
                if vm.hasSavedBluetoothAdapter {
                    Button("Forget adapter", role: .destructive) {
                        vm.forgetSavedAdapter()
                    }
                }
                if !vm.nearbyDevices.isEmpty {
                    Section("Nearby Bluetooth devices") {
                        NearbyDeviceList()
                    }
                }
                Toggle("Demo mode", isOn: Binding(
                    get: { vm.demoEnabled },
                    set: { enabled in Task { await vm.setDemoEnabled(enabled) } }
                ))
                if vm.selectedAdapter?.transport == .wifiTCP {
                Section("Wi-Fi OBD2 Endpoint") {
                    HStack {
                        Text("Host IP")
                        Spacer()
                        TextField("192.168.0.10", text: $vm.wifiHost)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numbersAndPunctuation)
                    }
                    HStack {
                        Text("TCP Port")
                        Spacer()
                        TextField("35000", text: $vm.wifiPort)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numberPad)
                    }
                }
                }

                Section("My Nissan Leaf Garage") {
                    Picker("Leaf Model / Battery", selection: $vm.selectedGeneration) {
                        ForEach(LeafGeneration.allCases) { gen in
                            Text(gen.displayName).tag(gen)
                        }
                    }
                    .onChange(of: vm.selectedGeneration) { _, _ in
                        if vm.demoEnabled || vm.isConnected {
                            vm.refreshTelemetry()
                        }
                    }
                }

                Section("Supported Market OBD2 Adapters") {
                    ForEach(AdapterCatalog.all) { adapter in
                        Button {
                            if adapter.transport == .virtual {
                                Task { await vm.setDemoEnabled(true) }
                            } else {
                                vm.selectedAdapter = adapter
                                Task { await vm.connectSelectedAdapter() }
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(adapter.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text("\(adapter.transport.rawValue) • \(adapter.expectedTier.rawValue)")
                                        .font(.caption2)
                                        .foregroundStyle(.mint)
                                    if !adapter.notes.isEmpty {
                                        Text(adapter.notes)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if vm.selectedAdapter?.id == adapter.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.mint)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Adapter & Garage")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Log") { vm.showLog = true }
                }
            }
        }
    }
}
