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
import LoomCore
import LoomUI
import RezaCore
import RezaSignals
import RezaServices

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
    var inputSync: Int = 0
}

private final class RegramSummaryTextControl: NSObject, LoomNativeControl {
    private let scroll = NSScrollView()
    private let textView = NSTextView()
    private let fontSize: CGFloat
    private let usesSecondaryColor: Bool
    private var currentText: String = ""

    var view: NSView { scroll }

    init(fontSize: CGFloat, usesSecondaryColor: Bool) {
        self.fontSize = fontSize
        self.usesSecondaryColor = usesSecondaryColor
        super.init()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 14, height: 8)
        scroll.documentView = textView
    }

    func apply(text: String) {
        currentText = text
        textView.font = .systemFont(ofSize: fontSize)
        textView.textColor = usesSecondaryColor ? theme.colors.grayText : theme.colors.text
        if textView.string != text {
            textView.string = text
        }
    }

    func update(_ element: Element, theme _: LoomTheme, animated _: Bool) {
        apply(text: currentText)
        textView.minSize = scroll.contentSize
        textView.setFrameSize(NSSize(width: scroll.contentSize.width, height: max(textView.frame.height, scroll.contentSize.height)))
    }
}

private final class RegramSummaryProgressControl: NSObject, LoomNativeControl {
    private let container = NSView(frame: .zero)
    private let label = NSTextField(wrappingLabelWithString: "")
    private let indicator = NSProgressIndicator()

    var view: NSView { container }

    override init() {
        super.init()
        label.isEditable = false
        label.isSelectable = false
        label.font = .systemFont(ofSize: 12.5)
        indicator.controlSize = .small
        indicator.style = .bar
        container.addSubview(label)
        container.addSubview(indicator)
    }

    func apply(text: String, fraction: Double?) {
        label.textColor = theme.colors.grayText
        label.stringValue = text
        if let fraction {
            indicator.isIndeterminate = false
            indicator.minValue = 0
            indicator.maxValue = 1
            indicator.doubleValue = fraction
            indicator.stopAnimation(nil)
        } else {
            indicator.isIndeterminate = true
            indicator.startAnimation(nil)
        }
        layoutViews()
    }

    private func layoutViews() {
        let width = max(1, container.bounds.width - 32)
        label.frame = NSRect(x: 16, y: 28, width: width, height: 18)
        indicator.frame = NSRect(x: 16, y: 8, width: width, height: 14)
    }

    func update(_ element: Element, theme _: LoomTheme, animated _: Bool) {
        layoutViews()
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

public func RegramMessageSummaryController(context: any AccountContextProtocol, messages: [Message], permitsTimeRange: Bool = false) -> ViewController? {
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
    let previewControlBox = Atomic<RegramSummaryTextControl?>(value: nil)
    let resultControlBox = Atomic<RegramSummaryTextControl?>(value: nil)
    let progressControlBox = Atomic<RegramSummaryProgressControl?>(value: nil)

    func update(_ transform: (inout SummaryState) -> Void) {
        let next = state.modify { current in
            var copy = current
            transform(&copy)
            return copy
        }
        DispatchQueue.main.async {
            if let control = resultControlBox.with({ $0 }) {
                control.apply(text: next.result)
            }
            if let control = progressControlBox.with({ $0 }) {
                control.apply(text: summaryStageText(next.stage), fraction: summaryStageFraction(next.stage))
            }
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

    let media: LoomNativeControlFactory = { element, _ in
        switch element.style.image {
        case "regram:summaryPreview":
            let control = RegramSummaryTextControl(fontSize: 12.5, usesSecondaryColor: true)
            control.apply(text: text)
            _ = previewControlBox.swap(control)
            return control
        case "regram:summaryResult":
            let control = RegramSummaryTextControl(fontSize: 13.0, usesSecondaryColor: false)
            control.apply(text: state.with { $0.result })
            _ = resultControlBox.swap(control)
            return control
        case "regram:summaryProgress":
            let control = RegramSummaryProgressControl()
            let current = state.with { $0 }
            control.apply(text: summaryStageText(current.stage), fraction: summaryStageFraction(current.stage))
            _ = progressControlBox.swap(control)
            return control
        default:
            return nil
        }
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), regramPreferenceChanges(accountId: accountId, keys: ["summaryChunkMaxBytes"]), appearanceSignal) |> map { current, settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let configuredChunk = Int(settings["summaryChunkMaxBytes"].integer)
        let chunkMaxBytes = rgSummarySupportedChunkByteLimits.contains(configuredChunk) ? configuredChunk : rgSummaryDefaultChunkMaxBytes
        let plannedChunks = (totalBytes > 0 && totalBytes <= rgSummaryMaxTotalBytes)
            ? rgSummarySplitChunks(text, maxChunkBytes: chunkMaxBytes).count
            : 0

        page.section(id: "summary_source") { rows in
            rows.append(page.valueRow(id: "summary.selectedCount", title: regramString("Summary.Selected"), value: "\(filteredMessages.count)"))
            if plannedChunks > 0 {
                let planText = plannedChunks > 1
                    ? String(format: regramString("Summary.BatchPlanChunked"), totalKB, plannedChunks)
                    : String(format: regramString("Summary.BatchPlanSingle"), totalKB)
                rows.append(page.valueRow(id: "summary.batchPlan", title: planText, color: "secondary"))
            }
            rows.append(.native(id: "summary.preview", mediaName: "regram:summaryPreview", height: 180))
            rows.append(page.actionRow(id: "summary.export", title: regramString("Summary.ExportMessages"), enabled: !text.isEmpty, action: {
                regramPresentSummaryMessagesExport(context: context, messages: filteredMessages)
            }))
        }

        page.section(id: "summary_question", header: regramString("Summary.QuestionHeader"), footer: regramString("Summary.QuestionNotice")) { rows in
            rows.append(page.inputRow(
                id: "summary.question",
                text: current.question,
                placeholder: regramString("Summary.QuestionPlaceholder"),
                limit: 16000,
                onChange: { value in
                    update { $0.question = value }
                }
            ))
            if !current.question.isEmpty {
                rows.append(page.actionRow(id: "summary.questionClear", title: regramString("Summary.QuestionClear"), enabled: !current.busy, action: {
                    update {
                        $0.question = ""
                        $0.inputSync += 1
                    }
                }))
            }
        }

        let canStart = !current.busy && !text.isEmpty && totalBytes <= rgSummaryMaxTotalBytes
        let actionFooter = totalBytes > rgSummaryMaxTotalBytes ? regramString("Summary.TooLarge") : regramString("Summary.UploadNotice")
        page.section(id: "summary_actions", footer: actionFooter, footerRed: totalBytes > rgSummaryMaxTotalBytes) { rows in
            rows.append(page.actionRow(id: "summary.start", title: regramString("Summary.Start"), loading: current.busy, enabled: canStart, action: startSummary))
            rows.append(page.linkRow(id: "summary.configure", title: regramString("Summary.Configure"), action: openConfigure))
        }

        if current.busy {
            page.section(id: "summary_progress") { rows in
                rows.append(.native(id: "summary.progress", mediaName: "regram:summaryProgress", height: 54))
                rows.append(page.actionRow(id: "summary.cancel", title: regramString("Common.Cancel"), color: "red", action: {
                    request.set(nil)
                    update {
                        $0.busy = false
                        $0.stage = nil
                    }
                }))
            }
        }

        if !current.errorText.isEmpty {
            page.section(id: "summary_error", footer: current.errorText, footerRed: true) { _ in }
        }

        if !current.result.isEmpty {
            page.section(id: "summary_result", header: regramString("Summary.Result")) { rows in
                rows.append(.native(id: "summary.resultText", mediaName: "regram:summaryResult", height: 280))
                rows.append(page.actionRow(id: "summary.copy", title: regramString("Summary.Copy"), action: {
                    let resultText = state.with { $0.result }
                    guard !resultText.isEmpty else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(resultText, forType: .string)
                    showModalText(for: context.window, text: regramString("Common.Copied"))
                }))
            }
        }

        return (page, page.buildState(inputSync: current.inputSync))
    }

    return host.makeController(
        context: context,
        title: regramString("Summary.Action"),
        identifier: "regram.summary",
        state: signal,
        media: media,
        onDisappear: {
            request.set(nil)
            update {
                $0.busy = false
                $0.stage = nil
            }
        },
        onDeinit: {
            request.dispose()
            _ = previewControlBox.swap(nil)
            _ = resultControlBox.swap(nil)
            _ = progressControlBox.swap(nil)
        }
    )
}
