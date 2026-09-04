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
                    .padding(.vertical, 3)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 205, max: 240)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Divider()
                    HStack {
                        StatusPill(status: model.playbackStatus)
                        Spacer()
                    }
                    Text("Local only · No telemetry")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(12)
            }
        } detail: {
            ZStack {
                MotionBackground()
                Group {
                    switch model.selectedSection {
                    case .library: LibraryView(model: model)
                    case .displays: DisplaysView(model: model)
                    case .playback: PlaybackView(model: model)
                    case .general: GeneralView(model: model, showOnboarding: showOnboarding)
                    case .lockScreen: LockScreenView(model: model)
                    case .about: AboutView(model: model)
                    }
                }
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .preferredColorScheme(.dark)
        .alert(item: $model.notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message), dismissButton: .default(Text("OK")))
        }
    }
}
