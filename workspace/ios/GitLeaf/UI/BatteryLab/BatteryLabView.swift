import SwiftUI
import Charts

struct BatteryLabView: View {
    @EnvironmentObject var vm: GitLeafViewModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if vm.demoEnabled { DemoModeBanner() }
                    if vm.cockpitState != .live && vm.cockpitState != .demo {
                        Text(vm.readout.stateText)
                            .font(.headline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if let cells = vm.cells, let battery = vm.battery {
                    // Cell Spread Summary Header
                    HStack(spacing: 12) {
                        MetricCard(title: "CELL DELTA", value: "\(cells.deltaMv) mV", sub: cells.deltaMv > 30 ? "Inspect weak cell" : "Pack well balanced", accent: cells.deltaMv > 30 ? .orange : .green)
                        MetricCard(title: "MIN / AVG / MAX", value: "\(cells.minMv) mV", sub: String(format: "Avg %.0f • Max %d mV", cells.avgMv, cells.maxMv), accent: .cyan)
                    }

                    // 96-Cell Interactive Voltage Bar Chart
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("96-Cell Pair Voltages (mV)")
                                .font(.headline)
                            Spacer()
                            if !cells.weakCellIndices.isEmpty {
                                Text("Weak: #\(cells.weakCellIndices.map(String.init).joined(separator: ", #"))")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.orange)
                            }
                        }

                        Chart(Array(cells.voltagesMv.enumerated()), id: \.offset) { index, mv in
                            let isWeak = cells.weakCellIndices.contains(index + 1)
                            let isBalancing = index < cells.shuntActive.count && cells.shuntActive[index]
                            BarMark(
                                x: .value("Cell", index + 1),
                                yStart: .value("Floor", max(3000, cells.minMv - 25)),
                                yEnd: .value("mV", mv)
                            )
                            .foregroundStyle(isWeak ? Color.red : (isBalancing ? Color.yellow : Color.mint))
                        }
                        .chartYScale(domain: max(3000, cells.minMv - 25)...max(max(3000, cells.minMv - 25) + 20, cells.maxMv + 15))
                        .frame(height: 220)

                        HStack(spacing: 14) {
                            Label("Normal", systemImage: "circle.fill").foregroundStyle(.mint)
                            Label("Shunt Balancing", systemImage: "circle.fill").foregroundStyle(.yellow)
                            Label("Weak Cell", systemImage: "circle.fill").foregroundStyle(.red)
                        }
                        .font(.caption2)
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))

                    // Charge Counters & Thermistors
                    HStack(spacing: 12) {
                        MetricCard(title: "QUICK CHARGES", value: battery.qcCount.map(String.init) ?? "—", sub: "CHAdeMO DC Fast", accent: .yellow)
                        MetricCard(title: "L1 / L2 CHARGES", value: battery.l1L2Count.map(String.init) ?? "—", sub: "AC Home / Public", accent: .green)
                    }
                    } else {
                        Text("No cell data yet")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    // Historical SOH & Hx Degradation Trend
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("SOH & Hx Health Trend")
                                .font(.headline)
                            Spacer()
                            Button("Log Snapshot") {
                                vm.logSOHSnapshot()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }

                        if vm.sohHistory.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "chart.xyaxis.line")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                Text("No SOH history yet")
                                    .font(.subheadline.weight(.semibold))
                                Text("Connect a live adapter and tap Log Snapshot. Demo readings are not saved.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 150)
                        } else {
                            Chart(vm.sohHistory) { snap in
                                LineMark(
                                    x: .value("Date", snap.date),
                                    y: .value("SOH %", snap.sohPct)
                                )
                                .foregroundStyle(.mint)
                                .symbol(.circle)

                                LineMark(
                                    x: .value("Date", snap.date),
                                    y: .value("Hx %", snap.hxPct)
                                )
                                .foregroundStyle(.cyan)
                                .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 3]))
                            }
                            .chartYScale(domain: 60...100)
                            .frame(height: 150)

                            HStack(spacing: 14) {
                                Label("SOH %", systemImage: "line.diagonal").foregroundStyle(.mint)
                                Label("Hx %", systemImage: "line.diagonal").foregroundStyle(.cyan)
                                Spacer()
                                Text("\(vm.sohHistory.count) logs").foregroundStyle(.secondary)
                            }
                            .font(.caption2)
                        }
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                }
                .padding()
            }
            .navigationTitle("Battery Lab")
        }
    }
}
