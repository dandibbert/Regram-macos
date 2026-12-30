import Cocoa
import TGUIKit
import SwiftSignalKit
import MediaPlayerCore
import Postbox
import TelegramCore
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import LocalAnimations
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import MessageUtils
import ColorPalette
import InAppSettings
import FoundationUtils
import ObjcUtils
import EnhancedMediaPlayer

public enum PictureInPictureControlMode {
    case normal
    case pip
}

public protocol PictureInPictureControl {
    func pause()
    func play()
    func didExit()
    func isPlaying() -> Bool
    var view: NSView { get }
    var isPictureInPicture: Bool { get }
    func setMode(_ mode: PictureInPictureControlMode, animated: Bool)
}

private final class EnhancedMiniPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class TrackingContainerView: View {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    var onMouseMoved: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExited?()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMouseMoved?()
    }
}

private final class FloatingVideoSession: NSObject, NSWindowDelegate {
    let control: SVideoController
    let item: MGalleryItem
    let viewer: GalleryViewer
    private weak var contentDelegate: InteractionContentViewProtocol?
    private let interactions: (any GalleryContentInteractions)?
    private let type: GalleryAppearType
    private let sourceOrigin: NSPoint
    private var window: NSWindow?
    private var externalControlsWindow: Window?
    private var wasExternalBeforeFullscreen = false
    private var dragMonitor: Any?
    private(set) var presentation: PlayerPresentation
    var forcePaused = false
    private var transitioning = false
    private var pendingPresentation: PlayerPresentation?
    private var pendingReturn = false
    private var settingsObserver: NSObjectProtocol?
    private var screensObserver: NSObjectProtocol?
    private var mouseMonitor: Any?
    private let messageDisposable = MetaDisposable()
    private let rotateDisposable = MetaDisposable()
    private var isQuarterTurn = false
    private var saveWork: DispatchWorkItem?
    private var isChangingWindow = false
    private var lastPreferences: PlayerPreferences
    private(set) var pinned: Bool
    var isFullscreen: Bool { window?.styleMask.contains(.fullScreen) == true }
    var auxiliaryWindow: NSWindow? { externalControlsWindow }
    var hasExternalControls: Bool { externalControlsWindow != nil }

    private var frameKey: String { "EnhancedMediaPlayer.window.\(presentation.rawValue).v1" }
    private let externalOffsetKey = "EnhancedMediaPlayer.externalControlsOffset.v1"

    init(control: SVideoController, item: MGalleryItem, viewer: GalleryViewer, origin: NSPoint,
         delegate: InteractionContentViewProtocol?, interactions: (any GalleryContentInteractions)?, type: GalleryAppearType) {
        self.control = control
        self.item = item
        self.viewer = viewer
        self.contentDelegate = delegate
        self.interactions = interactions
        self.type = type
        self.sourceOrigin = origin
        self.presentation = control.enhancedInitialPresentation
        let p = PlayerSettingsStore.shared.preferences
        self.lastPreferences = p
        self.pinned = presentation == .mini ? p.miniOnTop : p.detachedOnTop
        super.init()
    }

    func start() {
        makeWindow()
        settingsObserver = NotificationCenter.default.addObserver(
            forName: PlayerSettingsStore.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            let p = PlayerSettingsStore.shared.preferences
            if self.presentation == .mini ? p.miniOnTop != self.lastPreferences.miniOnTop : p.detachedOnTop != self.lastPreferences.detachedOnTop {
                self.pinned = self.presentation == .mini ? p.miniOnTop : p.detachedOnTop
            }
            if self.presentation == .detached && !self.isFullscreen && p.detachedExternalControls != self.lastPreferences.detachedExternalControls {
                if p.detachedExternalControls {
                    self.attachExternalControls(at: self.defaultExternalControlsOrigin())
                } else {
                    self.dockExternalControls()
                }
            }
            if p.keepExternalControlsVisible != self.lastPreferences.keepExternalControlsVisible {
                if p.keepExternalControlsVisible {
                    self.control.enhancedCancelControlsHide()
                } else {
                    self.control.enhancedScheduleControlsHide(after: p.controlsHideDelay)
                }
            }
            self.lastPreferences = p
            self.applyWindowPolicy()
        }
        screensObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.keepOnScreen()
        }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            guard let self = self, event.window === self.window else { return event }
            if !(self.window is Window), self.control.genericView.enhancedFinishControlDrag(with: event) {
                self.handlePointerExited(fromPlayer: false)
                return nil
            }
            self.snapIfNeeded()
            if self.presentation == .mini {
                self.handlePointerExited(fromPlayer: false)
            }
            return event
        }
        if let message = item.entry.message {
            var sawMessage = false
            messageDisposable.set((item.context.account.postbox.messageView(message.id) |> deliverOnMainQueue).start(next: { [weak self] value in
                if value.message != nil {
                    sawMessage = true
                } else if sawMessage {
                    self?.close()
                }
            }))
        }
        rotateDisposable.set((item.rotate.get() |> deliverOnMainQueue).start(next: { [weak self] orientation in
            self?.updateQuarterTurn(orientation?.isQuarterTurn == true)
        }))
    }

    private func currentAspectRatio() -> CGFloat {
        let raw = item.notFittedSize
        guard raw.width > 0 && raw.height > 0 else { return 16.0 / 9.0 }
        return isQuarterTurn ? raw.height / raw.width : raw.width / raw.height
    }

    private func updateQuarterTurn(_ quarter: Bool) {
        guard quarter != isQuarterTurn else { return }
        isQuarterTurn = quarter
        guard let window = window, !isFullscreen else { return }
        let ratio = currentAspectRatio()
        window.contentAspectRatio = NSSize(width: ratio, height: 1)
        window.contentMinSize = NSSize(width: max(160, 100 * ratio), height: max(100, 160 / ratio))
        let current = window.frame
        let size = NSSize(width: current.height, height: current.width)
        let origin = NSPoint(x: current.midX - size.width / 2, y: current.midY - size.height / 2)
        window.setFrame(NSRect(origin: origin, size: size), display: true, animate: true)
        keepOnScreen()
    }

    private func fittedRestoredFrame(_ saved: NSRect, ratio: CGFloat, visible: NSRect) -> NSRect {
        let targetArea = saved.width * saved.height
        let width = min(visible.width, max(max(160, 100 * ratio), sqrt(targetArea * ratio)))
        let height = min(visible.height, width / ratio)
        let finalWidth = height * ratio
        let origin = NSPoint(
            x: saved.midX - finalWidth / 2,
            y: saved.midY - height / 2
        )
        return NSRect(origin: origin, size: NSSize(width: finalWidth, height: height))
    }

    private func handlePointerActivity() {
        control.playerShowControls(true)
    }

    private func handlePointerExited(fromPlayer: Bool = false) {
        guard dragMonitor == nil else { return }
        if presentation == .mini {
            if fromPlayer {
                control.enhancedHideControlsImmediately()
                return
            }
            let mouse = NSEvent.mouseLocation
            let inPlayer = window.map { $0.isVisible && NSPointInRect(mouse, $0.frame.insetBy(dx: 1, dy: 1)) } ?? false
            if !inPlayer {
                control.enhancedHideControlsImmediately()
            }
            return
        }
        let mouse = NSEvent.mouseLocation
        let inExternal = externalControlsWindow.map { $0.isVisible && !$0.ignoresMouseEvents && NSPointInRect(mouse, $0.frame) } ?? false
        if inExternal {
            control.enhancedCancelControlsHide()
            return
        }
        if !fromPlayer {
            let inPlayer = window.map { $0.isVisible && NSPointInRect(mouse, $0.frame.insetBy(dx: 1, dy: 1)) } ?? false
            if inPlayer {
                control.playerShowControls(true)
                return
            }
        }
        control.enhancedScheduleControlsHide(after: externalControlsWindow != nil ? 0.35 : 0.2)
    }

    private func defaultExternalControlsOrigin() -> NSPoint {
        let size = control.genericView.enhancedControlsSize
        guard let player = window else { return NSPoint(x: 100, y: 100) }
        let visible = (player.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        if let stored = UserDefaults.standard.string(forKey: externalOffsetKey) {
            let offset = NSPointFromString(stored)
            if offset.x.isFinite && offset.y.isFinite {
                let candidate = NSPoint(
                    x: player.frame.midX + offset.x - size.width / 2,
                    y: player.frame.minY + offset.y
                )
                return clampedExternalOrigin(candidate, size: size, visible: visible)
            }
        }
        let belowY = player.frame.minY - size.height - 12
        let y = belowY >= visible.minY ? belowY : min(visible.maxY - size.height, player.frame.maxY + 12)
        let x = player.frame.midX - size.width / 2
        return clampedExternalOrigin(NSPoint(x: x, y: y), size: size, visible: visible)
    }

    private func clampedExternalOrigin(_ origin: NSPoint, size: NSSize, visible: NSRect) -> NSPoint {
        return NSPoint(
            x: max(visible.minX, min(origin.x, visible.maxX - size.width)),
            y: max(visible.minY, min(origin.y, visible.maxY - size.height))
        )
    }

    private func saveExternalOffset() {
        guard let ext = externalControlsWindow, let player = window else { return }
        let offset = NSPoint(x: ext.frame.midX - player.frame.midX, y: ext.frame.minY - player.frame.minY)
        UserDefaults.standard.set(NSStringFromPoint(offset), forKey: externalOffsetKey)
    }

    private func attachExternalControls(at screenOrigin: NSPoint) {
        guard presentation == .detached, !isFullscreen, let player = window else { return }
        if let existing = externalControlsWindow {
            existing.setFrameOrigin(screenOrigin)
            setExternalControlsHidden(false, animated: false)
            return
        }
        let size = control.genericView.enhancedControlsSize
        let rect = NSRect(origin: screenOrigin, size: size)
        let panel = Window(
            contentRect: rect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.name = "enhanced-video-controls"
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.acceptsMouseMovedEvents = true
        if #available(macOS 10.14, *) {
            panel.appearance = NSAppearance(named: .darkAqua)
        }
        let container = TrackingContainerView(frame: NSRect(origin: .zero, size: size))
        container.backgroundColor = .clear
        container.onMouseEntered = { [weak self] in self?.control.enhancedCancelControlsHide() }
        container.onMouseMoved = { [weak self] in self?.control.enhancedCancelControlsHide() }
        container.onMouseExited = { [weak self] in self?.handlePointerExited() }
        let controlsView = control.genericView.enhancedDetachControlsView(size: size)
        controlsView.frame = container.bounds
        container.addSubview(controlsView)
        panel.contentView = container
        panel.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            guard let self = self else { return .rejected }
            return self.control.genericView.enhancedFinishControlDrag(with: event) ? .invoked : .rejected
        }, with: self, for: .leftMouseUp, priority: .modal)
        externalControlsWindow = panel
        player.addChildWindow(panel, ordered: .above)
        applyWindowPolicy()
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
        panel.orderFront(nil)
    }

    private func dockExternalControls() {
        guard let panel = externalControlsWindow else { return }
        window?.removeChildWindow(panel)
        panel.removeAllHandlers(for: self)
        control.genericView.enhancedReattachControlsView()
        panel.close()
        externalControlsWindow = nil
    }

    func toggleExternalControls() {
        guard presentation == .detached, !isFullscreen else { return }
        if externalControlsWindow != nil {
            dockExternalControls()
            control.enhancedInput?.show(playerText("控制条已收回窗口内", "Controls docked inside window"))
        } else {
            attachExternalControls(at: defaultExternalControlsOrigin())
            saveExternalOffset()
            control.enhancedInput?.show(playerText("控制条已移到窗口外", "Controls floating outside window"))
        }
        control.playerShowControls(true)
    }

    private func setExternalControlsHidden(_ hide: Bool, animated: Bool) {
        guard let panel = externalControlsWindow else { return }
        let effectiveHide = hide && !PlayerSettingsStore.shared.preferences.keepExternalControlsVisible && dragMonitor == nil
        panel.ignoresMouseEvents = effectiveHide
        let targetAlpha: CGFloat = effectiveHide ? 0 : 1
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                panel.animator().alphaValue = targetAlpha
            }
        } else {
            panel.alphaValue = targetAlpha
        }
    }

    private func stopControlsDrag() {
        if let monitor = dragMonitor {
            NSEvent.removeMonitor(monitor)
            dragMonitor = nil
        }
    }

    private func beginControlsDrag(controlsScreenOrigin: NSPoint, mouseScreen: NSPoint) -> Bool {
        guard presentation == .detached, !isFullscreen, window != nil else { return false }
        stopControlsDrag()
        control.enhancedCancelControlsHide()
        var startOrigin = controlsScreenOrigin
        let startMouse = mouseScreen
        var currentSize = externalControlsWindow?.frame.size ?? control.genericView.enhancedCurrentControlsSize
        dragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self = self, let player = self.window else { return event }
            let currentMouse = NSEvent.mouseLocation
            var candidateOrigin = NSPoint(
                x: startOrigin.x + (currentMouse.x - startMouse.x),
                y: startOrigin.y + (currentMouse.y - startMouse.y)
            )
            let candidateRect = NSRect(origin: candidateOrigin, size: currentSize)
            if event.type == .leftMouseDragged {
                if let ext = self.externalControlsWindow {
                    ext.setFrameOrigin(candidateOrigin)
                } else {
                    let pFrame = player.frame
                    let crossedOutside = candidateRect.minX < pFrame.minX - 10
                        || candidateRect.maxX > pFrame.maxX + 10
                        || candidateRect.minY < pFrame.minY - 10
                        || candidateRect.maxY > pFrame.maxY + 10
                    if crossedOutside {
                        let nextSize = self.control.genericView.enhancedControlsSize
                        let dx = (nextSize.width - currentSize.width) / 2
                        let dy = (nextSize.height - currentSize.height) / 2
                        startOrigin.x -= dx
                        startOrigin.y -= dy
                        candidateOrigin.x -= dx
                        candidateOrigin.y -= dy
                        currentSize = nextSize
                        self.attachExternalControls(at: candidateOrigin)
                    } else {
                        self.control.genericView.enhancedSetInternalControlsOrigin(candidateOrigin)
                    }
                }
                return nil
            }
            if event.type == .leftMouseUp {
                self.stopControlsDrag()
                if let ext = self.externalControlsWindow {
                    let center = NSPoint(x: ext.frame.midX, y: ext.frame.midY)
                    if player.frame.contains(center) {
                        self.dockExternalControls()
                    } else {
                        let screen = NSScreen.screens.first(where: { $0.visibleFrame.contains(center) }) ?? player.screen ?? NSScreen.main
                        if let visible = screen?.visibleFrame {
                            ext.setFrameOrigin(self.clampedExternalOrigin(ext.frame.origin, size: ext.frame.size, visible: visible))
                        }
                        self.saveExternalOffset()
                    }
                }
                self.handlePointerExited()
                return nil
            }
            return event
        }
        return true
    }

    private func makeWindow() {
        isChangingWindow = true
        stopControlsDrag()
        dockExternalControls()
        let previousScreen = window?.screen
        control.enhancedInput?.deactivate()
        control.view.removeFromSuperview()
        window?.delegate = nil
        (window as? Window)?.removeAllHandlers(for: control)
        window?.close()
        let screen = previousScreen ?? NSScreen.screens.first(where: { $0.frame.contains(sourceOrigin) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let ratio = currentAspectRatio()
        let width: CGFloat = presentation == .mini ? 340 : min(900, visible.width * 0.75)
        let height = min(visible.height * 0.8, width / ratio)
        let size = NSSize(width: height * ratio, height: height)
        let rect = NSRect(x: visible.maxX - size.width - 24, y: visible.maxY - size.height - 40, width: size.width, height: size.height)
        let next: NSWindow
        if presentation == .mini {
            let panel = EnhancedMiniPanel(
                contentRect: rect,
                styleMask: [.borderless, .resizable, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.hidesOnDeactivate = false
            panel.isFloatingPanel = true
            panel.becomesKeyOnlyIfNeeded = false
            next = panel
        } else {
            let player = Window(
                contentRect: rect,
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            player.name = "enhanced-video-player"
            player.title = playerText("视频", "Video")
            player.titleVisibility = .hidden
            player.titlebarAppearsTransparent = true
            player.styleMask.insert(.fullSizeContentView)
            next = player
        }
        next.isReleasedWhenClosed = false
        next.acceptsMouseMovedEvents = true
        next.isMovableByWindowBackground = true
        next.backgroundColor = presentation == .mini ? .clear : .black
        next.isOpaque = presentation != .mini
        next.hasShadow = true
        next.contentAspectRatio = NSSize(width: ratio, height: 1)
        next.contentMinSize = NSSize(width: max(160, 100 * ratio), height: max(100, 160 / ratio))
        next.delegate = self
        if #available(macOS 10.14, *) {
            next.appearance = NSAppearance(named: .darkAqua)
        }
        let root = TrackingContainerView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        if presentation == .mini {
            root.layer?.cornerRadius = 10
            root.layer?.masksToBounds = true
        }
        root.onMouseEntered = { [weak self] in self?.handlePointerActivity() }
        root.onMouseMoved = { [weak self] in self?.handlePointerActivity() }
        root.onMouseExited = { [weak self] in self?.handlePointerExited(fromPlayer: true) }
        next.contentView = root
        control.view.frame = root.bounds
        control.view.autoresizingMask = [.width, .height]
        root.addSubview(control.view)
        window = next
        control.genericView.enhancedControlDragBegan = { [weak self] origin, mouse in
            return self?.beginControlsDrag(controlsScreenOrigin: origin, mouseScreen: mouse) ?? false
        }
        control.genericView.enhancedSetExternalControlsHidden = { [weak self] hide, animated in
            self?.setExternalControlsHidden(hide, animated: animated)
        }
        if PlayerSettingsStore.shared.preferences.rememberWindow,
           let stored = UserDefaults.standard.string(forKey: frameKey) {
            let saved = NSRectFromString(stored)
            if [saved.minX, saved.minY, saved.width, saved.height].allSatisfy({ $0.isFinite }),
               saved.width >= 160, saved.height >= 100 {
                let targetScreen = NSScreen.screens.first(where: { $0.visibleFrame.contains(NSPoint(x: saved.midX, y: saved.midY)) }) ?? screen
                let targetVisible = targetScreen?.visibleFrame ?? visible
                next.setFrame(fittedRestoredFrame(saved, ratio: ratio, visible: targetVisible), display: false)
            }
        }
        applyWindowPolicy()
        keepOnScreen()
        next.makeKeyAndOrderFront(nil)
        control.enhancedSetPresentation(presentation)
        control.view.frame = root.bounds
        control.genericView.updateLayout(size: root.bounds.size, transition: .immediate)
        if presentation == .detached && PlayerSettingsStore.shared.preferences.detachedExternalControls {
            attachExternalControls(at: defaultExternalControlsOrigin())
        }
        control.playerShowControls(true)
        isChangingWindow = false
    }

    private func applyWindowPolicy() {
        guard let window = window else { return }
        let p = PlayerSettingsStore.shared.preferences
        let targetLevel: NSWindow.Level = isFullscreen ? .normal : (pinned ? .floating : .normal)
        window.level = targetLevel
        if !isFullscreen && !transitioning {
            let all = presentation == .mini ? p.miniAllSpaces : p.detachedAllSpaces
            window.collectionBehavior = presentation == .mini ? [.fullScreenAuxiliary] : [.fullScreenPrimary]
            if all { window.collectionBehavior.insert(.canJoinAllSpaces) }
            if let ext = externalControlsWindow {
                ext.level = targetLevel
                var behavior: NSWindow.CollectionBehavior = [.fullScreenAuxiliary]
                if all { behavior.insert(.canJoinAllSpaces) }
                ext.collectionBehavior = behavior
            }
        }
    }

    func changePresentation(_ mode: PlayerPresentation) {
        guard mode != .gallery else {
            returnToGallery()
            return
        }
        guard presentation != mode else { return }
        if isFullscreen || transitioning {
            pendingPresentation = mode
            if !transitioning { toggleFullscreen() }
            return
        }
        saveFrame()
        presentation = mode
        let p = PlayerSettingsStore.shared.preferences
        pinned = mode == .mini ? p.miniOnTop : p.detachedOnTop
        makeWindow()
    }

    func togglePin() {
        pinned.toggle()
        applyWindowPolicy()
        control.enhancedInput?.show(pinned ? playerText("播放器已置顶", "Player pinned") : playerText("已取消置顶", "Player unpinned"))
    }

    func toggleFullscreen() {
        guard !transitioning else { return }
        if presentation == .mini { changePresentation(.detached) }
        guard let window = window else { return }
        wasExternalBeforeFullscreen = externalControlsWindow != nil
        dockExternalControls()
        window.level = .normal
        if !isFullscreen { window.collectionBehavior = [.fullScreenPrimary] }
        transitioning = true
        window.toggleFullScreen(nil)
    }

    func returnToGallery() {
        if isFullscreen || transitioning {
            pendingReturn = true
            if !transitioning { toggleFullscreen() }
            return
        }
        let wasPlaying = control.isPlaying()
        releaseWindow()
        if floatingVideoSession === self { floatingVideoSession = nil }
        if let current = getGalleryViewer(), current !== viewer { closeGalleryViewer(false) }
        control.enhancedResumeOnGallery = wasPlaying
        control.enhancedSetPresentation(.gallery)
        showGalleryFromPip(item: item, gallery: viewer, delegate: contentDelegate, contentInteractions: interactions, type: type)
    }

    func close() {
        control.pause()
        control.didExit()
        releaseWindow()
        if floatingVideoSession === self { floatingVideoSession = nil }
        control.enhancedSetPresentation(.gallery)
        control.enhancedInput?.deactivate()
        (item as? MGalleryVideoItem)?.resumeGlobalAudioIfNeeded()
    }

    private func releaseWindow() {
        stopControlsDrag()
        dockExternalControls()
        control.genericView.enhancedControlDragBegan = nil
        control.genericView.enhancedSetExternalControlsHidden = nil
        saveFrame()
        saveWork?.cancel()
        control.enhancedInput?.deactivate()
        control.view.removeFromSuperview()
        (window as? Window)?.removeAllHandlers(for: control)
        window?.delegate = nil
        window?.close()
        window = nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        close()
        return false
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        transitioning = true
        if externalControlsWindow != nil {
            wasExternalBeforeFullscreen = true
            dockExternalControls()
        }
        window?.level = .normal
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        transitioning = false
        control.genericView.set(isInFullScreen: true)
        if pendingReturn || pendingPresentation != nil { toggleFullscreen() }
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        transitioning = true
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        transitioning = false
        control.genericView.set(isInFullScreen: false)
        applyWindowPolicy()
        if pendingReturn {
            pendingReturn = false
            returnToGallery()
        } else if let mode = pendingPresentation {
            pendingPresentation = nil
            changePresentation(mode)
        } else if wasExternalBeforeFullscreen {
            wasExternalBeforeFullscreen = false
            attachExternalControls(at: defaultExternalControlsOrigin())
            control.playerShowControls(true)
        }
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        transitioning = false
        applyWindowPolicy()
        if wasExternalBeforeFullscreen {
            wasExternalBeforeFullscreen = false
            attachExternalControls(at: defaultExternalControlsOrigin())
        }
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        transitioning = false
        applyWindowPolicy()
    }

    func windowDidMove(_ notification: Notification) {
        scheduleSave()
    }

    func windowDidResize(_ notification: Notification) {
        if let root = window?.contentView {
            control.view.frame = root.bounds
            control.genericView.updateLayout(size: root.bounds.size, transition: .immediate)
        }
        scheduleSave()
    }

    private func scheduleSave() {
        guard !isChangingWindow, !transitioning else { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveFrame() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func saveFrame() {
        guard PlayerSettingsStore.shared.preferences.rememberWindow,
              let window = window,
              !isFullscreen,
              !transitioning else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: frameKey)
    }

    private func keepOnScreen() {
        guard let window = window, !isFullscreen else { return }
        let screen = NSScreen.screens.first(where: { $0.visibleFrame.contains(NSPoint(x: window.frame.midX, y: window.frame.midY)) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        var frame = window.frame
        let scale = min(1, min(visible.width / frame.width, visible.height / frame.height))
        frame.size = NSSize(width: frame.width * scale, height: frame.height * scale)
        frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
        frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
        window.setFrame(frame, display: true)
        if let ext = externalControlsWindow {
            let extScreen = NSScreen.screens.first(where: { $0.visibleFrame.contains(NSPoint(x: ext.frame.midX, y: ext.frame.midY)) }) ?? screen
            if let extVisible = extScreen?.visibleFrame {
                ext.setFrameOrigin(clampedExternalOrigin(ext.frame.origin, size: ext.frame.size, visible: extVisible))
            }
        }
    }

    private func snapIfNeeded() {
        guard presentation == .mini,
              PlayerSettingsStore.shared.preferences.snapToCorners,
              let window = window,
              let visible = window.screen?.visibleFrame else { return }
        var frame = window.frame
        if abs(frame.minX - visible.minX) < 32 {
            frame.origin.x = visible.minX + 12
        } else if abs(frame.maxX - visible.maxX) < 32 {
            frame.origin.x = visible.maxX - frame.width - 12
        }
        if abs(frame.minY - visible.minY) < 32 {
            frame.origin.y = visible.minY + 12
        } else if abs(frame.maxY - visible.maxY) < 32 {
            frame.origin.y = visible.maxY - frame.height - 12
        }
        if frame != window.frame {
            window.setFrame(frame, display: true, animate: true)
        }
        saveFrame()
    }

    deinit {
        stopControlsDrag()
        messageDisposable.dispose()
        rotateDisposable.dispose()
        saveWork?.cancel()
        if let observer = settingsObserver { NotificationCenter.default.removeObserver(observer) }
        if let observer = screensObserver { NotificationCenter.default.removeObserver(observer) }
        if let monitor = mouseMonitor { NSEvent.removeMonitor(monitor) }
    }
}

private var floatingVideoSession: FloatingVideoSession?

public var hasPictureInPicture: Bool { floatingVideoSession != nil }
var enhancedFloatingIsPinned: Bool { floatingVideoSession?.pinned == true }
var enhancedFloatingIsFullscreen: Bool { floatingVideoSession?.isFullscreen == true }
var enhancedFloatingHasExternalControls: Bool { floatingVideoSession?.hasExternalControls == true }
var enhancedFloatingAuxiliaryWindow: NSWindow? { floatingVideoSession?.auxiliaryWindow }

public func showPipVideo(control: PictureInPictureControl, viewer: GalleryViewer, item: MGalleryItem, origin: NSPoint,
                         delegate: InteractionContentViewProtocol? = nil, contentInteractions: (any GalleryContentInteractions)? = nil, type: GalleryAppearType) {
    guard let video = control as? SVideoController else { return }
    closePipVideo()
    let session = FloatingVideoSession(
        control: video,
        item: item,
        viewer: viewer,
        origin: origin,
        delegate: delegate,
        interactions: contentInteractions,
        type: type
    )
    floatingVideoSession = session
    session.start()
}

func enhancedChangeFloatingPresentation(_ mode: PlayerPresentation) {
    floatingVideoSession?.changePresentation(mode)
}

func enhancedToggleFloatingFullscreen() {
    floatingVideoSession?.toggleFullscreen()
}

func enhancedToggleFloatingPin() {
    floatingVideoSession?.togglePin()
}

func enhancedToggleFloatingExternalControls() {
    floatingVideoSession?.toggleExternalControls()
}

func enhancedFloatingUserInteracted() {
    floatingVideoSession?.forcePaused = false
}

public func exitPictureInPicture() {
    floatingVideoSession?.returnToGallery()
}

public func closePipVideo() {
    floatingVideoSession?.close()
}

public func closePipVideo(accountId: AccountRecordId) {
    if floatingVideoSession?.viewer.accountId == accountId {
        closePipVideo()
    }
}

public func pausepip() {
    if let session = floatingVideoSession, session.control.isPlaying() {
        session.control.pause()
        session.forcePaused = true
    }
}

func shouldResumePip(forcePaused: Bool, isPlaying: Bool) -> Bool {
    return forcePaused && !isPlaying
}

public func playPipIfNeeded() {
    if let session = floatingVideoSession, shouldResumePip(forcePaused: session.forcePaused, isPlaying: session.control.isPlaying()) {
        session.forcePaused = false
        session.control.play()
    }
}
