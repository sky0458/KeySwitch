import AppKit
import HIDBridge

final class DeviceObserver {
    private var tokens: [NSObjectProtocol] = []
    private var wakeToken: NSObjectProtocol?
    private var task: DispatchWorkItem?
    private let callback: () -> Void
    init(callback: @escaping () -> Void) { self.callback = callback }
    @discardableResult
    func start() -> Bool {
        if tokens.isEmpty {
            tokens.append(NotificationCenter.default.addObserver(forName: Notification.Name("KeySwitchHIDChanged"), object: nil, queue: .main) { [weak self] _ in self?.schedule() })
            tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.schedule() })
            wakeToken = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.schedule() }
        }
        return KSStartDeviceObserver()
    }
    private func schedule() {
        task?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.callback() }
        task = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
    deinit {
        task?.cancel()
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        if let wakeToken { NSWorkspace.shared.notificationCenter.removeObserver(wakeToken) }
        KSStopDeviceObserver()
    }
}
