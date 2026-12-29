import AppKit
import LANTransfer
import SwiftUI

struct ContentView: View {
    static let homePointerCoordinateSpace = "jarvis.main-window"

    @Environment(AppModel.self) private var app
    @State private var isSearching = false
    @State private var settingsSelection: SettingsSection = .general
    @State private var homePointerTracker = JarvisHomePointerTracker()
    @State private var homeMonitor = HomeSystemMonitor()

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            JarvisSidebarNavigation(selection: selectedSectionBinding) {
                if app.taskPermissionPrompt == nil {
                    isSearching = true
                }
            }
            // Track the page below the toolbar. A tracker on the entire
            // NavigationSplitView also covers AppKit's native window buttons.
            .onContinuousHover(
                coordinateSpace: .named(Self.homePointerCoordinateSpace),
                perform: updateHomePointer
            )
            .background(Color.jarvisBackground)
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(
                min: JarvisMetrics.sidebarMinimumWidth,
                ideal: JarvisMetrics.sidebarWidth,
                max: JarvisMetrics.sidebarMaximumWidth
            )
        } detail: {
            detailView
                .id(app.selectedSection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.jarvisBackground)
                .onContinuousHover(
                    coordinateSpace: .named(Self.homePointerCoordinateSpace),
                    perform: updateHomePointer
                )
        }
        .background(Color.jarvisBackground.ignoresSafeArea())
        .toolbarVisibility(.visible, for: .windowToolbar)
        .toolbarBackgroundVisibility(app.selectedSection == .home ? .hidden : .automatic, for: .windowToolbar)
        .tint(app.accentColorPreference.resolvedColor)
        .coordinateSpace(name: Self.homePointerCoordinateSpace)
        .sheet(isPresented: $isSearching) {
            QuickNavigationView(recentTools: app.toolUsage.recentTools) { destination in
                if let settings = destination.settings {
                    settingsSelection = settings
                }
                selectSection(destination.section)
            }
        }
        .onChange(of: app.selectedSection) { previous, next in
            if next != .home {
                homePointerTracker.location = nil
            }
            if previous == .settings, next != .settings, app.taskPermissionPrompt?.presentation == .settingsPage {
                app.dismissTaskPermissionPrompt()
            }
        }
        .onAppear(perform: applyPendingSettingsSection)
        .onChange(of: app.pendingSettingsSection) { _, _ in
            applyPendingSettingsSection()
        }
    }

    private func updateHomePointer(_ phase: HoverPhase) {
        guard app.selectedSection == .home else { return }
        switch phase {
        case let .active(location): homePointerTracker.location = location
        case .ended: homePointerTracker.location = nil
        }
    }

    private func applyPendingSettingsSection() {
        guard let section = app.pendingSettingsSection else { return }
        settingsSelection = section
        app.pendingSettingsSection = nil
    }

    private func selectSection(_ section: AppSection) {
        if let tool = section.skill {
            app.toolUsage.recordOpen(tool)
        }
        app.selectedSection = section
    }

    private var selectedSectionBinding: Binding<AppSection> {
        Binding(get: { app.selectedSection }, set: { selectSection($0) })
    }

    @ViewBuilder
    private var detailView: some View {
        switch app.selectedSection {
        case .home: JarvisHomeView(pointerTracker: homePointerTracker, monitor: homeMonitor)
        case .aiConversation: AIConversationView()
        case .entertainment: EntertainmentView()
        case .settings: SettingsView(selection: $settingsSelection)
        case .skill(.screenshot): ScreenshotView()
        case .skill(.screenRecording): ScreenRecordingView()
        case .skill(.clipboard): ClipboardView()
        case .skill(.windowLayout): WindowLayoutView()
        case .skill(.resume): ResumeContentView()
        case .skill(.wallpaper): WallpaperView()
        case .skill(.meetingNotes): MeetingView()
        case .skill(.lanTransfer): LANTransferModuleView()
        }
    }
}

struct JarvisToastHost: View {
    static let capsuleIdentity = "jarvis.toast"

    static func shouldAnimatePresence(from previous: String?, to next: String?) -> Bool {
        (previous == nil) != (next == nil)
    }

    let message: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let message {
                // Stable identity so a new action replaces the text in place
                // instead of playing the previous toast back out.
                JarvisToast(message: message)
                    .id(Self.capsuleIdentity)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(
            JarvisMotion.animation(JarvisMotion.feedback, reduceMotion: reduceMotion),
            value: message != nil
        )
    }
}

extension View {
    func jarvisToastOverlay(_ message: String?) -> some View {
        overlay(alignment: .bottom) {
            JarvisToastHost(message: message)
                .padding(.bottom, JarvisSpacing.pageInset)
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
        }
    }
}
