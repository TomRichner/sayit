import AppKit
import Carbon
import Foundation
import SayItCore

@MainActor
final class GlobalHotKeyManager {
    static let shared = GlobalHotKeyManager()

    private static let signature: OSType = 0x5341_5949

    private var hotKeyReferences: [GlobalHotKeyAction: EventHotKeyRef] = [:]
    private var handlerReference: EventHandlerRef?

    private static let arrows: [(GlobalHotKeyAction, Int, Int)] = [
        (.rewind, kVK_LeftArrow, 0), (.forward, kVK_RightArrow, 0),
        (.pause, kVK_DownArrow, 0), (.resume, kVK_UpArrow, 0),
        (.previousWord, kVK_LeftArrow, shiftKey), (.nextWord, kVK_RightArrow, shiftKey),
        (.slower, kVK_DownArrow, shiftKey), (.faster, kVK_UpArrow, shiftKey),
        (.releaseArrows, kVK_Escape, 0)
    ]
    private var session: (job: UUID, pid: pid_t)?
    private var pendingAction: Task<Void, Never>?
    private var hud: NSPanel?
    private var dismissHUD: Task<Void, Never>?

    private init() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(frontAppChanged),
            name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
    }

    @objc private func frontAppChanged() {
        if let session, NSWorkspace.shared.frontmostApplication?.processIdentifier != session.pid {
            releaseArrows()
        }
    }

    func armArrows(job: UUID, pid: pid_t) {
        releaseArrows()
        guard AppState.shared.settings.arrowPlaybackControls,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
        session = (job, pid)
    }

    func updateArrows(job: UUID?, state: PlaybackState) {
        guard let session else { return }
        guard session.job == job else { releaseArrows(); return }
        if hotKeyReferences[.rewind] != nil {
            if state == .finished || state == .failed || state == .idle { releaseArrows() }
            return
        }
        guard state == .playing || state == .paused else { return }
        do {
            for (action, key, modifiers) in Self.arrows {
                try register(.init(keyCode: UInt32(key), carbonModifiers: UInt32(modifiers), keyLabel: ""), for: action)
            }
            showHUD("Arrow keys control playback · Esc to release")
        } catch {
            releaseArrows()
            AppState.shared.presentError("A playback arrow shortcut is already in use.")
        }
    }

    func controls(job: UUID) -> Bool {
        session?.job == job && session?.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    func releaseArrows() {
        pendingAction?.cancel()
        pendingAction = nil
        session = nil
        for (action, _, _) in Self.arrows { unregister(action) }
        dismissHUD?.cancel()
        hud?.orderOut(nil)
    }

    private func showHUD(_ message: String) {
        hud?.orderOut(nil)
        let label = NSTextField(labelWithString: message)
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 32, height: label.frame.height + 20)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        label.setFrameOrigin(NSPoint(x: 16, y: 10))
        panel.contentView?.addSubview(label)
        if let frame = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 48))
        }
        hud = panel
        panel.orderFrontRegardless()
        dismissHUD?.cancel()
        dismissHUD = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }

    func register(
        _ shortcut: GlobalShortcut,
        for action: GlobalHotKeyAction
    ) throws {
        unregister(action)
        try installHandlerIfNeeded()

        let identifier = EventHotKeyID(
            signature: Self.signature,
            id: action.rawValue
        )
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            identifier,
            GetApplicationEventTarget(),
            0,
            &reference
        )
        guard status == noErr, let reference else {
            removeHandlerIfUnused()
            throw CocoaError(.featureUnsupported)
        }
        hotKeyReferences[action] = reference
    }

    func unregister(_ action: GlobalHotKeyAction) {
        if let reference = hotKeyReferences.removeValue(forKey: action) {
            UnregisterEventHotKey(reference)
        }
        removeHandlerIfUnused()
    }

    func unregisterAll() {
        for reference in hotKeyReferences.values {
            UnregisterEventHotKey(reference)
        }
        hotKeyReferences.removeAll()
        removeHandlerIfUnused()
    }

    private func installHandlerIfNeeded() throws {
        guard handlerReference == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let callback: EventHandlerUPP = { _, event, context in
            guard let event, let context else {
                return OSStatus(eventNotHandledErr)
            }
            let manager = Unmanaged<GlobalHotKeyManager>
                .fromOpaque(context)
                .takeUnretainedValue()
            var identifier = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &identifier
            )
            guard status == noErr,
                  identifier.signature == GlobalHotKeyManager.signature,
                  let action = GlobalHotKeyAction(rawValue: identifier.id) else {
                return OSStatus(eventNotHandledErr)
            }
            Task { @MainActor in
                manager.perform(action)
            }
            return noErr
        }
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerReference
        )
        guard installStatus == noErr else {
            throw CocoaError(.featureUnsupported)
        }
    }

    private func perform(_ action: GlobalHotKeyAction) {
        let app = AppState.shared
        if action != .readClipboard && action != .speakSelection {
            frontAppChanged()
            guard session != nil else { return }
        }
        switch action {
        case .readClipboard:
            AppState.shared.readClipboard()
        case .speakSelection:
            app.speakSelectedText()
        case .releaseArrows: releaseArrows()
        default:
            guard let session else { return }
            let previous = pendingAction
            pendingAction = Task {
                await previous?.value
                guard !Task.isCancelled, self.session?.job == session.job else { return }
                if let rate = await app.performArrow(action, job: session.job) {
                    showHUD(String(format: "%.1f×", rate))
                }
            }
        }
    }

    private func removeHandlerIfUnused() {
        guard hotKeyReferences.isEmpty else { return }
        if let handlerReference {
            RemoveEventHandler(handlerReference)
            self.handlerReference = nil
        }
    }
}
