import AppKit
import MotionpaperCore
import SwiftUI

struct StudioView: View {
    @ObservedObject var model: AppModel
    let showOnboarding: () -> Void

    var body: some View {
        NavigationSplitView {
            List(StudioSection.allCases, selection: $model.selectedSection) { section in
                Label(section.title, systemImage: section.symbol)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
            .safeAreaInset(edge: .top) {
                HStack(spacing: 10) {
                    AppLogo(size: 30)
                    Text("Motionpaper").font(.headline)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    StatusPill(status: model.playbackStatus)
                    Spacer()
                }
                .padding(12)
            }
        } detail: {
            ZStack {
                MotionBackground()
                switch model.selectedSection {
                case .library: LibraryView(model: model)
                case .displays: DisplaysView(model: model)
                case .lockScreen: LockScreenView(model: model)
                case .settings: SettingsView(model: model, showOnboarding: showOnboarding)
                }
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .preferredColorScheme(.dark)
    }
}
