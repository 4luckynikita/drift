import AppKit
import Foundation
import MotionpaperCore

@MainActor
enum DiagnosticsExporter {
    static func text(
        state: PersistedState,
        displays: [DisplaySnapshot],
        status: PlaybackStatus,
        screenSaverInstalled: Bool? = nil,
        nativeLockStatus: NativeAerialInstallationStatus? = nil,
        nativeLockSupported: Bool? = nil
    ) -> String {
        let process = ProcessInfo.processInfo
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        let architecture = process.processorCount > 0 ? machineArchitecture() : "unknown"
        let displayLines = displays.map {
            "- \($0.name): \(Int($0.pixelSize.width))×\(Int($0.pixelSize.height)) @ up to \($0.maximumFramesPerSecond) Hz"
        }.joined(separator: "\n")
        let mediaLines = state.importedWallpapers.map { item in
            switch item.source {
            case .video:
                guard let metadata = item.metadata else {
                    return "- Imported video: metadata unavailable"
                }
                return
                    "- Imported video: \(metadata.width)×\(metadata.height), \(String(format: "%.2f", metadata.nominalFrameRate)) fps, \(metadata.codec), \(String(format: "%.1f", metadata.duration)) s"
            case .customGradient(let proposedDefinition):
                let definition = proposedDefinition.repaired()
                let fieldLabel = definition.fields.count == 1 ? "field" : "fields"
                return
                    "- Custom gradient: \(definition.fields.count) \(fieldLabel), \(String(format: "%.2f", definition.motionSpeed))× tempo, \(String(format: "%.2f", definition.motionAmount)) motion, \(String(format: "%.2f", definition.fieldScale))× field scale"
            case .procedural(let scene):
                return "- Built-in gradient: \(scene.name)"
            }
        }.joined(separator: "\n")
        let eventLines = DiagnosticsLog.shared.events.suffix(100).map {
            "- \(ISO8601DateFormatter().string(from: $0.date)) [\($0.level)] \($0.message)"
        }.joined(separator: "\n")
        let lockScreenLines = [
            screenSaverInstalled.map { "- Screen Saver companion installed: \($0 ? "yes" : "no")" },
            nativeLockSupported.map { "- Native Lock Screen platform gate: \($0 ? "supported" : "unsupported")" },
            nativeLockStatus.map { "- Native Lock Screen state: \($0.state.rawValue)" },
            nativeLockStatus.map {
                "- Native wallpaper selection active: \($0.wallpaperStoreSelectsAsset ? "yes" : "no")"
            },
        ].compactMap { $0 }.joined(separator: "\n")

        return """
            Motionpaper Diagnostics
            =======================
            Generated: \(ISO8601DateFormatter().string(from: Date()))
            App version: \(version)
            macOS: \(process.operatingSystemVersionString)
            Architecture: \(architecture)
            Playback status: \(status.label)
            Energy profile: \(state.preferences.energyProfile.label)
            Linked displays: \(state.preferences.linkDisplays)

            Displays
            --------
            \(displayLines.isEmpty ? "- No active displays reported" : displayLines)

            Media (paths and names redacted)
            --------------------------------
            \(mediaLines.isEmpty ? "- No imported media" : mediaLines)

            Lock Screen
            -----------
            \(lockScreenLines.isEmpty ? "- Status unavailable" : lockScreenLines)

            Recent events
            -------------
            \(eventLines.isEmpty ? "- None" : eventLines)
            """
    }

    static func export(
        state: PersistedState,
        displays: [DisplaySnapshot],
        status: PlaybackStatus,
        screenSaverInstalled: Bool? = nil,
        nativeLockStatus: NativeAerialInstallationStatus? = nil,
        nativeLockSupported: Bool? = nil
    ) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Motionpaper Diagnostics.txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text(
                state: state,
                displays: displays,
                status: status,
                screenSaverInstalled: screenSaverInstalled,
                nativeLockStatus: nativeLockStatus,
                nativeLockSupported: nativeLockSupported
            ).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private static func machineArchitecture() -> String {
        var info = utsname()
        uname(&info)
        let mirror = Mirror(reflecting: info.machine)
        return mirror.children.reduce(into: "") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            result.append(Character(UnicodeScalar(UInt8(value))))
        }
    }
}
