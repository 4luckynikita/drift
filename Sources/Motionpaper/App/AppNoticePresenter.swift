import AppKit
import Combine

/// Presents each app-wide notice on exactly one active Motionpaper window.
///
/// Central ownership prevents one shared notice from producing an alert in every
/// SwiftUI scene—or reopening a closed menu-bar popover while another window is
/// already presenting the same result.
@MainActor
final class AppNoticePresenter {
    typealias WindowProvider = @MainActor () -> [NSWindow]

    private weak var model: AppModel?
    private let windowProvider: WindowProvider
    private var noticeObservation: AnyCancellable?
    private var sheetObservation: AnyCancellable?
    private var keyWindowObservation: AnyCancellable?
    private var presentation: Presentation?

    init(model: AppModel, windowProvider: @escaping WindowProvider) {
        self.model = model
        self.windowProvider = windowProvider

        noticeObservation = model.$notice.sink { [weak self] _ in
            // @Published emits from willSet; defer so model.notice reflects
            // the value delivered by the publisher.
            DispatchQueue.main.async { [weak self] in
                self?.presentIfPossible()
            }
        }
        sheetObservation = NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification)
            .sink { [weak self] _ in
                self?.presentIfPossible()
            }
        keyWindowObservation = NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .sink { [weak self] _ in
                self?.presentIfPossible()
            }
    }

    func presentIfPossible() {
        guard presentation == nil, let model, let notice = model.notice else { return }
        guard let window = preferredWindow() else { return }
        guard window.attachedSheet == nil else { return }

        let alert = NSAlert()
        alert.alertStyle = notice.alertStyle
        alert.messageText = notice.title
        alert.informativeText = notice.message
        if let action = notice.action {
            alert.addButton(withTitle: action.title)
            alert.addButton(withTitle: "Not Now")
        } else {
            alert.addButton(withTitle: "OK")
        }

        presentation = Presentation(noticeID: notice.id, alert: alert)
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            let presentedNoticeID = self.presentation?.noticeID
            self.presentation = nil
            if response == .alertFirstButtonReturn {
                notice.action?.perform()
            }
            if self.model?.notice?.id == presentedNoticeID {
                self.model?.notice = nil
            }
            self.presentIfPossible()
        }
    }

    private func preferredWindow() -> NSWindow? {
        let visibleWindows = windowProvider().filter { $0.isVisible && !$0.isMiniaturized }
        return visibleWindows.first(where: \.isKeyWindow)
            ?? visibleWindows.first(where: \.isMainWindow)
            ?? visibleWindows.first
    }
}

private struct Presentation {
    let noticeID: UUID
    let alert: NSAlert
}

private extension AppNotice {
    var alertStyle: NSAlert.Style {
        switch kind {
        case .info: .informational
        case .warning: .warning
        case .error: .critical
        }
    }
}

private extension AppNotice.Action {
    var title: String {
        switch self {
        case .openLoginItemsSettings: "Open Login Items"
        }
    }

    func perform() {
        switch self {
        case .openLoginItemsSettings:
            LaunchAtLoginManager.openSystemSettings()
        }
    }
}
