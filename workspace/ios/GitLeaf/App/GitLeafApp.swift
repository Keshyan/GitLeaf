import SwiftUI

@main
struct GitLeafApp: App {
    @StateObject private var vm = GitLeafViewModel()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(vm)
                .preferredColorScheme(.dark)
                .tint(Color(red: 0.0, green: 0.88, blue: 0.62))
        }
    }
}

struct DemoModeBanner: View {
    var body: some View {
        Text("DEMO - simulated data, not your car")
            .font(.caption.weight(.bold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Color.orange)
            .foregroundStyle(.black)
    }
}

struct MainTabView: View {
    @EnvironmentObject var vm: GitLeafViewModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            CockpitView()
                .tabItem { Label("Cockpit", systemImage: "gauge.with.dots.needle.67percent") }

            BatteryLabView()
                .tabItem { Label("Battery Lab", systemImage: "battery.100percent.bolt") }

            TripEnergyView()
                .tabItem { Label("Trip", systemImage: "map.fill") }

            DiagnosticsServiceView()
                .tabItem { Label("Diagnostics", systemImage: "wrench.and.screwdriver.fill") }

            AdapterGarageView()
                .tabItem { Label("Adapter", systemImage: "antenna.radiowaves.left.and.right") }
        }
        .sheet(isPresented: $vm.showLog) {
            AdapterLogView()
                .environmentObject(vm)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: vm.noteScenePhase("active")
            case .inactive: vm.noteScenePhase("inactive")
            case .background: vm.noteScenePhase("background")
            @unknown default: vm.noteScenePhase("unknown")
            }
        }
    }
}
