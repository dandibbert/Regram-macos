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
import RegramCore
import RegramSignals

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

private final class RegramSummaryDatePickerItem: GeneralRowItem {
    let title: String
    let date: Date
    let maxDate: Date
    let isDisabled: Bool
    let onChange: (Date) -> Void
    var titleFrame = NSRect.zero
    var pickerFrame = NSRect.zero
    let titleText: NSAttributedString

    init(_ size: NSSize, stableId: AnyHashable, title: String, date: Date, maxDate: Date, enabled: Bool, viewType: GeneralViewType, onChange: @escaping (Date) -> Void) {
        self.title = title
        self.date = date
        self.maxDate = maxDate
        self.isDisabled = !enabled
        self.onChange = onChange
        self.titleText = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: theme.colors.text])
        super.init(size, stableId: stableId, viewType: viewType, enabled: enabled)
    }

    override func viewClass() -> AnyClass { RegramSummaryDatePickerView.self }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let ok = super.makeSize(width, oldWidth: oldWidth)
        let contentWidth = max(1, blockWidth - 32)
        let pickerWidth: CGFloat = min(210, max(150, contentWidth * 0.55))
        let titleWidth = max(1, contentWidth - pickerWidth - 12)
        let titleHeight = max(19, regramNativeTextHeight(titleText, width: titleWidth))
        let height = max(44, titleHeight + 16)
        _height = height
        titleFrame = NSRect(x: 16, y: floor((height - titleHeight) / 2), width: titleWidth, height: titleHeight)
        pickerFrame = NSRect(x: blockWidth - 16 - pickerWidth, y: floor((height - 24) / 2), width: pickerWidth, height: 24)
        return ok
    }
}

private final class RegramSummaryDatePickerView: RegramNativeRowView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let picker = NSDatePicker()
    private var onChange: ((Date) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinute]
        picker.target = self
        picker.action = #selector(dateChanged)
        addSubview(titleLabel)
        addSubview(picker)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func dateChanged() {
        onChange?(picker.dateValue)
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? RegramSummaryDatePickerItem else { return }
        titleLabel.attributedStringValue = item.titleText
        onChange = item.onChange
        picker.maxDate = item.maxDate
        picker.dateValue = item.date
        picker.isEnabled = !item.isDisabled
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? RegramSummaryDatePickerItem else { return }
        titleLabel.frame = item.titleFrame
        picker.frame = item.pickerFrame
    }
}

public func RegramMessageSummaryRangeController(context: any AccountContextProtocol, peerId: PeerId, threadId: Int64?, selectedMessages: [Message] = []) -> InputDataController? {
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

    func updateForm(_ transform: (inout RangeFormState) -> Void) {
        let next = formState.modify { current in
            var copy = current
            transform(&copy)
            return copy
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

    let signal = combineLatest(formPromise.get(), loader.state, appearanceSignal) |> map { form, snapshot, _ -> InputDataSignalValue in
        var rows: [InputDataEntry] = [.sectionId(0, type: .normal)]
        var section: Int32 = 1
        var index: Int32 = 0
        func nextSection() {
            rows.append(.sectionId(section, type: .normal))
            section += 1
        }

        let presets: [RegramSummaryRangePreset] = [.hour, .today, .day, .custom]
        let presetMenu = presets.map { preset in
            ContextMenuItem(regramString(preset.titleKey), handler: {
                updateForm { current in
                    current.preset = preset
                    if preset == .custom {
                        let currentNow = Date()
                        current.upperBound = currentNow
                        if current.end > currentNow { current.end = currentNow }
                        if current.start > current.end { current.start = current.end }
                    }
                }
            }, state: form.preset == preset ? .on : .off)
        }
        rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.rangePreset"), data: .init(name: regramString("Summary.Range"), color: theme.colors.text, type: .contextSelector(regramString(form.preset.titleKey), presetMenu), viewType: .firstItem, enabled: !snapshot.loading)))
        index += 1

        if form.preset == .custom {
            let startDate = form.start
            let endDate = form.end
            let upperBound = form.upperBound
            rows.append(.custom(sectionId: section, index: index, value: .none, identifier: InputDataIdentifier("summary.rangeFrom"), equatable: InputDataEquatable("\(startDate.timeIntervalSince1970)-\(upperBound.timeIntervalSince1970)-\(snapshot.loading)"), comparable: nil, item: { size, stableId in
                RegramSummaryDatePickerItem(size, stableId: stableId, title: regramString("Summary.From"), date: startDate, maxDate: upperBound, enabled: !snapshot.loading, viewType: .innerItem, onChange: { value in
                    updateForm { $0.start = value }
                })
            }))
            index += 1
            rows.append(.custom(sectionId: section, index: index, value: .none, identifier: InputDataIdentifier("summary.rangeTo"), equatable: InputDataEquatable("\(endDate.timeIntervalSince1970)-\(upperBound.timeIntervalSince1970)-\(snapshot.loading)"), comparable: nil, item: { size, stableId in
                RegramSummaryDatePickerItem(size, stableId: stableId, title: regramString("Summary.To"), date: endDate, maxDate: upperBound, enabled: !snapshot.loading, viewType: .innerItem, onChange: { value in
                    updateForm { $0.end = value }
                })
            }))
            index += 1
        }

        let loadTitle = regramString(snapshot.loading ? "Common.Cancel" : "Summary.LoadRange")
        let loadColor = snapshot.loading ? theme.colors.redUI : theme.colors.accent
        rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.loadRange"), data: .init(name: loadTitle, color: loadColor, type: snapshot.loading ? .loading : .none, viewType: .lastItem, action: {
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
        })))
        index += 1

        if snapshot.loading {
            let statusText: String
            if snapshot.loadedPages > 0 {
                let kb = max(1, (snapshot.loadedBytes + 999) / 1000)
                statusText = String(format: regramString("Summary.LoadingRangeProgress"), snapshot.loadedPages, snapshot.loadedCount, kb)
            } else {
                statusText = regramString("Summary.LoadingRange")
            }
            rows.append(.desc(sectionId: section, index: index, text: .plain(statusText), data: .init(color: theme.colors.grayText, viewType: .textBottomItem)))
            index += 1
        }

        if let errorKey = snapshot.errorKey {
            rows.append(.desc(sectionId: section, index: index, text: .plain(regramString(errorKey)), data: .init(color: theme.colors.redUI, viewType: .textBottomItem)))
            index += 1
        }

        rows.append(.desc(sectionId: section, index: index, text: .plain(regramString("Summary.RangeNotice")), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        if !snapshot.messages.isEmpty {
            nextSection()
            let selectedSummary = snapshot.loadedBytes > 0
                ? "\(snapshot.messages.count) (\(max(1, (snapshot.loadedBytes + 999) / 1000)) KB)"
                : "\(snapshot.messages.count)"
            rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.rangeCount"), data: .init(name: regramString("Summary.Selected"), color: theme.colors.text, type: .context(selectedSummary), viewType: .firstItem)))
            index += 1
            rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.reviewRange"), data: .init(name: regramString("Summary.ReviewRange"), color: theme.colors.accent, type: .next, viewType: .innerItem, action: {
                openSummary(loader.current.messages, permitsTimeRange: true)
            })))
            index += 1
            rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.exportRange"), data: .init(name: regramString("Summary.ExportMessages"), color: theme.colors.accent, type: .none, viewType: .lastItem, action: {
                exportMessages(loader.current.messages)
            })))
            index += 1
        }

        let exportableSelected = regramSummaryExportableMessages(selectedMessages)
        if !exportableSelected.isEmpty {
            nextSection()
            rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.onlySelected"), data: .init(name: regramString("Summary.OnlySelected"), color: theme.colors.accent, type: .next, viewType: .firstItem, action: {
                openSummary(exportableSelected, permitsTimeRange: false)
            })))
            index += 1
            rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.exportSelected"), data: .init(name: regramString("Summary.ExportMessages"), color: theme.colors.accent, type: .none, viewType: .lastItem, action: {
                exportMessages(exportableSelected)
            })))
            index += 1
        }

        return InputDataSignalValue(entries: rows)
    }

    let controller = RegramFormController(
        dataSignal: signal,
        title: regramString("Summary.RangeAction"),
        afterDisappear: { loader.cancel() },
        removeAfterDisappear: false,
        hasDone: false,
        identifier: "regram.summaryRange"
    )
    return controller
}
