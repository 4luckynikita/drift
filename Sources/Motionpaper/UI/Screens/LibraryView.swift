import AppKit
import MotionpaperCore
import SwiftUI

struct LibraryView: View {
    @ObservedObject var model: AppModel
    @State private var dropIsTargeted = false

    private let columns = [GridItem(.adaptive(minimum: 210, maximum: 300), spacing: 16)]

    private var selection: WallpaperItem? {
        guard let id = model.selectedWallpaperID else { return model.currentWallpaper }
        return model.state.wallpaper(id: id)
    }

    private var activeWallpaperIDs: Set<UUID> {
        guard model.state.didCompleteOnboarding else { return [] }
        if model.displays.isEmpty { return [model.state.globalAssignment.wallpaperID] }
        return Set(model.displays.map { model.assignment(for: $0.id).wallpaperID })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom) {
                SectionHeader(title: "Library", subtitle: "Built-in scenes and videos that stay entirely on your Mac.")
                Spacer()
                Button {
                    model.importUsingPanel(andApply: false)
                } label: {
                    Label("Import Video", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(MotionpaperStyle.accent)
                .keyboardShortcut("i", modifiers: .command)
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 18)

            Divider().opacity(0.55)

            HSplitView {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(model.filteredWallpapers) { item in
                            WallpaperCard(
                                item: item,
                                isSelected: item.id == (model.selectedWallpaperID ?? model.currentWallpaper?.id),
                                isActive: activeWallpaperIDs.contains(item.id),
                                isMissing: !model.isWallpaperAvailable(item),
                                select: { model.selectedWallpaperID = item.id },
                                apply: { model.setWallpaper(item) },
                                rename: { promptForRename(item) },
                                reveal: { model.reveal(item) },
                                locate: { model.locate(item) },
                                remove: { confirmRemoval(item) }
                            )
                        }
                    }
                    .padding(24)
                }
                .frame(minWidth: 470)
                .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search library")
                .overlay {
                    if model.filteredWallpapers.isEmpty {
                        ContentUnavailableView.search(text: model.searchText)
                    }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    model.importURLs(urls, andApply: false)
                    return true
                } isTargeted: {
                    dropIsTargeted = $0
                }
                .overlay {
                    if dropIsTargeted {
                        RoundedRectangle(cornerRadius: 18)
                            .stroke(MotionpaperStyle.accent, style: StrokeStyle(lineWidth: 3, dash: [9]))
                            .padding(12)
                            .overlay {
                                Label("Drop videos to import", systemImage: "arrow.down.circle.fill")
                                    .font(.title3.bold())
                                    .padding(16)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                    }
                }

                if let selection {
                    WallpaperInspector(item: selection, model: model)
                        .frame(minWidth: 255, idealWidth: 285, maxWidth: 320)
                }
            }
        }
    }

    private func promptForRename(_ item: WallpaperItem) {
        let alert = NSAlert()
        alert.messageText = "Rename Wallpaper"
        alert.informativeText = "This changes only its name in Motionpaper—not the source file."
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: item.title)
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        alert.accessoryView = field
        if alert.runModal() == .alertFirstButtonReturn {
            model.rename(item, to: field.stringValue)
        }
    }

    private func confirmRemoval(_ item: WallpaperItem) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove “\(item.title)” from Motionpaper?"
        alert.informativeText = "The original video will not be deleted."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { model.remove(item) }
    }
}

private struct WallpaperCard: View {
    let item: WallpaperItem
    let isSelected: Bool
    let isActive: Bool
    let isMissing: Bool
    let select: () -> Void
    let apply: () -> Void
    let rename: () -> Void
    let reveal: () -> Void
    let locate: () -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                WallpaperArtwork(item: item, isPaused: true)
                    .aspectRatio(16 / 10, contentMode: .fit)
                HStack(spacing: 6) {
                    if isMissing {
                        Label("Missing", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    } else if isActive {
                        Label("Live", systemImage: "waveform")
                            .foregroundStyle(.green)
                    }
                }
                .font(.caption2.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(9)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.headline).lineLimit(1)
                Text(item.metadata?.compactDescription ?? (item.isBuiltIn ? "GENERATIVE · BUILT IN" : "VIDEO"))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(12)
        }
        .background(MotionpaperStyle.panel)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(isSelected ? MotionpaperStyle.accent : MotionpaperStyle.border, lineWidth: isSelected ? 2 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .onTapGesture { select() }
        .onTapGesture(count: 2) { if !isMissing { apply() } }
        .focusable()
        .onKeyPress(.return) {
            select()
            return .handled
        }
        .contextMenu {
            Button("Set on All Displays", action: apply)
                .disabled(isMissing)
            if isMissing { Button("Locate…", action: locate) }
            if !item.isBuiltIn {
                Button("Rename…", action: rename)
                Button("Reveal in Finder", action: reveal).disabled(isMissing)
                Divider()
                Button("Remove from Library", role: .destructive, action: remove)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(item.title)\(isActive ? ", current wallpaper" : "")\(isMissing ? ", source missing" : "")"
        )
        .accessibilityAction(named: isMissing ? "Locate source" : "Set wallpaper") {
            if isMissing {
                locate()
            } else {
                apply()
            }
        }
    }
}

private struct WallpaperInspector: View {
    let item: WallpaperItem
    @ObservedObject var model: AppModel

    private var isMissing: Bool {
        !model.isWallpaperAvailable(item)
    }

    private var isApplied: Bool {
        guard model.state.didCompleteOnboarding else { return false }
        if model.displays.isEmpty {
            return item.id == model.state.globalAssignment.wallpaperID
        }
        return model.displays.allSatisfy { model.assignment(for: $0.id).wallpaperID == item.id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            WallpaperArtwork(item: item)
                .aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).stroke(MotionpaperStyle.border) }
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.title2.bold())
                if let metadata = item.metadata {
                    Text(metadata.compactDescription).font(.caption).foregroundStyle(.secondary)
                    Text(ByteCountFormatter.string(fromByteCount: metadata.fileSize, countStyle: .file))
                        .font(.caption).foregroundStyle(.tertiary)
                } else if case .procedural(let scene) = item.source {
                    Text(scene.subtitle).font(.callout).foregroundStyle(.secondary)
                }
            }
            Button {
                if isMissing {
                    model.locate(item)
                } else {
                    model.setWallpaper(item)
                }
            } label: {
                Label(
                    isMissing ? "Locate Source…" : (isApplied ? "Applied" : "Set on All Displays"),
                    systemImage: isMissing ? "folder.badge.questionmark" : "display"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(MotionpaperStyle.accent)
            .controlSize(.large)
            .disabled(isApplied && !isMissing)

            FeatureLabel(
                symbol: "rectangle.inset.filled", title: "Independent crop",
                detail: "Every screen gets its own fill—never one stretched panorama.")
            FeatureLabel(
                symbol: "speaker.slash", title: "Silent by construction",
                detail: "Audio tracks are removed before playback begins.")
            Spacer()
        }
        .padding(20)
        .background(Color.black.opacity(0.12))
    }
}
