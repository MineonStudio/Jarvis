import SwiftUI

struct JarvisHomeView: View {
    let pointerTracker: JarvisHomePointerTracker
    let monitor: HomeSystemMonitor
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appearsActive) private var appearsActive

    private var isActive: Bool {
        scenePhase == .active && appearsActive
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = HomeDashboardLayout(size: geometry.size)
            let size = CGSize(width: min(1520, layout.canvas.width), height: min(940, layout.canvas.height))
            dashboard(size: size)
                .frame(width: size.width, height: size.height)
                .frame(width: layout.canvas.width, height: layout.canvas.height)
                .scaleEffect(layout.scale, anchor: .topLeading)
        }
        // Home has no toolbar actions. Extend only its detail content into
        // the transparent titlebar area, leaving the native sidebar controls
        // and the window's minimum-size constraints intact.
        .ignoresSafeArea(.container, edges: .top)
        .buttonStyle(JarvisSecondaryButtonStyle())
        .environment(\.jarvisFlatControls, true)
        .environment(\.jarvisContentButtonShadows, true)
        .background(Color.primary.opacity(0.026).ignoresSafeArea())
        .toolbar { JarvisToolbarPlaceholder(id: "home.placeholder") }
        .onAppear {
            app.refreshPermissionStatus()
            monitor.refreshThermalStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            monitor.refreshThermalStatus()
        }
        .onChange(of: isActive, initial: true) { _, active in
            if active {
                pointerTracker.noteActivity()
            }
        }
        .task(id: isActive && !pointerTracker.isIdle) {
            guard isActive, !pointerTracker.isIdle else { return }
            await pointerTracker.waitForIdle()
        }
        .task(id: isActive) {
            guard isActive else { return }
            await monitor.run()
        }
    }

    private func dashboard(size: CGSize) -> some View {
        let bands = HomeDashboardLayout.bands(
            contentHeight: size.height - HomeDashboardLayout.topPadding - HomeDashboardLayout.bottomPadding,
            showsThermalGuidance: monitor.showsThermalGuidance
        )
        return VStack(spacing: HomeDashboardLayout.rowSpacing) {
            HomeDashboardHeader(pointerTracker: pointerTracker, height: bands.header)
                .background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
                .allowsWindowActivationEvents(true)
                .frame(height: bands.header)
            let width = size.width - HomeDashboardLayout.horizontalPadding * 2
            HomeMetricsGrid(monitor: monitor, width: width)
                .frame(height: bands.metrics)
            let columnWidth = (width - 2 * HomeDashboardLayout.rowSpacing) / 3
            HStack(spacing: HomeDashboardLayout.rowSpacing) {
                HomeSystemOverviewCard(monitor: monitor, height: bands.overview)
                    .frame(width: columnWidth)
                HomeCalendarCard()
                    .frame(width: columnWidth)
                HomeTipsCard(
                    illustrationHeight: min(164, max(48, bands.overview - 204)),
                    isActive: isActive, pointerTracker: pointerTracker
                )
                .frame(width: columnWidth)
            }.frame(height: bands.overview)
        }
        .padding(.horizontal, HomeDashboardLayout.horizontalPadding)
        .padding(.top, HomeDashboardLayout.topPadding)
        .padding(.bottom, HomeDashboardLayout.bottomPadding)
    }
}
