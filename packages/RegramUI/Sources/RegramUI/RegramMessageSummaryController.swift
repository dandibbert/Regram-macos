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
import AlertsUI
import ChatHistoryModel
import RegramCore
import RegramSignals
import RegramServices

public func regramMessageExcludedFromSummary(_ message: Message) -> Bool {
    if message.id.peerId.namespace == Namespaces.Peer.SecretChat || message.containsSecretMedia || message.isCopyProtected() || message.flags.contains(.CopyProtected) {
        return true
    }
    if let peer = message.peers[message.id.peerId] {
        if let channel = peer as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {
            return true
        }
        if let group = peer as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {
            return true
        }
    }
    if message.attributes.contains(where: { $0 is RGRevokedMessageAttribute || $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }) {
        return true
    }
    return false
}

public func regramSummaryExportableMessages(_ messages: [Message]) -> [Message] {
    return messages.sorted { $0.index < $1.index }.filter { !regramMessageExcludedFromSummary($0) && !regramMessageText($0).isEmpty }
}

public func regramPresentSummaryMessagesExport(context: any AccountContextProtocol, messages: [Message]) {
    let exportable = regramSummaryExportableMessages(messages)
    guard !exportable.isEmpty else { return }
    let entries = exportable.map { message -> RGSummaryExportEntry in
        let peer = message.author ?? message.peers[message.id.peerId]
        return RGSummaryExportEntry(timestamp: message.timestamp, sender: peer?.displayTitle, text: regramMessageText(message))
    }
    let content = rgFormatSummaryExportText(entries)
    let panel = NSSavePanel()
    panel.nameFieldStringValue = rgSummaryExportFilename()
    panel.allowedFileTypes = ["txt"]
    panel.canCreateDirectories = true
    panel.beginSheetModal(for: context.window) { response in
        guard response == .OK, let url = panel.url else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try Data(content.utf8).write(to: url, options: .atomic)
            } catch {
                DispatchQueue.main.async {
                    alert(for: context.window, info: regramString("Summary.ExportFailed"))
                }
            }
        }
    }
}

private struct SummaryState: Equatable {
    var question: String = ""
    var busy: Bool = false
    var stage: RGSummaryStage?
    var result: String = ""
    var errorText: String = ""
}

private final class RegramSummaryTextBlockItem: GeneralRowItem {
    let text: String
    let selectable: Bool
    let maxHeight: CGFloat
    let font: NSFont
    let textColor: NSColor
    var boxFrame = NSRect.zero

    init(_ size: NSSize, stableId: AnyHashable, text: String, selectable: Bool, maxHeight: CGFloat, font: NSFont, textColor: NSColor, viewType: GeneralViewType) {
        self.text = text
        self.selectable = selectable
        self.maxHeight = maxHeight
        self.font = font
        self.textColor = textColor
        super.init(size, stableId: stableId, viewType: viewType)
    }

    override func viewClass() -> AnyClass { RegramSummaryTextBlockView.self }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let ok = super.makeSize(width, oldWidth: oldWidth)
        let contentWidth = max(1, blockWidth - 32)
        let measured = ceil(NSAttributedString(string: text, attributes: [.font: font]).boundingRect(with: NSSize(width: max(1, contentWidth - 12), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 14
        let height = max(36, min(maxHeight, measured))
        _height = height + 16
        boxFrame = NSRect(x: 16, y: 8, width: contentWidth, height: height)
        return ok
    }
}

private final class RegramSummaryTextBlockView: RegramNativeRowView {
    private let scroll = NSScrollView()
    private let textView = NSTextView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = textView
        textView.isEditable = false
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainerInset = NSSize(width: 2, height: 4)
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? RegramSummaryTextBlockItem else { return }
        textView.isSelectable = item.selectable
        textView.font = item.font
        textView.textColor = item.textColor
        if textView.string != item.text {
            textView.string = item.text
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? RegramSummaryTextBlockItem else { return }
        scroll.frame = item.boxFrame
        textView.frame = NSRect(origin: .zero, size: NSSize(width: max(1, item.boxFrame.width - 12), height: textView.frame.height))
        textView.textContainer?.containerSize = NSSize(width: max(1, item.boxFrame.width - 12), height: .greatestFiniteMagnitude)
        textView.sizeToFit()
    }
}

private final class RegramSummaryProgressItem: GeneralRowItem {
    let text: String
    let fraction: Double?
    var labelFrame = NSRect.zero
    var barFrame = NSRect.zero
    let labelText: NSAttributedString

    init(_ size: NSSize, stableId: AnyHashable, text: String, fraction: Double?, viewType: GeneralViewType) {
        self.text = text
        self.fraction = fraction
        self.labelText = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: theme.colors.grayText])
        super.init(size, stableId: stableId, viewType: viewType)
    }

    override func viewClass() -> AnyClass { RegramSummaryProgressView.self }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let ok = super.makeSize(width, oldWidth: oldWidth)
        let contentWidth = max(1, blockWidth - 32)
        let labelHeight = regramNativeTextHeight(labelText, width: contentWidth)
        labelFrame = NSRect(x: 16, y: 10, width: contentWidth, height: labelHeight)
        barFrame = NSRect(x: 16, y: labelFrame.maxY + 8, width: contentWidth, height: 14)
        _height = barFrame.maxY + 10
        return ok
    }
}

private final class RegramSummaryProgressView: RegramNativeRowView {
    private let label = NSTextField(wrappingLabelWithString: "")
    private let indicator = NSProgressIndicator()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.isEditable = false
        label.isSelectable = false
        indicator.controlSize = .small
        indicator.style = .bar
        addSubview(label)
        addSubview(indicator)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? RegramSummaryProgressItem else { return }
        label.attributedStringValue = item.labelText
        if let fraction = item.fraction {
            indicator.isIndeterminate = false
            indicator.minValue = 0
            indicator.maxValue = 1
            indicator.doubleValue = fraction
            indicator.stopAnimation(nil)
        } else {
            indicator.isIndeterminate = true
            indicator.startAnimation(nil)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? RegramSummaryProgressItem else { return }
        label.frame = item.labelFrame
        indicator.frame = item.barFrame
    }
}

private func summaryStageText(_ stage: RGSummaryStage?) -> String {
    switch stage {
    case .none, .some(.single):
        return regramString("Summary.ProgressSingle")
    case let .some(.chunk(index, total)):
        return String(format: regramString("Summary.ProgressChunk"), index, total)
    case let .some(.merge(_, batchIndex, batchTotal)):
        if batchTotal <= 1 {
            return regramString("Summary.ProgressMerge")
        }
        return String(format: regramString("Summary.ProgressMergeBatch"), batchIndex, batchTotal)
    }
}

private func summaryStageFraction(_ stage: RGSummaryStage?) -> Double? {
    switch stage {
    case .none, .some(.single):
        return nil
    case let .some(.chunk(index, total)):
        guard total > 1 else { return nil }
        let raw = Double(max(0, index - 1)) / Double(total + 1)
        return min(0.95, max(0.05, raw))
    case let .some(.merge(_, batchIndex, batchTotal)):
        if batchTotal <= 1 {
            return 0.92
        }
        let raw = 0.75 + 0.2 * Double(max(0, batchIndex - 1)) / Double(max(1, batchTotal))
        return min(0.95, max(0.75, raw))
    }
}

public func RegramMessageSummaryController(context: any AccountContextProtocol, messages: [Message], permitsTimeRange: Bool = false) -> InputDataController? {
    let accountId = context.peerId.toInt64()
    let initialSettings = RegramPreferences.shared.settings(accountId: accountId)
    guard initialSettings["messageSummaryEnabled"].bool,
          !messages.isEmpty,
          messages.count <= (permitsTimeRange ? 5000 : 100),
          messages.allSatisfy({ !regramMessageExcludedFromSummary($0) }) else {
        return nil
    }
    let filteredMessages = regramSummaryExportableMessages(messages)
    guard !filteredMessages.isEmpty else { return nil }
    let text = filteredMessages.map { regramMessageText($0) }.joined(separator: "\n\n---\n\n")
    let totalBytes = text.utf8.count
    let totalKB = max(1, (totalBytes + 999) / 1000)

    let state = Atomic(value: SummaryState())
    let promise = ValuePromise(state.with { $0 }, ignoreRepeated: true)
    let request = MetaDisposable()

    func update(_ transform: (inout SummaryState) -> Void) {
        let next = state.modify { current in
            var copy = current
            transform(&copy)
            return copy
        }
        promise.set(next)
    }

    func openConfigure() {
        context.bindings.rootNavigation().push(RegramServiceController(context: context, purpose: .summary))
    }

    func startSummary() {
        let settings = RegramPreferences.shared.settings(accountId: accountId)
        guard settings["messageSummaryEnabled"].bool else { return }
        let chunkLimit = Int(settings["summaryChunkMaxBytes"].integer)
        let effectiveChunkLimit = rgSummarySupportedChunkByteLimits.contains(chunkLimit) ? chunkLimit : rgSummaryDefaultChunkMaxBytes
        let apiKey = (try? RegramCredentials.shared.read(purpose: .summary)) ?? ""
        let rawPrompt = settings["summaryLLMPrompt"].string
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? rgLLMSummaryDefaultPrompt : rawPrompt
        let configuration = RGLLMTranslationConfiguration(
            format: RGLLMAPIFormat(rawValue: settings["summaryLLMAPIFormat"].string) ?? .openai,
            baseURL: settings["summaryLLMBaseURL"].string,
            endpoint: settings["summaryLLMEndpoint"].string,
            apiKey: apiKey,
            model: settings["summaryLLMModel"].string,
            prompt: prompt,
            temperature: Double(settings["summaryLLMTemperatureTenths"].integer) / 10.0
        )
        guard !configuration.model.isEmpty else {
            openConfigure()
            return
        }
        let currentQuestion = state.with { $0.question }
        let plannedCount = totalBytes <= rgSummaryMaxTotalBytes ? rgSummarySplitChunks(text, maxChunkBytes: effectiveChunkLimit).count : 0
        update {
            $0.errorText = ""
            $0.busy = true
            $0.stage = plannedCount > 1 ? .chunk(index: 1, total: plannedCount) : .single
        }
        let summaryLanguage = appCurrentLanguage.primaryLanguage.languageCode
        request.set((llmSummarizeWithProgress(text, language: summaryLanguage, configuration: configuration, maxChunkBytes: effectiveChunkLimit, maxTotalBytes: rgSummaryMaxTotalBytes, focusQuestion: currentQuestion) |> deliverOnMainQueue).start(next: { event in
            switch event {
            case let .progress(nextStage):
                update { $0.stage = nextStage }
            case let .completed(value):
                update {
                    $0.result = value
                    $0.busy = false
                    $0.stage = nil
                }
            }
        }, error: { error in
            update {
                $0.errorText = error.message
                $0.busy = false
                $0.stage = nil
            }
        }))
    }

    let questionIdentifier = InputDataIdentifier("summary.question")
    let signal = combineLatest(promise.get(), regramPreferenceChanges(accountId: accountId, keys: ["summaryChunkMaxBytes"]), appearanceSignal) |> map { current, settings, _ -> InputDataSignalValue in
        var rows: [InputDataEntry] = [.sectionId(0, type: .normal)]
        var section: Int32 = 1
        var index: Int32 = 0
        func nextSection() {
            rows.append(.sectionId(section, type: .normal))
            section += 1
        }

        let configuredChunk = Int(settings["summaryChunkMaxBytes"].integer)
        let chunkMaxBytes = rgSummarySupportedChunkByteLimits.contains(configuredChunk) ? configuredChunk : rgSummaryDefaultChunkMaxBytes
        let plannedChunks = (totalBytes > 0 && totalBytes <= rgSummaryMaxTotalBytes)
            ? rgSummarySplitChunks(text, maxChunkBytes: chunkMaxBytes).count
            : 0
        rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.selectedCount"), data: .init(name: regramString("Summary.Selected"), color: theme.colors.text, type: .context("\(filteredMessages.count)"), viewType: .firstItem)))
        index += 1

        if plannedChunks > 0 {
            let planText = plannedChunks > 1
                ? String(format: regramString("Summary.BatchPlanChunked"), totalKB, plannedChunks)
                : String(format: regramString("Summary.BatchPlanSingle"), totalKB)
            rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.batchPlan"), data: .init(name: planText, color: theme.colors.grayText, type: .none, viewType: .innerItem)))
            index += 1
        }

        rows.append(.custom(sectionId: section, index: index, value: .none, identifier: InputDataIdentifier("summary.preview"), equatable: InputDataEquatable(text), comparable: nil, item: { size, stableId in
            RegramSummaryTextBlockItem(size, stableId: stableId, text: text, selectable: true, maxHeight: 200, font: .systemFont(ofSize: 12.5), textColor: theme.colors.grayText, viewType: .innerItem)
        }))
        index += 1

        rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.export"), data: .init(name: regramString("Summary.ExportMessages"), color: theme.colors.accent, type: .none, viewType: .lastItem, enabled: !text.isEmpty, action: {
            regramPresentSummaryMessagesExport(context: context, messages: filteredMessages)
        })))
        index += 1

        nextSection()
        rows.append(.desc(sectionId: section, index: index, text: .plain(regramString("Summary.QuestionHeader")), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        rows.append(.input(sectionId: section, index: index, value: .string(current.question), error: nil, identifier: questionIdentifier, mode: .plain, data: .init(viewType: current.question.isEmpty ? .singleItem : .firstItem), placeholder: nil, inputPlaceholder: regramString("Summary.QuestionPlaceholder"), filter: { $0 }, limit: 16000))
        index += 1
        if !current.question.isEmpty {
            rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.questionClear"), data: .init(name: regramString("Summary.QuestionClear"), color: theme.colors.accent, type: .none, viewType: .lastItem, enabled: !current.busy, action: {
                update { $0.question = "" }
            })))
            index += 1
        }
        rows.append(.desc(sectionId: section, index: index, text: .plain(regramString("Summary.QuestionNotice")), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        nextSection()
        let canStart = !current.busy && !text.isEmpty && totalBytes <= rgSummaryMaxTotalBytes
        rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.start"), data: .init(name: regramString("Summary.Start"), color: theme.colors.accent, type: .none, viewType: .firstItem, enabled: canStart, action: startSummary)))
        index += 1
        rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.configure"), data: .init(name: regramString("Summary.Configure"), color: theme.colors.text, type: .next, viewType: .lastItem, action: openConfigure)))
        index += 1
        if totalBytes > rgSummaryMaxTotalBytes {
            rows.append(.desc(sectionId: section, index: index, text: .plain(regramString("Summary.TooLarge")), data: .init(color: theme.colors.redUI, viewType: .textBottomItem)))
            index += 1
        }
        rows.append(.desc(sectionId: section, index: index, text: .plain(regramString("Summary.UploadNotice")), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        if current.busy {
            nextSection()
            rows.append(.custom(sectionId: section, index: index, value: .none, identifier: InputDataIdentifier("summary.progress"), equatable: InputDataEquatable(current.stage), comparable: nil, item: { size, stableId in
                RegramSummaryProgressItem(size, stableId: stableId, text: summaryStageText(current.stage), fraction: summaryStageFraction(current.stage), viewType: .firstItem)
            }))
            index += 1
            rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.cancel"), data: .init(name: regramString("Common.Cancel"), color: theme.colors.redUI, type: .none, viewType: .lastItem, action: {
                request.set(nil)
                update {
                    $0.busy = false
                    $0.stage = nil
                }
            })))
            index += 1
        }

        if !current.errorText.isEmpty {
            nextSection()
            rows.append(.desc(sectionId: section, index: index, text: .plain(current.errorText), data: .init(color: theme.colors.redUI, viewType: .textBottomItem)))
            index += 1
        }

        if !current.result.isEmpty {
            nextSection()
            rows.append(.desc(sectionId: section, index: index, text: .plain(regramString("Summary.Result")), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
            index += 1
            rows.append(.custom(sectionId: section, index: index, value: .none, identifier: InputDataIdentifier("summary.resultText"), equatable: InputDataEquatable(current.result), comparable: nil, item: { size, stableId in
                RegramSummaryTextBlockItem(size, stableId: stableId, text: current.result, selectable: true, maxHeight: 360, font: .systemFont(ofSize: 13), textColor: theme.colors.text, viewType: .firstItem)
            }))
            index += 1
            rows.append(.general(sectionId: section, index: index, value: .none, error: nil, identifier: InputDataIdentifier("summary.copy"), data: .init(name: regramString("Summary.Copy"), color: theme.colors.accent, type: .none, viewType: .lastItem, action: {
                let text = state.with { $0.result }
                guard !text.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                showModalText(for: context.window, text: regramString("Common.Copied"))
            })))
            index += 1
        }

        return InputDataSignalValue(entries: rows)
    }

    let controller = RegramFormController(
        dataSignal: signal,
        title: regramString("Summary.Action"),
        updateDatas: { data in
            if let value = data[questionIdentifier]?.stringValue {
                update { $0.question = value }
            }
            return .fail(.none)
        },
        afterDisappear: {
            request.set(nil)
            update {
                $0.busy = false
                $0.stage = nil
            }
        },
        removeAfterDisappear: false,
        hasDone: false,
        identifier: "regram.summary"
    )
    return controller
}
