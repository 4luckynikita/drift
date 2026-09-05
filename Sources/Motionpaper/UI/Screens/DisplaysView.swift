import MotionpaperCore
import SwiftUI

struct DisplaysView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                SectionHeader(
                    title: "Displays",
                    subtitle: "Link wallpaper selection while keeping framing independent on every screen."
                )

                GlassPanel {
                    VStack(alignment: .leading, spacing: 14) {
                        DisplayDiagram(displays: model.displays)
                            .frame(height: 170)
                        Divider()
                        Toggle(
                            isOn: Binding(
                                get: { model.state.preferences.linkDisplays },
                                set: { model.setLinkDisplays($0) }
                            )
                        ) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Same wallpaper on every display").font(.headline)
                                Text(
                                    "Playback and selection stay synchronized; crop, focus, and zoom remain per display."
                                )
                                .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch)
                    }
                    .padding(18)
                }

                if model.displays.isEmpty {
                    ContentUnavailableView(
                        "No displays found",
                        systemImage: "display.trianglebadge.exclamationmark",
                        description: Text(
                            "Motionpaper will configure displays automatically when they become available.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    ForEach(model.displays) { display in
                        DisplayCard(display: display, model: model)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 940, alignment: .leading)
        }
    }
}

private struct DisplayDiagram: View {
    let displays: [DisplaySnapshot]

    var body: some View {
        GeometryReader { proxy in
            let union = displays.reduce(CGRect.null) { $0.union($1.frame) }
            let scale = min(
                (proxy.size.width - 36) / max(union.width, 1),
                (proxy.size.height - 24) / max(union.height, 1)
            )
            let origin = CGPoint(
                x: (proxy.size.width - union.width * scale) / 2,
                y: (proxy.size.height - union.height * scale) / 2
            )
            ZStack(alignment: .topLeading) {
                ForEach(displays) { display in
                    let width = display.frame.width * scale
                    let height = display.frame.height * scale
                    RoundedRectangle(cornerRadius: min(12, width * 0.06), style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [MotionpaperStyle.accent.opacity(0.65), Color.blue.opacity(0.28)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: min(12, width * 0.06))
                                .stroke(.white.opacity(display.isMain ? 0.72 : 0.25), lineWidth: display.isMain ? 2 : 1)
                        }
                        .overlay {
                            VStack(spacing: 3) {
                                Image(systemName: display.isMain ? "laptopcomputer" : "display")
                                Text(display.name).lineLimit(1)
                            }
                            .font(.caption2.weight(.semibold))
                            .padding(6)
                        }
                        .frame(width: width, height: height)
                        .offset(
                            x: origin.x + (display.frame.minX - union.minX) * scale,
                            y: origin.y + (union.maxY - display.frame.maxY) * scale
                        )
                        .accessibilityLabel(
                            "\(display.name), \(Int(display.pixelSize.width)) by \(Int(display.pixelSize.height)) pixels"
                        )
                }
            }
        }
    }
}

private struct DisplayCard: View {
    let display: DisplaySnapshot
    @ObservedObject var model: AppModel
    @State private var focalPointHasUnpersistedChange = false
    @State private var focalPointPersistenceTask: Task<Void, Never>?
    @State private var zoomHasUnpersistedChange = false
    @State private var zoomPersistenceTask: Task<Void, Never>?

    private var assignment: DisplayAssignment { model.assignment(for: display.id) }
    private var selected: WallpaperItem { model.item(for: display.id) ?? WallpaperItem.builtIns[0] }

    var body: some View {
        GlassPanel {
            HStack(alignment: .top, spacing: 20) {
                WallpaperArtwork(
                    item: selected,
                    isPaused: true,
                    scaleMode: assignment.scaleMode,
                    focalPoint: assignment.focalPoint,
                    zoom: assignment.zoom,
                    fitBackgroundHex: assignment.fitBackgroundHex
                )
                .aspectRatio(display.frame.width / max(display.frame.height, 1), contentMode: .fit)
                .frame(width: 250, height: 160)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).stroke(MotionpaperStyle.border) }

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(display.name).font(.title3.bold())
                            Text(
                                "\(Int(display.pixelSize.width))×\(Int(display.pixelSize.height)) · up to \(display.maximumFramesPerSecond) Hz"
                            )
                            .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if display.isMain {
                            Text("MAIN").font(.caption2.bold()).foregroundStyle(MotionpaperStyle.accent)
                        }
                    }

                    if !model.state.preferences.linkDisplays {
                        Picker(
                            "Wallpaper",
                            selection: Binding(
                                get: { selected.id },
                                set: { id in
                                    if let item = model.state.wallpaper(id: id) {
                                        model.setWallpaper(item, displayID: display.id)
                                    }
                                }
                            )
                        ) {
                            ForEach(model.wallpapers) { item in
                                let isAvailable = model.isWallpaperAvailable(item)
                                Text(isAvailable ? item.title : "\(item.title) — Source Missing")
                                    .tag(item.id)
                                    .disabled(!isAvailable)
                            }
                        }
                    }

                    Picker(
                        "Crop",
                        selection: Binding(
                            get: { assignment.scaleMode },
                            set: { model.setScaleMode($0, displayID: display.id) }
                        )
                    ) {
                        ForEach(WallpaperScaleMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 7) {
                        Text("Focal point").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        FocalPointControl(
                            point: assignment.focalPoint,
                            onChange: { updateFocalPoint($0) },
                            onCommit: { commitFocalPoint($0) }
                        )
                        .frame(height: 42)
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Scene zoom").font(.caption.weight(.semibold))
                                Text("Magnifies around the focal point on this display only.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(Int((assignment.zoom * 100).rounded()))%")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                            Button("Reset") {
                                resetZoom()
                            }
                            .buttonStyle(.borderless)
                            .disabled(abs(assignment.zoom - 1) < 0.001)
                        }
                        Slider(
                            value: Binding(
                                get: { assignment.zoom },
                                set: { updateZoom($0) }
                            ),
                            in: DisplayAssignment.zoomRange,
                            step: 0.01,
                            onEditingChanged: { editing in
                                if !editing { commitZoom() }
                            }
                        )
                        .tint(MotionpaperStyle.accent)
                        .accessibilityLabel("Scene zoom for \(display.name)")
                        .accessibilityValue("\(Int((assignment.zoom * 100).rounded())) percent")
                    }
                }
            }
            .padding(18)
        }
        .onDisappear {
            commitPendingFocalPoint()
            commitPendingZoom()
        }
    }

    private func updateFocalPoint(_ point: NormalizedPoint) {
        model.setFocalPoint(point, displayID: display.id, persistChange: false)
        focalPointHasUnpersistedChange = true
        focalPointPersistenceTask?.cancel()
        focalPointPersistenceTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            focalPointPersistenceTask = nil
            persistCurrentFocalPoint()
        }
    }

    private func commitFocalPoint(_ point: NormalizedPoint) {
        focalPointPersistenceTask?.cancel()
        focalPointPersistenceTask = nil
        guard
            focalPointHasUnpersistedChange
                || model.assignment(for: display.id).focalPoint != point
        else { return }
        focalPointHasUnpersistedChange = false
        model.setFocalPoint(point, displayID: display.id)
    }

    private func commitPendingFocalPoint() {
        guard focalPointHasUnpersistedChange else { return }
        focalPointPersistenceTask?.cancel()
        focalPointPersistenceTask = nil
        persistCurrentFocalPoint()
    }

    private func persistCurrentFocalPoint() {
        guard focalPointHasUnpersistedChange else { return }
        focalPointHasUnpersistedChange = false
        model.setFocalPoint(
            model.assignment(for: display.id).focalPoint,
            displayID: display.id
        )
    }

    private func updateZoom(_ zoom: Double) {
        model.setZoom(zoom, displayID: display.id, persistChange: false)
        zoomHasUnpersistedChange = true
        zoomPersistenceTask?.cancel()
        zoomPersistenceTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            zoomPersistenceTask = nil
            persistCurrentZoom()
        }
    }

    private func commitZoom() {
        zoomPersistenceTask?.cancel()
        zoomPersistenceTask = nil
        guard zoomHasUnpersistedChange else { return }
        persistCurrentZoom()
    }

    private func commitPendingZoom() {
        guard zoomHasUnpersistedChange else { return }
        commitZoom()
    }

    private func resetZoom() {
        zoomPersistenceTask?.cancel()
        zoomPersistenceTask = nil
        zoomHasUnpersistedChange = false
        model.setZoom(1, displayID: display.id)
    }

    private func persistCurrentZoom() {
        guard zoomHasUnpersistedChange else { return }
        zoomHasUnpersistedChange = false
        model.setZoom(
            model.assignment(for: display.id).zoom,
            displayID: display.id
        )
    }
}

private struct FocalPointControl: View {
    let point: NormalizedPoint
    let onChange: (NormalizedPoint) -> Void
    let onCommit: (NormalizedPoint) -> Void

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(0.07))
                    .overlay { RoundedRectangle(cornerRadius: 8).stroke(MotionpaperStyle.border) }
                Path { path in
                    path.move(to: CGPoint(x: proxy.size.width / 2, y: 0))
                    path.addLine(to: CGPoint(x: proxy.size.width / 2, y: proxy.size.height))
                    path.move(to: CGPoint(x: 0, y: proxy.size.height / 2))
                    path.addLine(to: CGPoint(x: proxy.size.width, y: proxy.size.height / 2))
                }
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
                Circle()
                    .fill(MotionpaperStyle.accent)
                    .overlay { Circle().stroke(.white.opacity(0.8), lineWidth: 2) }
                    .shadow(color: MotionpaperStyle.accent.opacity(0.6), radius: 5)
                    .frame(width: 14, height: 14)
                    .position(x: proxy.size.width * point.x, y: proxy.size.height * point.y)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onChange(normalizedPoint(for: value.location, in: proxy.size))
                    }
                    .onEnded { value in
                        onCommit(normalizedPoint(for: value.location, in: proxy.size))
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Wallpaper focal point")
        .accessibilityValue("\(Int(point.x * 100)) percent from left, \(Int(point.y * 100)) percent from top")
        .accessibilityAdjustableAction { direction in
            let step = 0.1
            switch direction {
            case .increment:
                onCommit(NormalizedPoint(x: point.x + step, y: point.y + step))
            case .decrement:
                onCommit(NormalizedPoint(x: point.x - step, y: point.y - step))
            @unknown default:
                break
            }
        }
        .accessibilityAction(named: "Move left") {
            onCommit(NormalizedPoint(x: point.x - 0.1, y: point.y))
        }
        .accessibilityAction(named: "Move right") {
            onCommit(NormalizedPoint(x: point.x + 0.1, y: point.y))
        }
        .accessibilityAction(named: "Move up") {
            onCommit(NormalizedPoint(x: point.x, y: point.y - 0.1))
        }
        .accessibilityAction(named: "Move down") {
            onCommit(NormalizedPoint(x: point.x, y: point.y + 0.1))
        }
        .focusable()
        .onKeyPress(.leftArrow) {
            onCommit(NormalizedPoint(x: point.x - 0.05, y: point.y))
            return .handled
        }
        .onKeyPress(.rightArrow) {
            onCommit(NormalizedPoint(x: point.x + 0.05, y: point.y))
            return .handled
        }
        .onKeyPress(.upArrow) {
            onCommit(NormalizedPoint(x: point.x, y: point.y - 0.05))
            return .handled
        }
        .onKeyPress(.downArrow) {
            onCommit(NormalizedPoint(x: point.x, y: point.y + 0.05))
            return .handled
        }
    }

    private func normalizedPoint(for location: CGPoint, in size: CGSize) -> NormalizedPoint {
        NormalizedPoint(
            x: location.x / max(size.width, 1),
            y: location.y / max(size.height, 1)
        )
    }
}
