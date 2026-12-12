import AppKit
import MotionpaperCore
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var model: AppModel
    let openStudio: (StudioSection) -> Void
    let showOnboarding: () -> Void
    let closePopover: () -> Void

    private var current: WallpaperItem {
        model.currentWallpaper ?? WallpaperItem.builtIns[0]
    }

    /// Keep the popover compact without allowing a larger built-in catalog to
    /// crowd the user's own wallpapers out of Quick Switch. The active item is
    /// always first, followed by at most two available personal items and
    /// built-in fallbacks. That leaves an escape route even if local media has
    /// moved or lives on a disconnected volume.
    private var quickSwitchItems: [WallpaperItem] {
        var seen: Set<UUID> = []
        var result: [WallpaperItem] = []

        func append(_ item: WallpaperItem) {
            guard result.count < 4, seen.insert(item.id).inserted else { return }
            result.append(item)
        }

        append(current)
        for item in model.state.importedWallpapers
        where model.isWallpaperAvailable(item) && result.count < 3 {
            append(item)
        }
        for item in WallpaperItem.builtIns where result.count < 4 {
            append(item)
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                WallpaperArtwork(item: current, isPaused: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 5) {
                    StatusPill(status: model.playbackStatus)
                    Text(current.title)
                        .font(.title2.bold())
                        .lineLimit(1)
                }
                .padding(15)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 146)
            .clipped()

            VStack(spacing: 13) {
                HStack(spacing: 10) {
                    Button {
                        model.togglePause()
                    } label: {
                        Label(
                            model.state.preferences.isPaused ? "Resume" : "Pause",
                            systemImage: model.state.preferences.isPaused ? "play.fill" : "pause.fill"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(MotionpaperStyle.accent)

                    Button {
                        closePopover()
                        model.importUsingPanel()
                    } label: {
                        Label("Import", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                }
                .controlSize(.large)

                Button {
                    closePopover()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        model.startSelectedScreenSaver()
                    }
                } label: {
                    Label("Start Selected Screen Saver", systemImage: "lock.display")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .help(
                    "Starts the saver selected in System Settings; macOS locks according to your Require Password setting."
                )

                VStack(alignment: .leading, spacing: 7) {
                    Text("QUICK SWITCH").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                    ForEach(quickSwitchItems) { item in
                        let isAvailable = model.isWallpaperAvailable(item)
                        Button {
                            model.setWallpaper(item)
                        } label: {
                            HStack(spacing: 10) {
                                WallpaperArtwork(item: item, isPaused: true)
                                    .frame(width: 46, height: 30)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                Text(item.title).lineLimit(1)
                                Spacer()
                                if !isAvailable {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.orange)
                                } else if model.state.didCompleteOnboarding && item.id == current.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(MotionpaperStyle.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!isAvailable)
                        .accessibilityLabel(
                            isAvailable
                                ? "Use \(item.title) on all displays"
                                : "\(item.title), source missing"
                        )
                    }
                }

                Divider()

                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { model.state.preferences.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    ))

                HStack {
                    Button("Open Motionpaper…") {
                        closePopover()
                        openStudio(.library)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button("Quit") { NSApp.terminate(nil) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
            }
            .padding(15)
        }
        .frame(width: 350)
        .background(.regularMaterial)
        .preferredColorScheme(.dark)
    }
}
