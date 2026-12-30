import Cocoa
import Foundation
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import Localization
import InputDataUI
import ChatHistoryModel
import LoomCore
import LoomUI
import RezaCore
import RezaSignals

public enum RegramSummaryRangePreset: String, Equatable {
    case hour
    case today
    case day
    case custom

    var titleKey: String {
        switch self {
        case .hour: return "Summary.LastHour"
        case .today: return "Summary.Today"
        case .day: return "Summary.LastDay"
        case .custom: return "Summary.CustomRange"
        }
    }
}

public struct RegramSummaryRangeSnapshot: Equatable {
    public var loading = false
    public var messages: [Message] = []
    public var errorKey: String?
    public var loadedCount = 0
    public var loadedPages = 0
    public var loadedBytes = 0

    public init() {}
}

public final class RegramSummaryRangeLoader {
    public static let maxBytes = 2_000_000
    public static let maxMessages = 5000
    public static let maxPages = 100

    private let context: any AccountContextProtocol
    private let peerId: PeerId
    private let threadId: Int64?
    private let isPeerCopyProtected: (() -> Signal<Bool, NoError>)?
    private let request = MetaDisposable()
    private var generation = UUID()
    private let stateValue = Atomic(value: RegramSummaryRangeSnapshot())
    private let statePromise = ValuePromise(RegramSummaryRangeSnapshot(), ignoreRepeated: true)

    public var state: Signal<RegramSummaryRangeSnapshot, NoError> {
        statePromise.get()
    }

    public var current: RegramSummaryRangeSnapshot {
        stateValue.with { $0 }
    }

    public init(context: any AccountContextProtocol, peerId: PeerId, threadId: Int64?, isPeerCopyProtected: (() -> Signal<Bool, NoError>)? = nil) {
        self.context = context
        self.peerId = peerId
        self.threadId = threadId
        self.isPeerCopyProtected = isPeerCopyProtected
    }

    deinit {
        request.dispose()
    }

    private func update(_ transform: (inout RegramSummaryRangeSnapshot) -> Void) {
        let next = stateValue.modify { current in
            var copy = current
            transform(&copy)
            return copy
        }
        statePromise.set(next)
    }

    public func cancel() {
        generation = UUID()
        request.set(nil)
        update {
            $0.loading = false
            $0.loadedCount = 0
            $0.loadedPages = 0
            $0.loadedBytes = 0
        }
    }

    public func setErrorKey(_ key: String?) {
        update { $0.errorKey = key }
    }

    public func load(from: Date, to: Date) {
        cancel()
        update {
            $0.messages = []
            $0.errorKey = nil
        }
        let accountId = context.peerId.toInt64()
        guard RegramPreferences.shared.settings(accountId: accountId)["messageSummaryEnabled"].bool,
              from < to,
              to.timeIntervalSince1970 <= Double(Int32.max),
              from.timeIntervalSince1970 > 0 else {
            update { $0.errorKey = "Summary.RangeInvalid" }
            return
        }
        let token = UUID()
        generation = token
        update { $0.loading = true }
        let lower = Int32(from.timeIntervalSince1970)
        let upper = Int32(to.timeIntervalSince1970)
        let location = SearchMessagesLocation.peer(peerId: peerId, fromId: nil, tags: nil, reactions: nil, threadId: threadId, minDate: lower, maxDate: upper)
        var seenAll = Set<MessageId>()
        var accumulated: [Message] = []
        var bytes = 0
        var pages = 0

        func page(_ searchState: SearchMessagesState?) {
            guard self.generation == token else { return }
            self.request.set((self.context.engine.messages.searchMessages(location: location, query: "", state: searchState, limit: 100) |> take(1)
                |> map(Optional.init)
                |> timeout(25, queue: .mainQueue(), alternate: .single(nil))
                |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self, self.generation == token else { return }
                guard let (result, next) = result, !result.rgRequestFailed else {
                    self.update {
                        $0.loading = false
                        $0.errorKey = "Summary.RangeFailed"
                    }
                    return
                }
                pages += 1
                var pageNewCount = 0
                var pageAllOlderThanLower = true
                for message in result.messages where seenAll.insert(message.id).inserted {
                    pageNewCount += 1
                    if message.timestamp >= lower {
                        pageAllOlderThanLower = false
                    }
                    guard message.timestamp >= lower && message.timestamp <= upper else { continue }
                    let messageText = regramMessageText(message)
                    guard !messageText.isEmpty, !regramMessageExcludedFromSummary(message) else { continue }
                    bytes += messageText.utf8.count + 10
                    accumulated.append(message)
                }
                self.update {
                    $0.loadedPages = pages
                    $0.loadedCount = accumulated.count
                    $0.loadedBytes = bytes
                }
                guard bytes <= Self.maxBytes, accumulated.count <= Self.maxMessages, pages <= Self.maxPages else {
                    self.update {
                        $0.loading = false
                        $0.errorKey = "Summary.RangeTooLarge"
                    }
                    return
                }
                let reachedLowerBound = pageNewCount > 0 && pageAllOlderThanLower
                if result.completed || reachedLowerBound {
                    let sorted = accumulated.sorted { $0.index < $1.index }
                    self.update {
                        $0.messages = sorted
                        $0.loading = false
                        $0.errorKey = sorted.isEmpty ? "Summary.RangeEmpty" : nil
                    }
                } else if searchState == next {
                    self.update {
                        $0.loading = false
                        $0.errorKey = "Summary.RangeFailed"
                    }
                } else {
                    DispatchQueue.main.async { page(next) }
                }
            }))
        }

        if let isPeerCopyProtected = self.isPeerCopyProtected {
            self.request.set((isPeerCopyProtected() |> take(1) |> deliverOnMainQueue).start(next: { [weak self] isProtected in
                guard let self, self.generation == token else { return }
                if isProtected {
                    self.update {
                        $0.loading = false
                        $0.errorKey = "Summary.RangeEmpty"
                    }
                } else {
                    page(nil)
                }
            }))
        } else {
            page(nil)
        }
    }
}

private struct RangeFormState: Equatable {
    var preset: RegramSummaryRangePreset = .hour
    var start: Date
    var end: Date
    var upperBound: Date
    var enabled: Bool = true
}

private final class RegramSummaryDatePickerControl: NSObject, LoomNativeControl {
    private let container = NSView(frame: .zero)
    private let titleLabel = NSTextField(labelWithString: "")
    private let picker = NSDatePicker()
    private let onChange: (Date) -> Void

    var view: NSView { container }

    init(title: String, date: Date, maxDate: Date, enabled: Bool, onChange: @escaping (Date) -> Void) {
        self.onChange = onChange
        super.init()
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.stringValue = title
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinute]
        picker.target = self
        picker.action = #selector(dateChanged)
        container.addSubview(titleLabel)
        container.addSubview(picker)
        apply(date: date, maxDate: maxDate, enabled: enabled)
    }

    @objc private func dateChanged() {
        onChange(picker.dateValue)
    }

    func apply(date: Date, maxDate: Date, enabled: Bool) {
        titleLabel.textColor = theme.colors.text
        picker.maxDate = maxDate
        if abs(picker.dateValue.timeIntervalSince(date)) > 0.5 {
            picker.dateValue = date
        }
        picker.isEnabled = enabled
        layoutViews()
    }

    private func layoutViews() {
        let width = max(1, container.bounds.width)
        let height = max(44, container.bounds.height)
        let contentWidth = max(1, width - 32)
        let pickerWidth: CGFloat = min(210, max(150, contentWidth * 0.55))
        let titleWidth = max(1, contentWidth - pickerWidth - 12)
        titleLabel.frame = NSRect(x: 16, y: floor((height - 19) / 2), width: titleWidth, height: 19)
        picker.frame = NSRect(x: width - 16 - pickerWidth, y: floor((height - 24) / 2), width: pickerWidth, height: 24)
    }

    func update(_ element: Element, theme _: LoomTheme, animated _: Bool) {
        layoutViews()
    }
}

public func RegramMessageSummaryRangeController(context: any AccountContextProtocol, peerId: PeerId, threadId: Int64?, selectedMessages: [Message] = []) -> ViewController? {
    let accountId = context.peerId.toInt64()
    guard RegramPreferences.shared.settings(accountId: accountId)["messageSummaryEnabled"].bool,
          peerId.namespace != Namespaces.Peer.SecretChat else {
        return nil
    }

    let isPeerCopyProtected: () -> Signal<Bool, NoError> = {
        context.account.postbox.transaction { transaction -> Bool in
            if let peer = transaction.getPeer(peerId) {
                if let channel = peer as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {
                    return true
                }
                if let group = peer as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {
                    return true
                }
            }
            if let cachedUserData = transaction.getPeerCachedData(peerId: peerId) as? CachedUserData,
               cachedUserData.flags.contains(.copyProtectionEnabled) || cachedUserData.flags.contains(.myCopyProtectionEnabled) {
                return true
            }
            return false
        }
    }

    let loader = RegramSummaryRangeLoader(context: context, peerId: peerId, threadId: threadId, isPeerCopyProtected: isPeerCopyProtected)
    let now = Date()
    let formState = Atomic(value: RangeFormState(preset: .hour, start: now.addingTimeInterval(-3600), end: now, upperBound: now))
    let formPromise = ValuePromise(formState.with { $0 }, ignoreRepeated: true)
    let fromPickerBox = Atomic<RegramSummaryDatePickerControl?>(value: nil)
    let toPickerBox = Atomic<RegramSummaryDatePickerControl?>(value: nil)

    func updateForm(_ transform: (inout RangeFormState) -> Void) {
        let next = formState.modify { current in
            var copy = current
            transform(&copy)
            return copy
        }
        DispatchQueue.main.async {
            let enabled = !loader.current.loading
            fromPickerBox.with { $0 }?.apply(date: next.start, maxDate: next.upperBound, enabled: enabled)
            toPickerBox.with { $0 }?.apply(date: next.end, maxDate: next.upperBound, enabled: enabled)
        }
        formPromise.set(next)
    }

    func openSummary(_ messages: [Message], permitsTimeRange: Bool) {
        _ = (isPeerCopyProtected() |> deliverOnMainQueue).startStandalone(next: { isProtected in
            guard !isProtected else {
                loader.setErrorKey("Summary.ProtectedChat")
                return
            }
            guard let controller = RegramMessageSummaryController(context: context, messages: messages, permitsTimeRange: permitsTimeRange) else { return }
            context.bindings.rootNavigation().push(controller)
        })
    }

    func exportMessages(_ messages: [Message]) {
        _ = (isPeerCopyProtected() |> deliverOnMainQueue).startStandalone(next: { isProtected in
            guard !isProtected else {
                loader.setErrorKey("Summary.ProtectedChat")
                return
            }
            regramPresentSummaryMessagesExport(context: context, messages: messages)
        })
    }

    let media: LoomNativeControlFactory = { element, _ in
        let current = formState.with { $0 }
        let enabled = !loader.current.loading
        switch element.style.image {
        case "regram:summaryDateFrom":
            let control = RegramSummaryDatePickerControl(title: regramString("Summary.From"), date: current.start, maxDate: current.upperBound, enabled: enabled, onChange: { value in
                updateForm { $0.start = value }
            })
            _ = fromPickerBox.swap(control)
            return control
        case "regram:summaryDateTo":
            let control = RegramSummaryDatePickerControl(title: regramString("Summary.To"), date: current.end, maxDate: current.upperBound, enabled: enabled, onChange: { value in
                updateForm { $0.end = value }
            })
            _ = toPickerBox.swap(control)
            return control
        default:
            return nil
        }
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(formPromise.get(), loader.state, appearanceSignal) |> map { form, snapshot, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let presets: [(value: RegramSummaryRangePreset, title: String)] = [RegramSummaryRangePreset.hour, .today, .day, .custom].map { ($0, regramString($0.titleKey)) }

        var footerParts: [String] = []
        if snapshot.loading {
            if snapshot.loadedPages > 0 {
                let kb = max(1, (snapshot.loadedBytes + 999) / 1000)
                footerParts.append(String(format: regramString("Summary.LoadingRangeProgress"), snapshot.loadedPages, snapshot.loadedCount, kb))
            } else {
                footerParts.append(regramString("Summary.LoadingRange"))
            }
        }
        if let errorKey = snapshot.errorKey {
            footerParts.append(regramString(errorKey))
        }
        footerParts.append(regramString("Summary.RangeNotice"))

        page.section(id: "summary_range", footer: footerParts.joined(separator: "\n"), footerRed: snapshot.errorKey != nil) { rows in
            rows.append(page.selectorRow(
                id: "summary.rangePreset",
                title: regramString("Summary.Range"),
                current: form.preset,
                options: presets,
                enabled: !snapshot.loading,
                onSelect: { preset in
                    updateForm { current in
                        current.preset = preset
                        if preset == .custom {
                            let currentNow = Date()
                            current.upperBound = currentNow
                            if current.end > currentNow { current.end = currentNow }
                            if current.start > current.end { current.start = current.end }
                        }
                    }
                }
            ))
            if form.preset == .custom {
                rows.append(.native(id: "summary.rangeFrom", mediaName: "regram:summaryDateFrom", height: 44))
                rows.append(.native(id: "summary.rangeTo", mediaName: "regram:summaryDateTo", height: 44))
            }
            rows.append(page.actionRow(
                id: "summary.loadRange",
                title: regramString(snapshot.loading ? "Common.Cancel" : "Summary.LoadRange"),
                color: snapshot.loading ? "red" : "accent",
                loading: snapshot.loading,
                action: {
                    if loader.current.loading {
                        loader.cancel()
                        return
                    }
                    let currentForm = formState.with { $0 }
                    let now = Date()
                    let from: Date
                    switch currentForm.preset {
                    case .hour: from = now.addingTimeInterval(-3600)
                    case .today: from = Calendar.current.startOfDay(for: now)
                    case .day: from = now.addingTimeInterval(-86400)
                    case .custom: from = currentForm.start
                    }
                    loader.load(from: from, to: currentForm.preset == .custom ? currentForm.end : now)
                }
            ))
        }

        if !snapshot.messages.isEmpty {
            let selectedSummary = snapshot.loadedBytes > 0
                ? "\(snapshot.messages.count) (\(max(1, (snapshot.loadedBytes + 999) / 1000)) KB)"
                : "\(snapshot.messages.count)"
            page.section(id: "summary_loaded") { rows in
                rows.append(page.valueRow(id: "summary.rangeCount", title: regramString("Summary.Selected"), value: selectedSummary))
                rows.append(page.linkRow(id: "summary.reviewRange", title: regramString("Summary.ReviewRange"), color: "accent", action: {
                    openSummary(loader.current.messages, permitsTimeRange: true)
                }))
                rows.append(page.actionRow(id: "summary.exportRange", title: regramString("Summary.ExportMessages"), action: {
                    exportMessages(loader.current.messages)
                }))
            }
        }

        let exportableSelected = regramSummaryExportableMessages(selectedMessages)
        if !exportableSelected.isEmpty {
            page.section(id: "summary_selected") { rows in
                rows.append(page.linkRow(id: "summary.onlySelected", title: regramString("Summary.OnlySelected"), color: "accent", action: {
                    openSummary(exportableSelected, permitsTimeRange: false)
                }))
                rows.append(page.actionRow(id: "summary.exportSelected", title: regramString("Summary.ExportMessages"), action: {
                    exportMessages(exportableSelected)
                }))
            }
        }

        return (page, page.buildState())
    }

    return host.makeController(
        context: context,
        title: regramString("Summary.RangeAction"),
        identifier: "regram.summaryRange",
        state: signal,
        media: media,
        onDisappear: { loader.cancel() },
        onDeinit: {
            loader.cancel()
            _ = fromPickerBox.swap(nil)
            _ = toPickerBox.swap(nil)
        }
    )
}
