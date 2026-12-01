import SwiftUI
import UIKit

struct TripEnergyView: View {
    @EnvironmentObject var vm: GitLeafViewModel

    var body: some View {
        NavigationStack {
            Form {
                Section("Elevation-Aware Range Estimator") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Planned Elevation Change")
                            Spacer()
                            Text(String(format: "%+.0f m", vm.elevationGainM))
                                .font(.headline.monospacedDigit())
                        }
                        Slider(value: $vm.elevationGainM, in: -800...1200, step: 25)
                    }

                    RangeRow(label: "Eco (130 Wh/km)", km: LeafCANParser.estimateRangeKm(remainingKwh: vm.battery.remainingKwh, whPerKm: 130, elevationGainM: vm.elevationGainM), color: .green)
                    RangeRow(label: "Normal (155 Wh/km)", km: LeafCANParser.estimateRangeKm(remainingKwh: vm.battery.remainingKwh, whPerKm: 155, elevationGainM: vm.elevationGainM), color: .cyan)
                    RangeRow(label: "Highway (195 Wh/km)", km: LeafCANParser.estimateRangeKm(remainingKwh: vm.battery.remainingKwh, whPerKm: 195, elevationGainM: vm.elevationGainM), color: .orange)
                }

                Section("Live Trip Recorder & Export") {
                    Button {
                        vm.toggleTripRecording()
                    } label: {
                        Label(
                            vm.isRecordingTrip ? "Stop & Save Trip" : "Start Recording Trip",
                            systemImage: vm.isRecordingTrip ? "stop.circle.fill" : "record.circle"
                        )
                        .foregroundStyle(vm.isRecordingTrip ? .red : .mint)
                    }

                    ShareLink(
                        item: TelemetryExporter.tripsToCSV(vm.trips),
                        subject: Text("GitLeaf Trip History CSV")
                    ) {
                        Label("Export Trips as CSV (\(vm.trips.count))", systemImage: "square.and.arrow.up")
                    }
                    .disabled(vm.trips.isEmpty)

                    ShareLink(
                        item: TelemetryExporter.abrpJSON(battery: vm.battery, temps: vm.temps, vcm: vm.vcm),
                        subject: Text("GitLeaf ABRP Live Telemetry JSON")
                    ) {
                        Label("Share ABRP Telemetry Snapshot", systemImage: "paperplane.fill")
                    }
                }

                if !vm.trips.isEmpty {
                    Section("Recorded Trips") {
                        ForEach(vm.trips) { trip in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(trip.distanceIsEstimated
                                         ? String(format: "%.1f km (estimated) • %.0f Wh/km", trip.distanceKm, trip.whPerKm)
                                         : String(format: "%.1f km • %.0f Wh/km", trip.distanceKm, trip.whPerKm))
                                        .font(.subheadline.weight(.semibold))
                                    Text(String(format: "SoC %.0f%% → %.0f%% • Regen +%.2f kWh", trip.startSocPct, trip.endSocPct, trip.regenKwh))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if !trip.fromLiveAdapter {
                                        Text("Demo — not saved to history")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Spacer()
                                Text(String(format: "%.2f kWh", trip.energyUsedKwh))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.cyan)
                            }
                        }
                    }
                }

                Section("Vehicle Telemetry") {
                    LabeledContent("Odometer", value: "\(vm.vcm.odometerKm) km")
                    LabeledContent("Ambient Temp", value: String(format: "%.1f °C", vm.vcm.ambientTempC))
                    LabeledContent("Climate Draw", value: String(format: "%.2f kW", vm.vcm.climateKw))
                }
            }
            .navigationTitle("Trip & Energy")
        }
    }
}

private struct RangeRow: View {
    let label: String
    let km: Double
    let color: Color

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(String(format: "%.1f km", km))
                .font(.headline.monospacedDigit())
                .foregroundStyle(color)
        }
    }
}

struct DiagnosticsServiceView: View {
    @EnvironmentObject var vm: GitLeafViewModel
    @State private var pendingCommand: ServiceCommandType?
    @State private var feedbackMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Raw Adapter Log") {
                    Text(AppBuildInfo.current.logHeader)
                        .font(.caption.monospaced())
                    if vm.telemetryPhase == .waiting {
                        Text("Waiting for car data. Commands and adapter replies will appear here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if vm.rawLogText.isEmpty {
                        Text("No adapter traffic yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            Text(vm.rawLogText)
                                .font(.caption2.monospaced())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 280)
                    }
                    Button {
                        UIPasteboard.general.string = vm.rawLogText
                        feedbackMessage = "Raw log copied."
                    } label: {
                        Label("Copy Raw Log", systemImage: "doc.on.doc")
                    }
                    .disabled(vm.rawLogText.isEmpty)
                    ShareLink(item: vm.rawLogText, subject: Text("GitLeaf OBD raw log")) {
                        Label("Share Raw Log", systemImage: "square.and.arrow.up")
                    }
                    .disabled(vm.rawLogText.isEmpty)
                }

                Section("TPMS 4-Wheel Tire Pressure (PSI)") {
                    HStack {
                        TPMSBadge(wheel: "FL", psi: vm.tpms.flPsi)
                        TPMSBadge(wheel: "FR", psi: vm.tpms.frPsi)
                        TPMSBadge(wheel: "RL", psi: vm.tpms.rlPsi)
                        TPMSBadge(wheel: "RR", psi: vm.tpms.rrPsi)
                    }
                }

                Section("Diagnostic Trouble Codes (\(vm.dtcs.count))") {
                    if vm.telemetryPhase == .waiting {
                        Text("Waiting for car data")
                            .foregroundStyle(.secondary)
                    } else if vm.dtcs.isEmpty {
                        Label("All ECUs Clean — 0 Active DTCs", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        ForEach(vm.dtcs) { dtc in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("\(dtc.ecu) • \(dtc.code)")
                                        .font(.headline.monospaced())
                                    Spacer()
                                    Text(dtc.severity)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(dtc.severity == "CRITICAL" ? Color.red.opacity(0.25) : Color.orange.opacity(0.25), in: Capsule())
                                }
                                Text(dtc.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("LeafSpy Pro Service Controls (Park-Only Interlock)") {
                    Toggle("Safe Read-Only Mode", isOn: $vm.readOnlySafeMode)
                    ForEach(ServiceCommandType.allCases) { cmd in
                        Button(cmd.rawValue) {
                            pendingCommand = cmd
                        }
                        .disabled(vm.readOnlySafeMode)
                    }
                    if let msg = feedbackMessage {
                        Text(msg).font(.caption).foregroundStyle(.mint)
                    }
                }
            }
            .navigationTitle("Diagnostics & Service")
            .confirmationDialog(
                "Confirm ECU Service Command",
                isPresented: Binding(get: { pendingCommand != nil }, set: { if !$0 { pendingCommand = nil } }),
                titleVisibility: .visible
            ) {
                if let cmd = pendingCommand {
                    Button("Execute \(cmd.rawValue)", role: .destructive) {
                        Task {
                            let res = await vm.executeServiceCommand(cmd, confirmed: true)
                            switch res {
                            case .success(let ok): feedbackMessage = ok
                            case .failure(let err): feedbackMessage = err.localizedDescription
                            }
                        }
                    }
                }
            } message: {
                Text("Requires Park (P), 0 km/h, and Safe Read-Only Mode disabled.")
            }
        }
    }
}

private struct TPMSBadge: View {
    let wheel: String
    let psi: Double

    var body: some View {
        VStack(spacing: 4) {
            Text(wheel).font(.caption2.bold()).foregroundStyle(.secondary)
            Text(String(format: "%.1f", psi))
                .font(.headline.monospacedDigit())
                .foregroundStyle(psi < 32.0 ? .orange : .mint)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}
