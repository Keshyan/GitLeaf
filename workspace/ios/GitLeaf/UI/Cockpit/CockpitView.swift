import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct CockpitView: View {
    @EnvironmentObject var vm: GitLeafViewModel
    @State private var markText = ""
    @State private var confirmDisconnect = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if vm.demoEnabled { DemoModeBanner() }
                    // Connection Status Pill
                    HStack {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(statusText)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if let detail = vm.readout.statusDetail {
                                Text(detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(badgeTitle)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(badgeColor.opacity(0.2), in: Capsule())
                            .foregroundStyle(badgeColor)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))

                    // Hero Real BMS SoC vs Dash SoC Gauge
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.1), lineWidth: 18)
                        Circle()
                            .trim(from: 0, to: ringFraction)
                            .stroke(
                                AngularGradient(
                                    colors: [.mint, .cyan, .green],
                                    center: .center
                                ),
                                style: StrokeStyle(lineWidth: 18, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(.spring(response: 0.6), value: ringFraction)

                        VStack(spacing: 4) {
                            Text(vm.readout.soc)
                                .font(.system(size: 44, weight: .bold, design: .rounded))
                            Text(vm.readout.dashLine)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Text(vm.readout.usable)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.mint)
                        }
                    }
                    .frame(width: 220, height: 220)
                    .padding(.vertical, 8)

                    // 4-Tile Live Electrical & Health Grid
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        MetricCard(title: "LIVE POWER", value: vm.readout.power, sub: vm.readout.powerSub, accent: (vm.battery?.powerKw ?? 0) < 0 ? .green : .cyan)
                        MetricCard(title: "BATTERY SOH", value: vm.readout.soh, sub: vm.readout.sohSub, accent: .mint)
                        MetricCard(title: "PACK TEMP", value: vm.readout.temp, sub: vm.readout.tempSub, accent: .orange)
                        MetricCard(title: "EST. RANGE", value: vm.readout.range, sub: vm.readout.rangeSub, accent: .blue)
                    }

                    if vm.widenedScanOpen {
                        Text("Tap your adapter in the list")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(ConnectFailureReason.classicBluetoothNote)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        NearbyDeviceList()
                    }
                    if vm.offerBluetoothSettings {
                        Button("Open Settings") {
                            #if canImport(UIKit)
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                            #endif
                        }
                        .buttonStyle(.bordered)
                    }
                    HStack {
                        if let action = CockpitPrimaryAction.resolve(state: vm.cockpitState, demo: vm.demoEnabled) {
                            switch action {
                            case .connect:
                                Button("Connect") { Task { await vm.connectSelectedAdapter() } }
                                    .buttonStyle(.borderedProminent)
                            case .disconnect:
                                Button("Disconnect") {
                                    if vm.isRecordingTrip {
                                        confirmDisconnect = true
                                    } else {
                                        vm.disconnect()
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                        Button("Log") { vm.showLog = true }
                            .buttonStyle(.bordered)
                        Spacer()
                    }
                    .confirmationDialog("Disconnect and close the trip?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                        Button("Disconnect", role: .destructive) { vm.disconnect() }
                        Button("Cancel", role: .cancel) {}
                    }
                    MarkEventBar(text: $markText)
                    Text(vm.readout.tireLine)
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                }
                .padding()
            }
            .navigationTitle("GitLeaf Cockpit")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Log") { vm.showLog = true }
                }
            }
        }
    }

    private var statusColor: Color {
        switch vm.cockpitState {
        case .live: return .green
        case .demo: return .orange
        case .failed, .parseError, .noResponse, .stale: return .red
        default: return .yellow
        }
    }

    private var badgeTitle: String {
        switch vm.cockpitState {
        case .live: return "LIVE"
        case .demo: return "DEMO"
        default: return vm.readout.stateText.uppercased()
        }
    }

    private var badgeColor: Color { statusColor }

    /// The ring fill follows the numbers: hidden while the cockpit shows "—".
    private var ringFraction: CGFloat {
        guard vm.readout.showsValues, let soc = vm.battery?.realSocPct else { return 0 }
        return CGFloat(soc / 100.0)
    }

    private var statusText: String {
        if vm.cockpitState == .live {
            return "\(vm.selectedAdapter?.displayName ?? "Adapter") • \(vm.latencyMs) ms"
        }
        if vm.cockpitState == .demo {
            return "Simulated \(vm.selectedGeneration.displayName)"
        }
        return vm.readout.stateText
    }
}

struct MetricCard: View {
    let title: String
    let value: String
    let sub: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.bold().monospacedDigit())
                .foregroundStyle(accent)
            Text(sub)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }
}
