import AppKit
import MotionpaperCore
import SwiftUI

struct GradientEditorConfiguration: Identifiable {
    let id = UUID()
    let replacingItemID: UUID?
    let title: String
    let definition: ProceduralGradientDefinition
    let originLabel: String
    let honorReduceMotion: Bool

    var isEditing: Bool { replacingItemID != nil }
}

struct GradientEditorView: View {
    let configuration: GradientEditorConfiguration
    let onSave: (_ title: String, _ definition: ProceduralGradientDefinition, _ apply: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var title: String
    @State private var draft: ProceduralGradientDefinition
    @State private var previewIsPaused = false
    @State private var invalidColorInputIDs: Set<String> = []
    @State private var saveIsPending = false
    @State private var editorRevision = UUID()

    init(
        configuration: GradientEditorConfiguration,
        onSave: @escaping (_ title: String, _ definition: ProceduralGradientDefinition, _ apply: Bool) -> Void
    ) {
        self.configuration = configuration
        self.onSave = onSave
        _title = State(initialValue: configuration.title)
        _draft = State(initialValue: configuration.definition.repaired())
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.fields.isEmpty
            && invalidColorInputIDs.isEmpty
    }

    private var reduceMotionIsActive: Bool {
        configuration.honorReduceMotion && reduceMotion
    }

    var body: some View {
        VStack(spacing: 0) {
            editorHeader
            Divider()
            HSplitView {
                previewColumn
                    .frame(minWidth: 330, idealWidth: 400, maxWidth: 480)
                controlsColumn
                    .id(editorRevision)
                    .frame(minWidth: 420, maxWidth: .infinity)
            }
            Divider()
            actionBar
        }
        .frame(minWidth: 840, idealWidth: 980, minHeight: 650, idealHeight: 760)
        .background(MotionBackground())
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
    }

    private var editorHeader: some View {
        HStack(spacing: 14) {
            Image(systemName: "paintpalette.fill")
                .font(.title2)
                .foregroundStyle(MotionpaperStyle.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(configuration.isEditing ? "Edit Gradient" : "Create Gradient")
                    .font(.title2.bold())
                Text(configuration.originLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Reset") {
                title = configuration.title
                draft = configuration.definition.repaired()
                invalidColorInputIDs.removeAll()
                editorRevision = UUID()
            }
            .help("Restore every value from when this editor opened")
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            ZStack(alignment: .bottomTrailing) {
                GradientArtwork(
                    definition: draft,
                    isPaused: previewIsPaused,
                    honorReduceMotion: configuration.honorReduceMotion,
                    playbackRate: 1
                )
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(MotionpaperStyle.border, lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.32), radius: 18, y: 8)

                if reduceMotionIsActive {
                    Label("Reduce Motion active", systemImage: "figure.walk.motion")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(.black.opacity(0.62), in: Capsule())
                        .padding(12)
                        .help("Preview is frozen because Honor Reduce Motion is enabled in Playback")
                } else {
                    Button {
                        previewIsPaused.toggle()
                    } label: {
                        Label(
                            previewIsPaused ? "Play Preview" : "Pause Preview",
                            systemImage: previewIsPaused ? "play.fill" : "pause.fill"
                        )
                        .labelStyle(.iconOnly)
                        .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.black.opacity(0.62))
                    .clipShape(Circle())
                    .padding(12)
                    .help(previewIsPaused ? "Play preview" : "Pause preview")
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Label("Exact live preview", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                Text(
                    "This is the same renderer used on the desktop and in Motionpaper's native Lock Screen copy. Changes remain a private draft until you save."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            GlassPanel {
                VStack(alignment: .leading, spacing: 10) {
                    Text("MOTION PATTERN")
                        .font(.caption2.bold())
                        .foregroundStyle(.tertiary)
                    Text("Seed \(draft.motionSeed)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button {
                        regenerateMotionPattern()
                    } label: {
                        Label("Regenerate Motion", systemImage: "dice.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Text("Colors stay the same; only their repeatable paths change.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(14)
            }
            Spacer(minLength: 0)
        }
        .padding(22)
    }

    private var controlsColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("NAME")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    TextField("Gradient name", text: $title)
                        .textFieldStyle(.roundedBorder)
                        .font(.headline)
                        .accessibilityLabel("Gradient name")
                }

                editorSection(title: "Canvas", subtitle: "Used by single-color gradients, which fade into it.") {
                    RGBColorEditor(
                        title: "Background",
                        color: $draft.background,
                        onValidityChange: { updateColorValidity(id: "background", isValid: $0) }
                    )
                }

                editorSection(
                    title: "Motion",
                    subtitle: "Wallpaper speed is multiplied by the app-wide speed in Playback."
                ) {
                    VStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Picker("Movement", selection: $draft.motionStyle) {
                                ForEach(ProceduralMotionStyle.allCases) { style in
                                    Text(style.name).tag(style)
                                }
                            }
                            .pickerStyle(.segmented)
                            Text(draft.motionStyle.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ValueSlider(
                            title: "Gradient speed",
                            value: $draft.motionSpeed,
                            range: ProceduralGradientDefinition.motionSpeedRange,
                            step: 0.05,
                            formattedValue: { String(format: "%.2f×", $0) }
                        )
                        ValueSlider(
                            title: "Motion amount",
                            value: $draft.motionAmount,
                            range: ProceduralGradientDefinition.motionAmountRange,
                            step: 0.05,
                            formattedValue: { "\(Int(($0 * 100).rounded()))%" }
                        )
                        ValueSlider(
                            title: "Overall field scale",
                            value: $draft.fieldScale,
                            range: ProceduralGradientDefinition.fieldScaleRange,
                            step: 0.05,
                            formattedValue: { "\(Int(($0 * 100).rounded()))%" }
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Color Fields").font(.headline)
                            Text(
                                "Colors share the canvas and blend where they meet. Strength sets a color’s share; spread sets how softly it blends."
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(draft.fields.count) / 8")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(draft.fields.count > 6 ? .orange : .secondary)
                    }

                    ForEach(Array(draft.fields.enumerated()), id: \.element.id) { index, field in
                        GradientFieldEditor(
                            index: index,
                            field: fieldBinding(id: field.id),
                            canMoveUp: index > 0,
                            canMoveDown: index + 1 < draft.fields.count,
                            canDuplicate: draft.fields.count < ProceduralGradientDefinition.fieldCountRange.upperBound,
                            canRemove: draft.fields.count > ProceduralGradientDefinition.fieldCountRange.lowerBound,
                            moveUp: { moveField(at: index, offset: -1) },
                            moveDown: { moveField(at: index, offset: 1) },
                            duplicate: { duplicateField(id: field.id) },
                            remove: { removeField(id: field.id) },
                            onColorValidityChange: {
                                updateColorValidity(id: "field-\(field.id.uuidString)", isValid: $0)
                            }
                        )
                    }

                    Button {
                        addField()
                    } label: {
                        Label(
                            draft.fields.count >= 6 ? "Add Advanced Field" : "Add Color Field",
                            systemImage: "plus.circle.fill"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(draft.fields.count >= ProceduralGradientDefinition.fieldCountRange.upperBound)

                    if draft.fields.count >= 6 {
                        Text(
                            draft.fields.count == 6
                                ? "Six fields is the recommended maximum for smooth battery-friendly playback. Two additional fields are available for advanced compositions."
                                : "Advanced field count: richer overlap uses more rendering work on every display."
                        )
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(22)
        }
    }

    private var actionBar: some View {
        HStack {
            Text(configuration.isEditing ? "Saving updates this library item." : "Saving adds a new library item.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .disabled(saveIsPending)
            Button("Save") { save(apply: false) }
                .disabled(!canSave || saveIsPending)
            Button("Save & Apply") { save(apply: true) }
                .buttonStyle(.borderedProminent)
                .tint(MotionpaperStyle.accent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave || saveIsPending)
        }
        .controlSize(.large)
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private func editorSection<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                content()
            }
            .padding(16)
        }
    }

    private func fieldBinding(id: UUID) -> Binding<ProceduralGradientField> {
        Binding(
            get: {
                draft.fields.first(where: { $0.id == id })
                    ?? ProceduralGradientField(
                        id: id,
                        color: ProceduralRGBA(red: 0.5, green: 0.4, blue: 1, alpha: 1)
                    )
            },
            set: { replacement in
                guard let index = draft.fields.firstIndex(where: { $0.id == id }) else { return }
                draft.fields[index] = replacement
            }
        )
    }

    private func addField() {
        guard draft.fields.count < ProceduralGradientDefinition.fieldCountRange.upperBound else { return }
        let palette: [ProceduralRGBA] = [
            ProceduralRGBA(red: 0.96, green: 0.20, blue: 0.44, alpha: 1),
            ProceduralRGBA(red: 0.14, green: 0.72, blue: 1.00, alpha: 1),
            ProceduralRGBA(red: 0.58, green: 0.22, blue: 1.00, alpha: 1),
            ProceduralRGBA(red: 1.00, green: 0.58, blue: 0.12, alpha: 1),
        ]
        draft.fields.append(
            ProceduralGradientField(
                color: palette[draft.fields.count % palette.count],
                strength: 0.68,
                spread: 1
            )
        )
    }

    private func duplicateField(id: UUID) {
        guard draft.fields.count < ProceduralGradientDefinition.fieldCountRange.upperBound,
            let index = draft.fields.firstIndex(where: { $0.id == id })
        else { return }
        var copy = draft.fields[index]
        copy.id = UUID()
        draft.fields.insert(copy, at: index + 1)
    }

    private func removeField(id: UUID) {
        guard draft.fields.count > ProceduralGradientDefinition.fieldCountRange.lowerBound else { return }
        invalidColorInputIDs.remove("field-\(id.uuidString)")
        draft.fields.removeAll { $0.id == id }
    }

    private func moveField(at index: Int, offset: Int) {
        let destination = index + offset
        guard draft.fields.indices.contains(index), draft.fields.indices.contains(destination) else { return }
        draft.fields.swapAt(index, destination)
    }

    private func regenerateMotionPattern() {
        var generator = SystemRandomNumberGenerator()
        var seed = UInt64.random(in: 1...UInt64.max, using: &generator)
        while seed == draft.motionSeed {
            seed = UInt64.random(in: 1...UInt64.max, using: &generator)
        }
        draft.motionSeed = seed
    }

    private func save(apply: Bool) {
        guard canSave, !saveIsPending else { return }
        saveIsPending = true

        // Formatter-backed number fields publish their final edit when the
        // first responder resigns. End editing explicitly, then save on the
        // next run-loop turn so persistence captures the visible value.
        NSApp.keyWindow?.makeFirstResponder(nil)
        DispatchQueue.main.async {
            guard canSave else {
                saveIsPending = false
                return
            }
            onSave(title, draft.repaired(), apply)
            dismiss()
        }
    }

    private func updateColorValidity(id: String, isValid: Bool) {
        if isValid {
            invalidColorInputIDs.remove(id)
        } else {
            invalidColorInputIDs.insert(id)
        }
    }
}

private struct GradientFieldEditor: View {
    let index: Int
    @Binding var field: ProceduralGradientField
    let canMoveUp: Bool
    let canMoveDown: Bool
    let canDuplicate: Bool
    let canRemove: Bool
    let moveUp: () -> Void
    let moveDown: () -> Void
    let duplicate: () -> Void
    let remove: () -> Void
    let onColorValidityChange: (Bool) -> Void

    var body: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Circle()
                        .fill(Color(nsColor: field.color.nsColor))
                        .frame(width: 12, height: 12)
                        .overlay { Circle().stroke(.white.opacity(0.55), lineWidth: 1) }
                    Text("Field \(index + 1)").font(.subheadline.bold())
                    Spacer()
                    Button(action: moveUp) { Image(systemName: "arrow.up") }
                        .disabled(!canMoveUp)
                        .help("Move field up")
                    Button(action: moveDown) { Image(systemName: "arrow.down") }
                        .disabled(!canMoveDown)
                        .help("Move field down")
                    Button(action: duplicate) { Image(systemName: "plus.square.on.square") }
                        .disabled(!canDuplicate)
                        .help("Duplicate field")
                    Button(role: .destructive, action: remove) { Image(systemName: "trash") }
                        .disabled(!canRemove)
                        .help(canRemove ? "Remove field" : "A gradient needs at least one field")
                }
                .buttonStyle(.borderless)

                RGBColorEditor(
                    title: "Color",
                    color: $field.color,
                    onValidityChange: onColorValidityChange
                )
                ValueSlider(
                    title: "Strength",
                    value: $field.strength,
                    range: ProceduralGradientField.strengthRange,
                    step: 0.01,
                    formattedValue: { "\(Int(($0 * 100).rounded()))%" }
                )
                ValueSlider(
                    title: "Spread",
                    value: $field.spread,
                    range: ProceduralGradientField.spreadRange,
                    step: 0.05,
                    formattedValue: { "\(Int(($0 * 100).rounded()))%" }
                )
            }
            .padding(14)
        }
    }
}

private struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let formattedValue: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.caption.weight(.semibold))
                Spacer()
                Text(formattedValue(value))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: step)
                .tint(MotionpaperStyle.accent)
                .accessibilityLabel(title)
                .accessibilityValue(formattedValue(value))
        }
    }
}

private struct RGBColorEditor: View {
    enum Channel { case red, green, blue }

    let title: String
    @Binding var color: ProceduralRGBA
    let onValidityChange: (Bool) -> Void
    @State private var hexText: String
    @FocusState private var hexIsFocused: Bool

    init(
        title: String,
        color: Binding<ProceduralRGBA>,
        onValidityChange: @escaping (Bool) -> Void
    ) {
        self.title = title
        _color = color
        self.onValidityChange = onValidityChange
        _hexText = State(initialValue: color.wrappedValue.hexRGB)
    }

    private var hexIsValid: Bool { ProceduralRGBA(hexRGB: hexText) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                ColorPicker(
                    title,
                    selection: Binding(
                        get: { Color(nsColor: color.nsColor) },
                        set: { newValue in
                            color = ProceduralRGBA(nsColor: NSColor(newValue))
                        }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden()
                Text(title).font(.caption.weight(.semibold))
                Spacer()
                TextField("#RRGGBB", text: $hexText)
                    .font(.system(.caption, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 92)
                    .focused($hexIsFocused)
                    .onSubmit { commitHex() }
                    .overlay {
                        if !hexIsValid {
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(.red.opacity(0.8), lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel("\(title) hexadecimal color")
            }

            if !hexIsValid {
                Text("Enter a six-digit hexadecimal color, such as #7A5CFF.")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .accessibilityLabel("Invalid hexadecimal color")
            }

            HStack(spacing: 8) {
                RGBChannelField(label: "R", value: channelBinding(.red))
                RGBChannelField(label: "G", value: channelBinding(.green))
                RGBChannelField(label: "B", value: channelBinding(.blue))
                Spacer(minLength: 0)
            }
        }
        .onAppear { onValidityChange(hexIsValid) }
        .onDisappear { onValidityChange(true) }
        .onChange(of: color) { _, newColor in
            hexText = newColor.hexRGB
        }
        .onChange(of: hexText) { _, newHex in
            let parsed = ProceduralRGBA(hexRGB: newHex)
            onValidityChange(parsed != nil)
            if hexIsFocused, let parsed {
                color = parsed
            }
        }
        .onChange(of: hexIsFocused) { _, isFocused in
            if !isFocused { commitHex() }
        }
    }

    private func channelBinding(_ channel: Channel) -> Binding<Int> {
        Binding(
            get: {
                let value: Double
                switch channel {
                case .red: value = color.red
                case .green: value = color.green
                case .blue: value = color.blue
                }
                return Int((value * 255).rounded())
            },
            set: { proposed in
                let value = Double(min(max(proposed, 0), 255)) / 255
                switch channel {
                case .red: color.red = value
                case .green: color.green = value
                case .blue: color.blue = value
                }
                color.alpha = 1
            }
        )
    }

    private func commitHex() {
        if let parsed = ProceduralRGBA(hexRGB: hexText) {
            color = parsed
        }
        hexText = color.hexRGB
    }
}

private struct RGBChannelField: View {
    let label: String
    @Binding var value: Int

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption2.bold())
                .foregroundStyle(.secondary)
            TextField(label, value: $value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 48)
                .accessibilityLabel("\(label) color channel")
        }
    }
}

private extension ProceduralRGBA {
    var nsColor: NSColor {
        NSColor(
            srgbRed: CGFloat(red),
            green: CGFloat(green),
            blue: CGFloat(blue),
            alpha: 1
        )
    }

    init(nsColor: NSColor) {
        let converted = nsColor.usingColorSpace(.sRGB) ?? nsColor
        self.init(
            red: Double(converted.redComponent),
            green: Double(converted.greenComponent),
            blue: Double(converted.blueComponent),
            alpha: 1
        )
    }

    init?(hexRGB: String) {
        let cleaned =
            hexRGB
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        guard cleaned.count == 6,
            cleaned.unicodeScalars.allSatisfy({
                CharacterSet(charactersIn: "0123456789ABCDEF").contains($0)
            }),
            let value = UInt64(cleaned, radix: 16)
        else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            alpha: 1
        )
    }

    var hexRGB: String {
        let red = Int((min(max(red, 0), 1) * 255).rounded())
        let green = Int((min(max(green, 0), 1) * 255).rounded())
        let blue = Int((min(max(blue, 0), 1) * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }
}

private extension ProceduralMotionStyle {
    var summary: String {
        switch self {
        case .drift: "Each color sways around its own spot. The calmest option."
        case .orbit: "The colors circle the screen together, so each one visits every side."
        case .wander: "Each color takes its own path across the screen, crossing the others."
        }
    }
}
