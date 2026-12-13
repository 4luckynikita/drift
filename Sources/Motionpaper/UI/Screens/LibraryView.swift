import AppKit
import MotionpaperCore
import SwiftUI

struct LibraryView: View {
    @ObservedObject var model: AppModel
    @State private var dropIsTargeted = false
    @State private var appleAerials: [AppleAerial] = []
    @State private var gradientEditor: GradientEditorConfiguration?
    @State private var renameTarget: WallpaperItem?
    @State private var renameText = ""
    @State private var removalTarget: WallpaperItem?

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: 14)]

    private var selection: WallpaperItem? {
        guard let id = model.selectedWallpaperID else { return model.currentWallpaper }
        return model.state.wallpaper(id: id)
    }

    /// Gradients (built-in and your own) first, then videos. Empty sections are hidden.
    private var librarySections: [(title: String, items: [WallpaperItem])] {
        let items = model.filteredWallpapers
        let videos = items.filter {
            if case .video = $0.source { return true }
            return false
        }
        let gradients = items.filter { item in !videos.contains { $0.id == item.id } }
        return [("Gradients", gradients), ("Videos", videos)].filter { !$0.items.isEmpty }
    }

    private var activeWallpaperIDs: Set<UUID> {
        guard model.state.didCompleteOnboarding else { return [] }
        if model.displays.isEmpty { return [model.state.globalAssignment.wallpaperID] }
        return Set(model.displays.map { model.assignment(for: $0.id).wallpaperID })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom) {
                SectionHeader(title: "Library")
                Spacer()
                HStack(spacing: 10) {
                    Menu {
                        Button {
                            beginNewGradient(from: nil)
                        } label: {
                            Label("Blank Canvas", systemImage: "square.fill")
                        }
                        Divider()
                        Section("Color") {
                            ForEach(ProceduralScene.colorCollection) { scene in
                                Button {
                                    beginNewGradient(from: scene)
                                } label: {
                                    Label(scene.name, systemImage: "circle.hexagongrid.fill")
                                }
                            }
                        }
                        Section("Dark") {
                            ForEach(ProceduralScene.darkCollection) { scene in
                                Button {
                                    beginNewGradient(from: scene)
                                } label: {
                                    Label(scene.name, systemImage: "circle.lefthalf.filled")
                                }
                            }
                        }
                    } label: {
                        Label("New Gradient", systemImage: "paintpalette.fill")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help("Start blank or use a built-in scene as a preset")

                    Menu {
                        Button("Choose Video File…") { model.importUsingPanel(andApply: false) }
                        Section("Apple Aerials on this Mac") {
                            if appleAerials.isEmpty {
                                Text("None downloaded yet")
                            }
                            ForEach(appleAerials) { aerial in
                                Button(aerial.title) { model.importAppleAerial(aerial) }
                            }
                        }
                    } label: {
                        Label("Import Video", systemImage: "plus")
                    } primaryAction: {
                        model.importUsingPanel(andApply: false)
                    }
                    .menuStyle(.button)
                    .fixedSize()
                    .help("Choose a video file, or hold for Apple's downloaded Aerials")
                    .onAppear { appleAerials = AppleAerialLibrary.downloaded() }
                    .buttonStyle(.borderedProminent)
                    .tint(MotionpaperStyle.accent)
                    .keyboardShortcut("i", modifiers: .command)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 18)

            Divider().opacity(0.55)

            HSplitView {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(librarySections, id: \.title) { section in
                            Section {
                                ForEach(section.items) { item in
                                    WallpaperCard(
                                        item: item,
                                        isSelected: item.id
                                            == (model.selectedWallpaperID ?? model.currentWallpaper?.id),
                                        isActive: activeWallpaperIDs.contains(item.id),
                                        isMissing: !model.isWallpaperAvailable(item),
                                        select: { model.selectedWallpaperID = item.id },
                                        apply: { model.setWallpaper(item) },
                                        editGradient: { beginEditingGradient(item) },
                                        duplicateGradient: { beginDuplicatingGradient(item) },
                                        rename: { beginRename(item) },
                                        reveal: { model.reveal(item) },
                                        locate: { model.locate(item) },
                                        remove: { removalTarget = item }
                                    )
                                }
                            } header: {
                                Text(section.title)
                                    .font(.headline)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, section.title == librarySections.first?.title ? 0 : 12)
                            }
                        }
                    }
                    .padding(24)
                }
                .frame(minWidth: 400, maxWidth: .infinity)
                .layoutPriority(1)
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
                    WallpaperInspector(
                        item: selection,
                        model: model,
                        editGradient: { beginEditingGradient(selection) },
                        duplicateGradient: { beginDuplicatingGradient(selection) },
                        rename: { beginRename(selection) },
                        remove: { removalTarget = selection }
                    )
                    .frame(minWidth: 240, idealWidth: 280, maxWidth: 320)
                }
            }
        }
        .sheet(item: $gradientEditor) { configuration in
            GradientEditorView(configuration: configuration) { title, definition, apply in
                model.saveGradient(
                    replacing: configuration.replacingItemID,
                    title: title,
                    definition: definition,
                    andApply: apply
                )
            }
        }
        .alert(
            "Rename Wallpaper",
            isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )
        ) {
            TextField("Wallpaper name", text: $renameText)
            Button("Cancel", role: .cancel) { renameTarget = nil }
            Button("Rename") {
                if let renameTarget { model.rename(renameTarget, to: renameText) }
                renameTarget = nil
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("This changes only the name shown inside Motionpaper.")
        }
        .alert(
            "Remove Wallpaper?",
            isPresented: Binding(
                get: { removalTarget != nil },
                set: { if !$0 { removalTarget = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { removalTarget = nil }
            Button("Remove", role: .destructive) {
                if let removalTarget { model.remove(removalTarget) }
                removalTarget = nil
            }
        } message: {
            if let removalTarget {
                Text(removalMessage(for: removalTarget))
            }
        }
    }

    private func beginNewGradient(from scene: ProceduralScene?) {
        let definition: ProceduralGradientDefinition
        let title: String
        if let scene {
            definition = scene.definition
            title = uniqueTitle("\(scene.name) Custom")
        } else {
            definition = ProceduralGradientDefinition(
                background: ProceduralRGBA(red: 0.008, green: 0.010, blue: 0.025, alpha: 1),
                // Two colors, so a new gradient looks finished before any editing.
                fields: [
                    ProceduralGradientField(color: ProceduralRGBA(red: 0.45, green: 0.30, blue: 1, alpha: 1)),
                    ProceduralGradientField(color: ProceduralRGBA(red: 0.96, green: 0.36, blue: 0.62, alpha: 1)),
                ],
                motionSeed: randomMotionSeed(excluding: 0),
                motionStyle: .orbit
            )
            title = uniqueTitle("Untitled Gradient")
        }
        gradientEditor = GradientEditorConfiguration(
            replacingItemID: nil,
            title: title,
            definition: definition,
            honorReduceMotion: model.state.preferences.honorReduceMotion
        )
    }

    private func beginEditingGradient(_ item: WallpaperItem) {
        guard case .customGradient(let definition) = item.source else {
            beginDuplicatingGradient(item)
            return
        }
        gradientEditor = GradientEditorConfiguration(
            replacingItemID: item.id,
            title: item.title,
            definition: definition,
            honorReduceMotion: model.state.preferences.honorReduceMotion
        )
    }

    private func beginDuplicatingGradient(_ item: WallpaperItem) {
        guard let definition = item.source.proceduralDefinition else { return }
        gradientEditor = GradientEditorConfiguration(
            replacingItemID: nil,
            title: uniqueTitle(item.isBuiltIn ? "\(item.title) Custom" : "\(item.title) Copy"),
            definition: definition,
            honorReduceMotion: model.state.preferences.honorReduceMotion
        )
    }

    private func beginRename(_ item: WallpaperItem) {
        guard !item.isBuiltIn else { return }
        renameText = item.title
        renameTarget = item
    }

    private func uniqueTitle(_ proposed: String) -> String {
        let existing = Set(model.wallpapers.map { $0.title.lowercased() })
        guard existing.contains(proposed.lowercased()) else { return proposed }
        for suffix in 2...999 {
            let candidate = "\(proposed) \(suffix)"
            if !existing.contains(candidate.lowercased()) { return candidate }
        }
        return "\(proposed) \(UUID().uuidString.prefix(6))"
    }

    private func randomMotionSeed(excluding current: UInt64) -> UInt64 {
        var value = UInt64.random(in: 1...UInt64.max)
        while value == current { value = UInt64.random(in: 1...UInt64.max) }
        return value
    }

    private func removalMessage(for item: WallpaperItem) -> String {
        switch item.source {
        case .video:
            return "Remove “\(item.title)” from Motionpaper? The original video file will not be deleted."
        case .customGradient:
            return "Remove “\(item.title)” and its custom gradient settings from Motionpaper? This cannot be undone."
        case .procedural:
            return "Built-in gradients cannot be removed."
        }
    }
}

private struct WallpaperCard: View {
    let item: WallpaperItem
    let isSelected: Bool
    let isActive: Bool
    let isMissing: Bool
    let select: () -> Void
    let apply: () -> Void
    let editGradient: () -> Void
    let duplicateGradient: () -> Void
    let rename: () -> Void
    let reveal: () -> Void
    let locate: () -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                WallpaperArtwork(item: item, isPaused: true)
                    .aspectRatio(16 / 10, contentMode: .fit)
                if isMissing || isActive {
                    Group {
                        if isMissing {
                            Label("Missing", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        } else {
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
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.headline).lineLimit(1)
                Text(item.libraryKindLabel)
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
            if item.source.proceduralDefinition != nil {
                Button(item.isBuiltIn ? "Customize…" : "Edit Gradient…", action: editGradient)
                if !item.isBuiltIn {
                    Button("Duplicate Gradient…", action: duplicateGradient)
                }
            }
            if !item.isBuiltIn {
                Button("Rename…", action: rename)
                if case .video = item.source {
                    Button("Reveal in Finder", action: reveal).disabled(isMissing)
                }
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
    let editGradient: () -> Void
    let duplicateGradient: () -> Void
    let rename: () -> Void
    let remove: () -> Void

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
            WallpaperArtwork(
                item: item,
                honorReduceMotion: model.state.preferences.honorReduceMotion
            )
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
                } else if case .customGradient(let definition) = item.source {
                    Text(
                        "\(definition.fields.count) \(definition.fields.count == 1 ? "color" : "colors") · \(definition.motionStyle.name)"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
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

            if item.source.proceduralDefinition != nil {
                Button(action: editGradient) {
                    Label(
                        item.isBuiltIn ? "Customize…" : "Edit…",
                        systemImage: "slider.horizontal.3"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                if !item.isBuiltIn {
                    HStack {
                        Button(action: duplicateGradient) {
                            Label("Duplicate", systemImage: "plus.square.on.square")
                        }
                        Button(action: rename) {
                            Label("Rename", systemImage: "pencil")
                        }
                    }
                    .buttonStyle(.borderless)
                }
            }

            Spacer()
            if !item.isBuiltIn {
                Button("Remove from Library", role: .destructive, action: remove)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
            }
        }
        .padding(20)
        .background(Color.black.opacity(0.12))
    }
}

private extension WallpaperItem {
    var libraryKindLabel: String {
        if let metadata { return metadata.compactDescription }
        switch source {
        case .procedural:
            return "Gradient"
        case .customGradient:
            return "Custom gradient"
        case .video:
            return "Video"
        }
    }
}
