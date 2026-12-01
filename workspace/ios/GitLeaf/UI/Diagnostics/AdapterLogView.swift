import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct ShareFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct MarkEventBar: View {
    @EnvironmentObject var vm: GitLeafViewModel
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(LogMark.chips, id: \.self) { chip in
                        Button(chip) { vm.markEvent(chip) }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }
            }
            HStack {
                TextField("Mark event", text: $text)
                    .textFieldStyle(.roundedBorder)
                Button("Mark") {
                    vm.markEvent(text)
                    text = ""
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(8)
        .background(.ultraThinMaterial)
    }
}

struct AdapterLogView: View {
    @EnvironmentObject var vm: GitLeafViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var screenshotMode = false
    @State private var redactAdapterName = false
    @State private var markText = ""
    @State private var shareFile: ShareFile?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                if screenshotMode {
                    Button("Exit screenshot mode") { screenshotMode = false }
                        .font(.caption.weight(.bold))
                }
                Text(header)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(bodyText)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .id("log-bottom")
                    }
                    .onChange(of: vm.logEntryCount) { _, _ in
                        if !screenshotMode {
                            proxy.scrollTo("log-bottom", anchor: .bottom)
                        }
                    }
                }
            }
            .padding(screenshotMode ? 8 : 12)
            .navigationTitle(screenshotMode ? "" : "Adapter Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(screenshotMode ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if !screenshotMode {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("Copy") { copy() }
                        Button("Share") {
                            shareFile = ShareFile(url: vm.exportLogURL(redactAdapterName: redactAdapterName))
                        }
                        Button("Clear") { vm.clearAdapterLog() }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Toggle("Screenshot mode", isOn: $screenshotMode)
                        Toggle("Redact adapter name", isOn: $redactAdapterName)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !screenshotMode {
                    MarkEventBar(text: $markText)
                }
            }
            .sheet(item: $shareFile) { file in
                ShareLink(item: file.url) { Text("Send file") }
                    .padding()
            }
        }
    }

    private var header: String {
        AdapterLogExport.header(
            info: AppBuildInfo.current,
            iosVersion: UIDevice.current.systemVersion,
            deviceModel: UIDevice.current.model,
            adapterName: redactAdapterName ? "[NAME]" : (vm.selectedAdapter?.displayName ?? "—"),
            tier: vm.adapterTier.rawValue,
            state: vm.cockpitState.rawValue,
            generation: vm.selectedGeneration.displayName,
            ati: vm.lastATIReply,
            at1: vm.lastAT1Reply,
            capturedAt: Date()
        )
    }

    private var bodyText: String {
        let redactor = LogRedactor(
            redactAdapterName: redactAdapterName,
            adapterName: vm.selectedAdapter?.displayName ?? ""
        )
        if screenshotMode {
            return vm.adapterLog.tail(35, redactor: redactor)
        }
        return vm.adapterLog.tail(300, redactor: redactor)
    }

    private func copy() {
        UIPasteboard.general.string = header + "\n\n" + bodyText
    }
}
