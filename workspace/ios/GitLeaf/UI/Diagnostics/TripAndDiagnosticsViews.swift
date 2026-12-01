import SwiftUI
import UIKit

struct TripEnergyView: View {
    @EnvironmentObject var vm: GitLeafViewModel

    var body: some View {
        NavigationStack {
            Form {
                if vm.demoEnabled { DemoModeBanner() }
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

                    if vm.readout.showsValues, let remaining = vm.battery?.remainingKwh {
                    RangeRow(label: "Eco (130 Wh/km)", km: LeafCANParser.estimateRangeKm(remainingKwh: remaining, whPerKm: 130, elevationGainM: vm.elevationGainM), color: .green)
                    RangeRow(label: "Normal (155 Wh/km)", km: LeafCANParser.estimateRangeKm(remainingKwh: remaining, whPerKm: 155, elevationGainM: vm.elevationGainM), color: .cyan)
                    RangeRow(label: "Highway (195 Wh/km)", km: LeafCANParser.estimateRangeKm(remainingKwh: remaining, whPerKm: 195, elevationGainM: vm.elevationGainM), color: .orange)
                    } else {
                        Text(vm.readout.stateText).foregroundStyle(.secondary)
                    }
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
                    .disabled(vm.trips.isEmpty || vm.demoEnabled)

                    if let battery = vm.battery, let temps = vm.temps, let vcm = vm.vcm, vm.cockpitState == .live, !vm.demoEnabled {
                        ShareLink(
                            item: TelemetryExporter.abrpJSON(battery: battery, temps: temps, vcm: vcm),
                            subject: Text("GitLeaf ABRP Live Telemetry JSON")
                        ) {
                            Label("Share ABRP Telemetry Snapshot", systemImage: "paperplane.fill")
                        }
                    } else {
                        Text("ABRP export waits for a live battery reading.")
                            .foregroundStyle(.secondary)
                    }
                }

                if !vm.trips.isEmpty {
                    Section("Recorded Trips") {
                        ForEach(vm.trips) { trip in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(tripLine(trip))
                                        .font(.subheadline.weight(.semibold))
                                    Text(regenLine(trip))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if !trip.fromLiveAdapter {
                                        Text("Demo — not saved to history")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Spacer()
                                Text(trip.energyUsedKwh.map { String(format: "%.2f kWh", $0) } ?? "—")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.cyan)
                            }
                        }
                    }
                }

                Section("Vehicle Telemetry") {
                    LabeledContent("Odometer", value: CockpitDisplay.vehicleReading(showsValues: vm.readout.showsValues, text: vm.signals.odometerKm.map { "\($0) km" }))
                    LabeledContent("Ambient Temp", value: CockpitDisplay.vehicleReading(showsValues: vm.readout.showsValues, text: vm.signals.ambientTempC.map { VehicleFieldText.ambient($0) }))
                    LabeledContent("Gear", value: CockpitDisplay.vehicleReading(showsValues: vm.readout.showsValues, text: vm.signals.gear))
                    LabeledContent("Speed", value: CockpitDisplay.vehicleReading(showsValues: vm.readout.showsValues, text: vm.signals.speedKmh.map { String(format: "%.1f km/h", $0) }))
                }
            }
            .navigationTitle("Trip & Energy")
        }
    }
}

private func tripLine(_ trip: TripRecord) -> String {
    guard let distanceKm = trip.distanceKm else { return "—" }
    if trip.distanceIsEstimated, trip.energyUsedKwh == nil {
        return "— km"
    }
    if trip.distanceIsEstimated, let wh = trip.whPerKm {
        return String(format: "%.1f km (estimated) • %.0f Wh/km", distanceKm, wh)
    }
    if let wh = trip.whPerKm {
        return String(format: "%.1f km • %.0f Wh/km", distanceKm, wh)
    }
    return String(format: "%.1f km", distanceKm)
}

private func regenLine(_ trip: TripRecord) -> String {
    let regen = trip.regenKwh.map { String(format: "Regen +%.2f kWh", $0) } ?? "Regen —"
    return "SoC \(String(format: "%.0f%%", trip.startSocPct)) → \(String(format: "%.0f%%", trip.endSocPct)) • \(regen)"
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
    #if DEBUG
    @State private var pendingCommand: ServiceCommandType?
    #endif
    @State private var feedbackMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Raw Adapter Log") {
                    Text(AppBuildInfo.current.logHeader)
                        .font(.caption.monospaced())
                    if vm.demoEnabled { DemoModeBanner() }
                    if vm.cockpitState != .live && vm.cockpitState != .demo {
                        Text(vm.readout.stateText)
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
                    Button("Clear Log") { vm.clearAdapterLog() }
                        .disabled(vm.rawLogText.isEmpty)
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
                    if vm.readout.showsValues, let tpms = vm.tpms {
                    HStack {
                        TPMSBadge(wheel: "FL", psi: tpms.flPsi)
                        TPMSBadge(wheel: "FR", psi: tpms.frPsi)
                        TPMSBadge(wheel: "RL", psi: tpms.rlPsi)
                        TPMSBadge(wheel: "rear-right", psi: tpms.rrPsi)
                    }
                    } else {
                        Text("— \(vm.readout.stateText)").foregroundStyle(.secondary)
                    }
                }

                Section("Diagnostic Trouble Codes") {
                    switch vm.dtcRead {
                    case .notRead:
                        Text("DTCs not read").foregroundStyle(.secondary)
                    case .notSupported:
                        Text("Not supported by this ECU").foregroundStyle(.secondary)
                    case .positiveNone:
                        Text("Battery computer: no stored DTCs (other ECUs not read)")
                            .foregroundStyle(.secondary)
                    case .positive(let found):
                        ForEach(found) { dtc in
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

                #if DEBUG
                Section("LeafSpy Pro Service Controls (Park-Only Interlock)") {
                    Toggle("Safe Read-Only Mode", isOn: $vm.readOnlySafeMode)
                    ForEach(ServiceCommandType.allCases) { cmd in
                        Button(cmd.controlTitle) {
                            pendingCommand = cmd
                        }
                        .disabled(vm.readOnlySafeMode)
                    }
                    if let msg = feedbackMessage {
                        Text(msg).font(.caption).foregroundStyle(.mint)
                    }
                }
                #endif
            }
            .navigationTitle("Diagnostics & Service")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Log") { vm.showLog = true }
                }
            }
            #if DEBUG
            .confirmationDialog(
                "Confirm ECU Service Command",
                isPresented: Binding(get: { pendingCommand != nil }, set: { if !$0 { pendingCommand = nil } }),
                titleVisibility: .visible
            ) {
                if let cmd = pendingCommand {
                    Button("Execute \(cmd.controlTitle)", role: .destructive) {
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
            #endif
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
