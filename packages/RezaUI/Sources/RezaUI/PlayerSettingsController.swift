import Cocoa
import TGUIKit
import SwiftSignalKit
import InputDataUI
import AlertsUI
import TelegramContext
import TelegramTheme
import Localization
import EnhancedMediaPlayer

public enum PlayerSettingsPage: Equatable { case controls, shortcuts, windows }

public func PlayerSettingsController(
    context: any AccountContextProtocol,
    page: PlayerSettingsPage = .controls,
    navigate: ((ViewController) -> Void)? = nil,
    store: PlayerSettingsStore = .shared
) -> ViewController {
    let values = ValuePromise(store.preferences, ignoreRepeated: true)
    let observer = NotificationCenter.default.addObserver(
        forName: PlayerSettingsStore.didChange,
        object: store,
        queue: .main
    ) { _ in
        values.set(store.preferences)
    }
    weak var weakController: ViewController?
    let navigateTo: (PlayerSettingsPage) -> Void = { next in
        let child = PlayerSettingsController(context: context, page: next, navigate: navigate, store: store)
        if let navigate = navigate {
            navigate(child)
        } else {
            (weakController?.navigationController ?? context.bindings.rootNavigation()).push(child)
        }
    }
    let currentWindow: () -> Window = {
        (weakController?.view.window as? Window) ?? context.window
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(values.get(), appearanceSignal) |> map { p, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let form = RegramLoomDeclarativePage()
        func toggle(_ id: String, _ title: String, _ key: WritableKeyPath<PlayerPreferences, Bool>) -> RegramLoomRow {
            form.toggleRow(id: "player." + id, title: title, on: p[keyPath: key], action: {
                store.update { $0[keyPath: key].toggle() }
            })
        }
        func number(_ id: String, _ title: String, _ key: WritableKeyPath<PlayerPreferences, Double>, _ range: ClosedRange<Double>) -> RegramLoomRow {
            form.linkRow(id: "player." + id, title: title, value: String(format: "%.3g", p[keyPath: key]), action: {
                showModal(with: PlayerNumberModalController(
                    title: title,
                    value: store.preferences[keyPath: key],
                    range: range,
                    updated: { value in
                        store.update { $0[keyPath: key] = value }
                    }
                ), for: currentWindow())
            })
        }
        func choice<T: Equatable>(_ id: String, _ title: String, _ current: T, _ options: [(value: T, title: String)], change: @escaping (T) -> Void) -> RegramLoomRow {
            form.selectorRow(id: "player." + id, title: title, current: current, options: options, onSelect: change)
        }

        switch page {
        case .controls:
            form.section(
                id: "playback",
                header: playerText("播放", "Playback"),
                footer: playerText("使用同一播放会话切换窗口，不会重新打开视频。", "Window changes reuse the current playback session.")
            ) { rows in
                rows.append(toggle("enabled", playerText("增强播放器控制", "Enhanced player controls"), \.enabled))
                rows.append(choice(
                    "default",
                    playerText("打开视频时", "Open videos in"),
                    p.defaultPresentation,
                    [
                        (.gallery, playerText("媒体浏览器", "Gallery")),
                        (.detached, playerText("独立播放器", "Detached player")),
                        (.mini, playerText("迷你画中画", "Mini player"))
                    ]
                ) { mode in
                    store.update { $0.defaultPresentation = mode }
                })
            }
            form.section(id: "customize", header: playerText("自定义", "Customize")) { rows in
                rows.append(form.linkRow(id: "player.shortcuts", title: playerText("键盘快捷键", "Keyboard shortcuts"), action: { navigateTo(.shortcuts) }))
                rows.append(form.linkRow(id: "player.windows", title: playerText("窗口与画中画", "Windows and picture in picture"), action: { navigateTo(.windows) }))
            }
            form.section(id: "seeking", header: playerText("快进与快退", "Seeking")) { rows in
                rows.append(number("seek", playerText("普通步长（秒）", "Normal step (seconds)"), \.seekStep, 0.1...600))
                rows.append(number("fine", playerText("精细步长（秒）", "Fine step (seconds)"), \.fineSeekStep, 0.1...600))
                rows.append(number("large", playerText("大步长（秒）", "Large step (seconds)"), \.largeSeekStep, 0.1...3600))
            }
            form.section(id: "volume_speed", header: playerText("音量与倍速", "Volume and speed")) { rows in
                rows.append(number("volume", playerText("音量步长（%）", "Volume step (%)"), \.volumeStep, 1...25))
                rows.append(number("speed", playerText("倍速步长", "Speed step"), \.speedStep, 0.05...0.5))
                rows.append(number("boost", playerText("按住时的临时倍速", "Temporary speed while holding"), \.temporarySpeed, 0.25...2.5))
                rows.append(toggle("rememberSpeed", playerText("记住最后使用的倍速", "Remember playback speed"), \.rememberSpeed))
            }
            form.section(id: "mouse_feedback", header: playerText("鼠标与提示", "Mouse and feedback")) { rows in
                rows.append(choice(
                    "scroll",
                    playerText("滚轮 / 双指滚动", "Wheel / two-finger scroll"),
                    p.scrollAction,
                    [
                        (.volume, playerText("音量", "Volume")),
                        (.seek, playerText("进度", "Seek")),
                        (.none, playerText("不接管", "Disabled"))
                    ]
                ) { mode in
                    store.update { $0.scrollAction = mode }
                })
                rows.append(choice(
                    "double",
                    playerText("双击视频", "Double-click video"),
                    p.doubleClick,
                    [
                        (.fullscreen, playerText("全屏", "Fullscreen")),
                        (.playPause, playerText("播放 / 暂停", "Play / pause")),
                        (.regionalSeek, playerText("分区快进快退", "Regional seeking")),
                        (.none, playerText("不接管", "Disabled"))
                    ]
                ) { mode in
                    store.update { $0.doubleClick = mode }
                })
                rows.append(toggle("osd", playerText("显示操作提示", "Show on-screen feedback"), \.showOSD))
            }
        case .windows:
            form.section(
                id: "detached",
                header: playerText("独立播放器", "Detached player"),
                footer: playerText("关闭或最小化聊天窗口不会停止独立播放；关闭播放器暂停视频。", "Closing or minimizing the chat window does not stop playback. Closing the player pauses it.")
            ) { rows in
                rows.append(toggle("rememberWindow", playerText("记住窗口大小和位置", "Remember window size and position"), \.rememberWindow))
                rows.append(toggle("top", playerText("默认置顶", "Keep on top by default"), \.detachedOnTop))
                rows.append(toggle("spaces", playerText("显示在所有桌面", "Show on all Spaces"), \.detachedAllSpaces))
            }
            form.section(id: "mini", header: playerText("迷你画中画", "Mini player")) { rows in
                rows.append(toggle("miniTop", playerText("默认置顶", "Keep on top by default"), \.miniOnTop))
                rows.append(toggle("miniSpaces", playerText("显示在所有桌面", "Show on all Spaces"), \.miniAllSpaces))
                rows.append(toggle("snap", playerText("靠近角落时吸附", "Snap near screen corners"), \.snapToCorners))
            }
            form.section(
                id: "controls_bar",
                header: playerText("控制栏", "Controls"),
                footer: playerText("在独立播放器中可直接将控制条拖到窗口外，或拖回窗口内归位。", "Drag the controls bar outside the detached player window to float it, or drag it back inside to dock.")
            ) { rows in
                rows.append(toggle("externalControls", playerText("默认将独立窗口控制条外置", "Float detached controls outside window"), \.detachedExternalControls))
                rows.append(toggle("keepExternalVisible", playerText("外置控制条始终显示", "Keep external controls visible"), \.keepExternalControlsVisible))
                rows.append(number("hide", playerText("自动隐藏等待时间（秒）", "Auto-hide delay (seconds)"), \.controlsHideDelay, 0.5...15))
            }
        case .shortcuts:
            form.section(
                id: "shortcuts",
                header: playerText("键盘快捷键", "Keyboard shortcuts"),
                footer: playerText("点击录入。支持 Hyper 组合；仅播放器获得焦点时生效，不拦截文本编辑。", "Click to record, including Hyper combinations. Player shortcuts never intercept text editing.")
            ) { rows in
                for action in PlayerAction.allCases {
                    let key = p.shortcuts[action.rawValue]?.display ?? playerText("未设置", "Unassigned")
                    rows.append(form.linkRow(id: "player." + action.rawValue, title: action.title, value: key, action: {
                        showModal(with: PlayerShortcutRecorderController(action: action, store: store), for: currentWindow())
                    }))
                }
            }
        }

        form.section(id: "reset", header: playerText("重置", "Reset")) { rows in
            rows.append(form.actionRow(
                id: "player.reset",
                title: page == .shortcuts ? playerText("恢复默认快捷键", "Reset shortcuts") : playerText("恢复播放器默认设置", "Reset playback settings"),
                color: "red",
                action: {
                    verifyAlert_button(
                        for: currentWindow(),
                        information: playerText("恢复默认设置？不会影响其他设置。", "Restore defaults? Other settings are unaffected."),
                        successHandler: { _ in
                            if page == .shortcuts {
                                store.update { $0.shortcuts = PlayerPreferences.defaultShortcuts }
                            } else {
                                store.reset()
                            }
                        }
                    )
                }
            ))
        }

        return (form, form.buildState())
    }

    let title: String
    let pageId: String
    switch page {
    case .controls:
        title = playerText("播放器", "Playback")
        pageId = "controls"
    case .shortcuts:
        title = playerText("键盘快捷键", "Keyboard shortcuts")
        pageId = "shortcuts"
    case .windows:
        title = playerText("窗口与画中画", "Windows and picture in picture")
        pageId = "windows"
    }
    let controller = host.makeController(
        context: context,
        title: title,
        identifier: "player.settings." + pageId,
        state: signal,
        onDeinit: {
            NotificationCenter.default.removeObserver(observer)
        }
    )
    weakController = controller
    return controller
}

private final class PlayerSettingsModalController: ModalViewController {
    private var stack: [ViewController] = []

    init(context: any AccountContextProtocol, store: PlayerSettingsStore) {
        super.init(frame: NSRect(x: 0, y: 0, width: 520, height: 540))
        bar = .init(height: 0)
        let root = PlayerSettingsController(context: context, page: .controls, navigate: { [weak self] next in
            self?.push(next)
        }, store: store)
        stack = [root]
    }

    override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        let isRoot = stack.count <= 1
        let left = isRoot
            ? ModalHeaderData(image: theme.icons.modalClose, handler: { [weak self] in self?.close() })
            : ModalHeaderData(image: theme.icons.chatNavigationBack, handler: { [weak self] in self?.pop() })
        let title = stack.last?.defaultBarTitle ?? playerText("播放器", "Playback")
        return (left, ModalHeaderData(title: title), nil)
    }

    override var dynamicSize: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let current = stack.last {
            mount(current)
        }
        readyOnce()
    }

    override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        stack.last?.view.frame = bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        stack.last?.viewWillAppear(animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        stack.last?.viewDidAppear(animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stack.last?.viewWillDisappear(animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stack.last?.viewDidDisappear(animated)
    }

    private func mount(_ controller: ViewController) {
        controller.loadViewIfNeeded()
        controller._frameRect = bounds
        controller.view.frame = bounds
        controller.view.autoresizingMask = [.width, .height]
        view.addSubview(controller.view)
    }

    func push(_ controller: ViewController) {
        if let previous = stack.last {
            previous.viewWillDisappear(false)
            previous.view.removeFromSuperview()
            previous.viewDidDisappear(false)
        }
        stack.append(controller)
        mount(controller)
        controller.viewWillAppear(false)
        controller.viewDidAppear(false)
        modal?.updateHeader(animated: false)
    }

    func pop() {
        guard stack.count > 1 else { return }
        let removed = stack.removeLast()
        removed.viewWillDisappear(false)
        removed.view.removeFromSuperview()
        removed.viewDidDisappear(false)
        if let current = stack.last {
            mount(current)
            current.viewWillAppear(false)
            current.viewDidAppear(false)
        }
        modal?.updateHeader(animated: false)
    }
}

public func showPlayerSettings(for window: Window, context: any AccountContextProtocol, store: PlayerSettingsStore = .shared) {
    let host = PlayerSettingsModalController(context: context, store: store)
    window.makeKeyAndOrderFront(nil)
    showModal(with: host, for: window)
}

private final class PlayerNumberModalView: View {
    let field = NSTextField(string: "")
    let hint = TextView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        field.isBordered = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.font = .systemFont(ofSize: 13)
        hint.isSelectable = false
        addSubview(field)
        addSubview(hint)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(placeholder: String, value: String, rangeText: String) {
        backgroundColor = theme.colors.background
        field.placeholderString = placeholder
        field.stringValue = value
        let layout = TextViewLayout(.initialize(string: rangeText, color: theme.colors.grayText, font: .normal(.text)), alignment: .left)
        layout.measure(width: max(200, frame.width - 40))
        hint.update(layout)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        field.frame = NSRect(x: 20, y: 18, width: max(100, frame.width - 40), height: 24)
        hint.setFrameOrigin(NSPoint(x: 20, y: field.frame.maxY + 10))
    }
}

private final class PlayerNumberModalController: ModalViewController {
    private let modalTitle: String
    private let initialValue: Double
    private let range: ClosedRange<Double>
    private let updated: (Double) -> Void
    private var monitor: Any?

    init(title: String, value: Double, range: ClosedRange<Double>, updated: @escaping (Double) -> Void) {
        self.modalTitle = title
        self.initialValue = value
        self.range = range
        self.updated = updated
        super.init(frame: NSRect(x: 0, y: 0, width: 380, height: 84))
        bar = .init(height: 0)
    }

    override func viewClass() -> AnyClass { PlayerNumberModalView.self }

    private var numberView: PlayerNumberModalView { view as! PlayerNumberModalView }

    override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        return (
            ModalHeaderData(image: theme.icons.modalClose, handler: { [weak self] in self?.close() }),
            ModalHeaderData(title: modalTitle),
            nil
        )
    }

    override var modalInteractions: ModalInteractions? {
        return ModalInteractions(
            acceptTitle: L.navigation.done,
            accept: { [weak self] in self?.submit() },
            singleButton: true
        )
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        numberView.configure(
            placeholder: modalTitle,
            value: String(format: "%.3g", initialValue),
            rangeText: String(format: "%.3g – %.3g", range.lowerBound, range.upperBound)
        )
        readyOnce()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        _ = window?.makeFirstResponder(numberView.field)
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.view.window, !self.view.isHiddenOrHasHiddenAncestor else { return event }
                return PlayerTextEditing.handle(event, in: window) ? nil : event
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        super.viewWillDisappear(animated)
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    override func returnKeyAction() -> KeyHandlerResult {
        submit()
        return .invoked
    }

    private func submit() {
        let text = numberView.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let number = Double(text), number.isFinite, range.contains(number) else {
            if let window = view.window as? Window {
                alert(for: window, info: playerText("请输入范围内的有效数字。", "Enter a valid number within the range."))
            }
            return
        }
        updated(number)
        close()
    }
}

private final class PlayerShortcutRecorderView: View {
    private let key = TextView()
    private let help = TextView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        key.isSelectable = false
        help.isSelectable = false
        addSubview(key)
        addSubview(help)
        update(message: playerText("按下新的快捷键", "Press a new shortcut"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(message: String) {
        backgroundColor = theme.colors.background
        let measureWidth = max(200, frame.width - 40)
        let label = TextViewLayout(.initialize(string: message, color: theme.colors.text, font: .medium(.title)), alignment: .center)
        label.measure(width: measureWidth)
        key.update(label)
        let text = playerText("Esc 取消 · Delete 清除绑定\n可使用 ⌃ ⌥ ⇧ ⌘ 及 Hyper 组合", "Esc cancels · Delete clears the binding\nControl, Option, Shift, Command and Hyper supported")
        let desc = TextViewLayout(.initialize(string: text, color: theme.colors.grayText, font: .normal(.text)), alignment: .center)
        desc.measure(width: measureWidth)
        help.update(desc)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        key.centerX(y: 22)
        help.centerX(y: 64)
    }
}

public final class PlayerShortcutRecorderController: ModalViewController {
    private let action: PlayerAction
    private let store: PlayerSettingsStore

    public init(action: PlayerAction, store: PlayerSettingsStore) {
        self.action = action
        self.store = store
        super.init(frame: NSRect(x: 0, y: 0, width: 420, height: 125))
        bar = .init(height: 0)
    }

    public override func viewClass() -> AnyClass { PlayerShortcutRecorderView.self }

    public override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        return (
            ModalHeaderData(image: theme.icons.modalClose, handler: { [weak self] in self?.close() }),
            ModalHeaderData(title: action.title),
            nil
        )
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        readyOnce()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        _ = window?.makeFirstResponder(nil)
        window?.set(handler: { [weak self] event in self?.capture(event) ?? .rejected }, with: self, for: .All, priority: .supreme)
    }

    public override func viewDidDisappear(_ animated: Bool) {
        window?.removeAllHandlers(for: self)
        super.viewDidDisappear(animated)
    }

    public func capture(_ event: NSEvent) -> KeyHandlerResult {
        if event.keyCode == 53 {
            close()
            return .invoked
        }
        let shortcut = PlayerShortcut(event.keyCode, event.modifierFlags.rawValue)
        if (event.keyCode == 51 || event.keyCode == 117) && shortcut.modifiers == 0 {
            store.update { $0.shortcuts.removeValue(forKey: action.rawValue) }
            close()
            return .invoked
        }
        let problem: String?
        if shortcut.isReserved {
            problem = playerText("此组合保留给系统", "Reserved system shortcut")
        } else if let conflict = store.preferences.conflict(for: shortcut, except: action) {
            problem = playerText("已用于：", "Assigned to: ") + conflict.title
        } else {
            problem = nil
        }
        if let problem = problem {
            (view as? PlayerShortcutRecorderView)?.update(message: problem)
        } else {
            store.update { $0.shortcuts[action.rawValue] = shortcut }
            close()
        }
        return .invoked
    }
}
