import FaceCore
import SwiftUI

@main
struct FaceScanApp: App {
    @State private var store = ScanStore()
    @State private var device = DeviceCheck()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            root
                .environment(store)
                .environment(device)
                .preferredColorScheme(.dark)
                .task {
                    ScanRecorder.removeOldRecording()
                    await store.traceNewestReport()
                }
                // Access, storage and Low Power Mode can change while the app is in the background.
                .task(id: scenePhase) { if scenePhase == .active { await device.update() } }
                .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification).receive(on: RunLoop.main)) { _ in
                    Task { await device.update() }
                }
                #if targetEnvironment(simulator)
                .task { await store.addDemoScanIfRequested() }
                #endif
        }
    }

    @ViewBuilder private var root: some View {
        #if targetEnvironment(simulator)
        if CommandLine.arguments.contains("-guide") { CaptureGuide.sample } else if CommandLine.arguments.contains("-sides") { SideGuide.sample } else if CommandLine.arguments.contains("-intro") {
            CaptureView { _ in }
        } else { ScanListView() }
        #else
        ScanListView()
        #endif
    }
}
