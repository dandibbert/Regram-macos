import Cocoa
import SwiftUI
import Combine
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramMedia
import TGUIKit
import CinemaCore

@MainActor
public final class CinemaChannelViewModel: ObservableObject {
    public let context: any AccountContextProtocol
    public let peerId: PeerId
    public let accountId: Int64

    @Published public var channelTitle: String = ""
    @Published public var channelSubtitle: String = ""
    @Published public var isDarkTheme: Bool = theme.colors.isDark
    @Published public var accentColor: Color = Color(theme.colors.accent)

    @Published public var catalog: CinemaCatalog = .empty
    @Published public var searchCatalog: CinemaCatalog = .empty
    @Published public var isLoadingInitial: Bool = true
    @Published public var isLoadingMore: Bool = false
    @Published public var hasMore: Bool = true
    @Published public var totalServerCount: Int = 0

    @Published public var searchText: String = ""
    @Published public var activeSearchQuery: String = ""
    @Published public var isSearchingServer: Bool = false
    @Published public var serverSearchHasMore: Bool = false

    @Published public var filter: CinemaFilterKind = .all
    @Published public var sortOrder: CinemaSortOrder
    @Published public var posterAspect: CinemaPosterAspect
    @Published public var scrapingEnabled: Bool
    @Published public var autoPlayNextEpisode: Bool
    @Published public var tmdbAPIKey: String

    @Published public var selectedSeriesKey: String?
    @Published public var showHistoryView: Bool = false
    @Published public var searchHistory: [String] = []
    @Published public var watchHistory: [CinemaWatchHistoryEntry] = []
    @Published public var metadataMap: [String: CinemaMetadata] = [:]
    @Published public var scrapingKeys: Set<String> = []
    @Published public var remoteImages: [String: NSImage] = [:]
    @Published public var videoThumbnails: [String: NSImage] = [:]

    @Published public var showSettingsPopover: Bool = false
    @Published public var customMatchSeries: CinemaSeries?
    @Published public var customMatchQuery: String = ""

    public var onSwitchToChat: (() -> Void)?
    public var onLocateMessage: ((MessageId) -> Void)?
    public var onDisableCinemaMode: (() -> Void)?

    private var messagesByKey: [String: Message] = [:]
    private var recordsByKey: [String: CinemaVideoRecord] = [:]
    private var searchRecordsByKey: [String: CinemaVideoRecord] = [:]

    private var browseState: SearchMessagesState?
    private var serverSearchState: SearchMessagesState?
    private var activeBrowseTag: MessageTags = .video
    private var triedFileFallback = false

    private let peerDisposable = MetaDisposable()
    private let browseDisposable = MetaDisposable()
    private let searchDisposable = MetaDisposable()
    private let historyLoadDisposable = MetaDisposable()
    private var thumbnailDisposables: [String: Disposable] = [:]
    private var loadingImageURLs: Set<String> = []
    private var scrapeQueueTask: Task<Void, Never>?
    private var searchDebounceTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    private var activePlaybackSeriesKey: String?
    private var activePlaybackEpisodeId: String?

    public init(context: any AccountContextProtocol, peerId: PeerId) {
        self.context = context
        self.peerId = peerId
        self.accountId = context.peerId.toInt64()
        let prefs = CinemaPreferencesStore.shared.preferences
        self.sortOrder = prefs.sortOrder
        self.posterAspect = prefs.posterAspect
        self.scrapingEnabled = prefs.scrapingEnabled
        self.autoPlayNextEpisode = prefs.autoPlayNextEpisode
        self.tmdbAPIKey = prefs.tmdbAPIKey
        self.searchHistory = prefs.searchHistory
        self.watchHistory = CinemaPreferencesStore.shared.watchHistory(accountId: accountId, peerId: peerId.toInt64())

        loadPeerInfo()
        installObservers()
        Task {
            let cached = await CinemaMetadataScraper.shared.cache.allCached()
            self.metadataMap = cached
            self.rebuildCatalogs()
        }
        loadInitialPage()
    }

    deinit {
        peerDisposable.dispose()
        browseDisposable.dispose()
        searchDisposable.dispose()
        historyLoadDisposable.dispose()
        thumbnailDisposables.values.forEach { $0.dispose() }
        scrapeQueueTask?.cancel()
        searchDebounceTask?.cancel()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    public func syncTheme() {
        isDarkTheme = theme.colors.isDark
        accentColor = Color(theme.colors.accent)
    }

    public var isSearching: Bool {
        !activeSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var selectedSeries: CinemaSeries? {
        guard let key = selectedSeriesKey else { return nil }
        let searchPool = isSearching ? searchCatalog.series : []
        if let exact = searchPool.first(where: { $0.seriesKey == key || $0.sourceSeriesKeys.contains(key) }) {
            return exact
        }
        if let hit = catalog.series.first(where: { $0.seriesKey == key || $0.sourceSeriesKeys.contains(key) }) {
            return hit
        }
        return nil
    }

    public func relatedSeasons(for series: CinemaSeries) -> [CinemaSeries] {
        let pool = isSearching ? searchCatalog.series : catalog.series
        let matches = pool.filter { $0.franchiseKey == series.franchiseKey }
        guard matches.count > 1 else { return [] }
        return matches.sorted { lhs, rhs in
            let l = lhs.season ?? 0
            let r = rhs.season ?? 0
            if l != r { return l < r }
            return lhs.latestDate < rhs.latestDate
        }
    }

    public func openSeries(_ series: CinemaSeries) {
        showHistoryView = false
        selectedSeriesKey = series.seriesKey
        ensureScraped(series: series, forceRefresh: false)
    }

    public func closeSeriesDetail() {
        selectedSeriesKey = nil
    }

    public func toggleHistoryView() {
        if showHistoryView {
            showHistoryView = false
        } else {
            selectedSeriesKey = nil
            showHistoryView = true
            reloadHistoryFromStore()
        }
    }

    public func closeHistoryView() {
        showHistoryView = false
    }

    public func applySearchHistory(_ query: String) {
        showHistoryView = false
        selectedSeriesKey = nil
        searchText = query
        activeSearchQuery = query
        CinemaPreferencesStore.shared.addSearchHistory(query)
        reloadHistoryFromStore()
        runServerSearch(query: query, reset: true)
    }

    public func removeSearchHistory(_ query: String) {
        CinemaPreferencesStore.shared.removeSearchHistory(query)
        reloadHistoryFromStore()
    }

    public func clearSearchHistory() {
        CinemaPreferencesStore.shared.clearSearchHistory()
        reloadHistoryFromStore()
    }

    public func removeWatchHistoryEntry(_ entry: CinemaWatchHistoryEntry) {
        CinemaPreferencesStore.shared.removeWatchHistory(id: entry.id)
        reloadHistoryFromStore()
    }

    public func clearWatchHistory() {
        CinemaPreferencesStore.shared.clearWatchHistory(accountId: accountId, peerId: peerId.toInt64())
        reloadHistoryFromStore()
    }

    public func playHistoryEntry(_ entry: CinemaWatchHistoryEntry) {
        if let message = messagesByKey[entry.recordUniqueKey] {
            activePlaybackSeriesKey = entry.seriesKey
            activePlaybackEpisodeId = nil
            CinemaPreferencesStore.shared.recordWatchHistory(CinemaWatchHistoryEntry(
                accountId: entry.accountId,
                peerId: entry.peerId,
                messageId: entry.messageId,
                namespace: entry.namespace,
                seriesKey: entry.seriesKey,
                seriesTitle: entry.seriesTitle,
                episodeLabel: entry.episodeLabel,
                duration: entry.duration,
                position: entry.position,
                watchedAt: Date()
            ))
            reloadHistoryFromStore()
            CinemaUIHooks.shared.showVideoMessage(context, message, peerId)
            return
        }
        let messageId = MessageId(peerId: PeerId(entry.peerId), namespace: entry.namespace, id: entry.messageId)
        historyLoadDisposable.set((context.engine.messages.getMessagesLoadIfNecessary([messageId]) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            if case let .result(messages) = result, let message = messages.first {
                self.messagesByKey[entry.recordUniqueKey] = message
                CinemaPreferencesStore.shared.recordWatchHistory(CinemaWatchHistoryEntry(
                    accountId: entry.accountId,
                    peerId: entry.peerId,
                    messageId: entry.messageId,
                    namespace: entry.namespace,
                    seriesKey: entry.seriesKey,
                    seriesTitle: entry.seriesTitle,
                    episodeLabel: entry.episodeLabel,
                    duration: entry.duration,
                    position: entry.position,
                    watchedAt: Date()
                ))
                self.reloadHistoryFromStore()
                CinemaUIHooks.shared.showVideoMessage(self.context, message, self.peerId)
            }
        }))
    }

    public func locateHistoryEntryInChat(_ entry: CinemaWatchHistoryEntry) {
        let messageId = MessageId(peerId: PeerId(entry.peerId), namespace: entry.namespace, id: entry.messageId)
        onLocateMessage?(messageId)
    }

    private func reloadHistoryFromStore() {
        let prefs = CinemaPreferencesStore.shared.preferences
        searchHistory = prefs.searchHistory
        watchHistory = CinemaPreferencesStore.shared.watchHistory(accountId: accountId, peerId: peerId.toInt64())
    }

    public func updateFilter(_ next: CinemaFilterKind) {
        filter = next
        rebuildCatalogs()
    }

    public func updateSortOrder(_ next: CinemaSortOrder) {
        sortOrder = next
        CinemaPreferencesStore.shared.update { $0.sortOrder = next }
        rebuildCatalogs()
    }

    public func togglePosterAspect() {
        let next: CinemaPosterAspect = posterAspect == .poster ? .landscape : .poster
        posterAspect = next
        CinemaPreferencesStore.shared.update { $0.posterAspect = next }
    }

    public func updateScrapingEnabled(_ enabled: Bool) {
        scrapingEnabled = enabled
        CinemaPreferencesStore.shared.update { $0.scrapingEnabled = enabled }
        if enabled {
            scheduleBackgroundScraping()
        }
    }

    public func updateAutoPlayNext(_ enabled: Bool) {
        autoPlayNextEpisode = enabled
        CinemaPreferencesStore.shared.update { $0.autoPlayNextEpisode = enabled }
    }

    public func updateTMDBAPIKey(_ value: String) {
        tmdbAPIKey = value
        CinemaPreferencesStore.shared.update { $0.tmdbAPIKey = value.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    public func clearMetadataCacheAndRescrape() {
        Task {
            await CinemaMetadataScraper.shared.cache.clearAll()
            self.metadataMap = [:]
            self.remoteImages = [:]
            self.loadingImageURLs = []
            self.rebuildCatalogs()
            self.scheduleBackgroundScraping()
        }
    }

    public func refreshChannel() {
        browseState = nil
        activeBrowseTag = .video
        triedFileFallback = false
        hasMore = true
        isLoadingInitial = true
        loadInitialPage()
        refreshStoredPlaybackStates()
    }

    public func handleSearchTextChanged(_ newText: String) {
        searchText = newText
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        activeSearchQuery = trimmed
        if !trimmed.isEmpty {
            showHistoryView = false
            selectedSeriesKey = nil
        }
        searchDebounceTask?.cancel()
        if trimmed.isEmpty {
            searchDisposable.set(nil)
            serverSearchRecordsClear()
            rebuildCatalogs()
            return
        }
        rebuildCatalogs()
        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.runServerSearch(query: trimmed, reset: true)
        }
    }

    public func submitSearchNow() {
        searchDebounceTask?.cancel()
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        activeSearchQuery = trimmed
        if trimmed.isEmpty {
            serverSearchRecordsClear()
            rebuildCatalogs()
            return
        }
        showHistoryView = false
        selectedSeriesKey = nil
        CinemaPreferencesStore.shared.addSearchHistory(trimmed)
        reloadHistoryFromStore()
        runServerSearch(query: trimmed, reset: true)
    }

    public func clearSearch() {
        searchDebounceTask?.cancel()
        searchText = ""
        activeSearchQuery = ""
        searchDisposable.set(nil)
        serverSearchRecordsClear()
        rebuildCatalogs()
    }

    public func loadMoreSearchResults() {
        guard !isSearchingServer, serverSearchHasMore, !activeSearchQuery.isEmpty else { return }
        runServerSearch(query: activeSearchQuery, reset: false)
    }

    public func loadMoreVideos() {
        guard !isLoadingInitial, !isLoadingMore, hasMore else { return }
        isLoadingMore = true
        fetchBrowsePage(state: browseState, tag: activeBrowseTag)
    }

    public func playSeries(_ series: CinemaSeries) {
        guard let episode = series.nextPlayableEpisode else { return }
        playEpisode(episode, in: series, version: episode.bestPlaybackVersion)
    }

    public func playEpisode(_ episode: CinemaEpisode, in series: CinemaSeries, version: CinemaEpisodeVersion? = nil) {
        let targetVersion = version ?? episode.bestPlaybackVersion
        guard let message = messagesByKey[targetVersion.record.uniqueKey] else { return }
        activePlaybackSeriesKey = series.seriesKey
        activePlaybackEpisodeId = episode.id
        CinemaPreferencesStore.shared.recordWatchHistory(CinemaWatchHistoryEntry(
            accountId: accountId,
            peerId: targetVersion.record.peerId,
            messageId: targetVersion.record.messageId,
            namespace: targetVersion.record.namespace,
            seriesKey: series.seriesKey,
            seriesTitle: series.displayTitle,
            episodeLabel: episode.episodeLabel,
            duration: targetVersion.record.duration,
            position: targetVersion.record.playbackPosition ?? 0,
            watchedAt: Date()
        ))
        reloadHistoryFromStore()
        CinemaUIHooks.shared.showVideoMessage(context, message, peerId)
    }

    public func locateRecordInChat(_ record: CinemaVideoRecord) {
        guard let message = messagesByKey[record.uniqueKey] else { return }
        onLocateMessage?(message.id)
    }

    public func beginCustomMatch(for series: CinemaSeries) {
        customMatchSeries = series
        customMatchQuery = CinemaPreferencesStore.shared.preferences.customQueryOverrides[series.seriesKey]
            ?? series.metadata?.title
            ?? series.scrapeQuery
    }

    public func commitCustomMatch() {
        guard let series = customMatchSeries else { return }
        let query = customMatchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        CinemaPreferencesStore.shared.setCustomQuery(query, for: series.seriesKey)
        customMatchSeries = nil
        ensureScraped(series: series, forceRefresh: true, customQueryOverride: query.isEmpty ? nil : query)
    }

    public func rescrapeSeries(_ series: CinemaSeries) {
        ensureScraped(series: series, forceRefresh: true)
    }

    public func requestScrapeIfNeeded(for series: CinemaSeries) {
        guard scrapingEnabled else { return }
        if metadataMap[series.seriesKey] != nil || scrapingKeys.contains(series.seriesKey) {
            return
        }
        if scrapingKeys.count >= 4 {
            return
        }
        ensureScraped(series: series, forceRefresh: false)
    }

    public func loadRemoteImageIfNeeded(urlString: String?) {
        guard let urlString, !urlString.isEmpty else { return }
        if remoteImages[urlString] != nil || loadingImageURLs.contains(urlString) {
            return
        }
        loadingImageURLs.insert(urlString)
        Task {
            let data = await CinemaMetadataScraper.shared.fetchImageData(urlString: urlString)
            self.loadingImageURLs.remove(urlString)
            if let data, let image = NSImage(data: data) {
                self.remoteImages[urlString] = image
            }
        }
    }

    public func loadThumbnailIfNeeded(for record: CinemaVideoRecord) {
        let key = record.uniqueKey
        if videoThumbnails[key] != nil || thumbnailDisposables[key] != nil {
            return
        }
        guard let message = messagesByKey[key], let file = Self.extractVideoFile(from: message) else {
            return
        }
        if let immediate = file.immediateThumbnailData, let image = NSImage(data: immediate) {
            videoThumbnails[key] = image
        }
        guard let rep = file.previewRepresentations.max(by: { $0.dimensions.width < $1.dimensions.width }) else {
            return
        }
        let fileRef = FileMediaReference.message(message: MessageReference(message), media: file)
        let fetchDisposable = fetchedMediaResource(
            mediaBox: context.account.postbox.mediaBox,
            userLocation: fileRef.userLocation,
            userContentType: fileRef.userContentType,
            reference: fileRef.resourceReference(rep.resource),
            statsCategory: .video
        ).start()
        let dataDisposable = (context.account.postbox.mediaBox.resourceData(rep.resource) |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            if data.complete, let bytes = try? Data(contentsOf: URL(fileURLWithPath: data.path)), let image = NSImage(data: bytes) {
                self.videoThumbnails[key] = image
                self.thumbnailDisposables[key]?.dispose()
                self.thumbnailDisposables.removeValue(forKey: key)
            }
        })
        thumbnailDisposables[key] = ActionDisposable {
            fetchDisposable.dispose()
            dataDisposable.dispose()
        }
    }

    public func openPlayerSettings() {
        CinemaUIHooks.shared.openPlayerSettings(context.window)
    }

    private func loadPeerInfo() {
        peerDisposable.set((context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
            TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: peerId)
        ) |> deliverOnMainQueue).start(next: { [weak self] peer, count in
            guard let self else { return }
            if let peer = peer?._asPeer() {
                if let channel = peer as? TelegramChannel {
                    self.channelTitle = channel.title
                } else if let group = peer as? TelegramGroup {
                    self.channelTitle = group.title
                } else {
                    self.channelTitle = peer.debugDisplayTitle
                }
            }
            if let count, count > 0 {
                self.channelSubtitle = "\(count) 订阅者"
            }
        }))
    }

    private func installObservers() {
        observers.append(NotificationCenter.default.addObserver(
            forName: CinemaUIHooks.playbackCompletedNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  self.autoPlayNextEpisode,
                  let messageId = notification.userInfo?["messageId"] as? MessageId,
                  messageId.peerId == self.peerId else {
                return
            }
            Task { @MainActor in
                self.handlePlaybackCompleted(messageId: messageId)
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshStoredPlaybackStates()
            }
        })
    }

    private func handlePlaybackCompleted(messageId: MessageId) {
        guard let seriesKey = activePlaybackSeriesKey,
              let series = catalog.series.first(where: { $0.seriesKey == seriesKey })
                ?? searchCatalog.series.first(where: { $0.seriesKey == seriesKey }) else {
            return
        }
        guard let currentIndex = series.episodes.firstIndex(where: { ep in
            ep.versions.contains { $0.record.messageId == messageId.id && $0.record.namespace == messageId.namespace }
        }) else {
            return
        }
        let nextIndex = currentIndex + 1
        guard nextIndex < series.episodes.count else { return }
        let nextEpisode = series.episodes[nextIndex]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.playEpisode(nextEpisode, in: series)
        }
    }

    private func refreshStoredPlaybackStates() {
        let messageIds = messagesByKey.values.map(\.id)
        guard !messageIds.isEmpty else { return }
        let postbox = context.account.postbox
        _ = (postbox.transaction { transaction -> [MessageId: Double?] in
            var map: [MessageId: Double?] = [:]
            for id in messageIds {
                if let message = transaction.getMessage(id) {
                    map[id] = Self.extractPlaybackPosition(from: message)
                }
            }
            return map
        } |> deliverOnMainQueue).start(next: { [weak self] updates in
            guard let self else { return }
            var changed = false
            for (msgId, pos) in updates {
                let key = "\(msgId.peerId.toInt64()):\(msgId.namespace):\(msgId.id)"
                if let existing = self.recordsByKey[key], existing.playbackPosition != pos {
                    self.recordsByKey[key] = CinemaVideoRecord(
                        messageId: existing.messageId,
                        namespace: existing.namespace,
                        peerId: existing.peerId,
                        date: existing.date,
                        caption: existing.caption,
                        fileName: existing.fileName,
                        duration: existing.duration,
                        fileSize: existing.fileSize,
                        width: existing.width,
                        height: existing.height,
                        playbackPosition: pos,
                        isCached: existing.isCached
                    )
                    changed = true
                }
                if let pos {
                    CinemaPreferencesStore.shared.updateWatchHistoryPosition(
                        accountId: self.accountId,
                        peerId: msgId.peerId.toInt64(),
                        namespace: msgId.namespace,
                        messageId: msgId.id,
                        position: pos
                    )
                }
            }
            if changed {
                self.rebuildCatalogs()
                self.reloadHistoryFromStore()
            }
        })
    }

    private func loadInitialPage() {
        fetchBrowsePage(state: nil, tag: activeBrowseTag)
    }

    private func fetchBrowsePage(state: SearchMessagesState?, tag: MessageTags) {
        let location: SearchMessagesLocation = .peer(
            peerId: peerId,
            fromId: nil,
            tags: tag,
            reactions: nil,
            threadId: nil,
            minDate: nil,
            maxDate: nil
        )
        browseDisposable.set((context.engine.messages.searchMessages(
            location: location,
            query: "",
            state: state,
            limit: 100
        ) |> deliverOnMainQueue).start(next: { [weak self] result, nextState in
            guard let self else { return }
            let videoMessages = result.messages.filter { Self.extractVideoFile(from: $0) != nil }
            if state == nil && videoMessages.isEmpty && tag == .video && !self.triedFileFallback {
                self.triedFileFallback = true
                self.activeBrowseTag = .file
                self.fetchBrowsePage(state: nil, tag: .file)
                return
            }
            self.browseState = nextState
            self.hasMore = !result.completed
            self.totalServerCount = max(Int(result.totalCount), self.recordsByKey.count)
            self.ingestMessages(videoMessages, intoSearchBucket: false)
            self.isLoadingInitial = false
            self.isLoadingMore = false
            self.rebuildCatalogs()
            self.scheduleBackgroundScraping()
        }))
    }

    private func serverSearchRecordsClear() {
        searchRecordsByKey.removeAll()
        serverSearchState = nil
        serverSearchHasMore = false
        isSearchingServer = false
    }

    private func runServerSearch(query: String, reset: Bool) {
        if reset {
            searchRecordsByKey.removeAll()
            serverSearchState = nil
            serverSearchHasMore = false
        }
        isSearchingServer = true
        let location: SearchMessagesLocation = .peer(
            peerId: peerId,
            fromId: nil,
            tags: nil,
            reactions: nil,
            threadId: nil,
            minDate: nil,
            maxDate: nil
        )
        searchDisposable.set((context.engine.messages.searchMessages(
            location: location,
            query: query,
            state: reset ? nil : serverSearchState,
            limit: 100
        ) |> deliverOnMainQueue).start(next: { [weak self] result, nextState in
            guard let self, self.activeSearchQuery == query else { return }
            let videoMessages = result.messages.filter { Self.extractVideoFile(from: $0) != nil }
            self.serverSearchState = nextState
            self.serverSearchHasMore = !result.completed
            self.isSearchingServer = false
            self.ingestMessages(videoMessages, intoSearchBucket: true)
            if !videoMessages.isEmpty {
                CinemaPreferencesStore.shared.addSearchHistory(query)
                self.reloadHistoryFromStore()
            }
            self.rebuildCatalogs()
            self.scheduleBackgroundScraping()
        }))
    }

    private func ingestMessages(_ messages: [Message], intoSearchBucket: Bool) {
        let mediaBox = context.account.postbox.mediaBox
        for message in messages {
            guard let file = Self.extractVideoFile(from: message) else { continue }
            let duration = Double(file.duration ?? 0)
            let dimensions = file.dimensions?.size ?? .zero
            let isCached = mediaBox.completedResourcePath(file.resource) != nil
            let record = CinemaVideoRecord(
                messageId: message.id.id,
                namespace: message.id.namespace,
                peerId: message.id.peerId.toInt64(),
                date: message.timestamp,
                caption: message.text,
                fileName: file.fileName,
                duration: duration,
                fileSize: file.size ?? 0,
                width: Int(dimensions.width),
                height: Int(dimensions.height),
                playbackPosition: Self.extractPlaybackPosition(from: message),
                isCached: isCached
            )
            messagesByKey[record.uniqueKey] = message
            if intoSearchBucket {
                searchRecordsByKey[record.uniqueKey] = record
            } else {
                recordsByKey[record.uniqueKey] = record
            }
        }
    }

    private func rebuildCatalogs() {
        let allRecords = Array(recordsByKey.values)
        catalog = CinemaCatalogBuilder.buildCatalog(
            from: allRecords,
            metadataMap: metadataMap,
            sortOrder: sortOrder,
            filter: filter
        )
        if isSearching {
            var combined = recordsByKey
            for (k, v) in searchRecordsByKey {
                combined[k] = v
            }
            searchCatalog = CinemaCatalogBuilder.buildSearchCatalog(
                from: Array(combined.values),
                query: activeSearchQuery,
                metadataMap: metadataMap
            )
        } else {
            searchCatalog = .empty
        }
    }

    private func scheduleBackgroundScraping() {
        guard scrapingEnabled else { return }
        let targetSeries = (isSearching ? searchCatalog.series : catalog.series)
            .filter { metadataMap[$0.seriesKey] == nil }
            .prefix(24)
        guard !targetSeries.isEmpty else { return }
        let list = Array(targetSeries)
        let overrides = CinemaPreferencesStore.shared.preferences.customQueryOverrides
        let tmdbKey = tmdbAPIKey

        scrapeQueueTask?.cancel()
        scrapeQueueTask = Task { [weak self] in
            var index = 0
            while index < list.count && !Task.isCancelled {
                let batch = Array(list[index..<min(index + 3, list.count)])
                index += batch.count
                await withTaskGroup(of: (String, CinemaMetadata?).self) { group in
                    for series in batch {
                        let custom = overrides[series.seriesKey]
                        group.addTask {
                            let meta = await CinemaMetadataScraper.shared.metadata(
                                for: series,
                                customQuery: custom,
                                tmdbAPIKey: tmdbKey,
                                forceRefresh: false
                            )
                            return (series.seriesKey, meta)
                        }
                    }
                    for await (key, meta) in group {
                        guard !Task.isCancelled else { break }
                        if let meta {
                            await MainActor.run {
                                guard let self else { return }
                                if let matchedSeries = list.first(where: { $0.seriesKey == key }) {
                                    for sourceKey in matchedSeries.sourceSeriesKeys {
                                        self.metadataMap[sourceKey] = meta
                                    }
                                }
                                self.metadataMap[key] = meta
                                self.rebuildCatalogs()
                                self.loadRemoteImageIfNeeded(urlString: meta.posterURL)
                                self.loadRemoteImageIfNeeded(urlString: meta.backdropURL)
                            }
                        }
                    }
                }
            }
        }
    }

    private func ensureScraped(series: CinemaSeries, forceRefresh: Bool, customQueryOverride: String? = nil) {
        guard scrapingEnabled || forceRefresh else { return }
        let key = series.seriesKey
        scrapingKeys.insert(key)
        let query = customQueryOverride ?? CinemaPreferencesStore.shared.preferences.customQueryOverrides[key]
        let tmdbKey = tmdbAPIKey
        Task {
            let meta = await CinemaMetadataScraper.shared.metadata(
                for: series,
                customQuery: query,
                tmdbAPIKey: tmdbKey,
                forceRefresh: forceRefresh
            )
            self.scrapingKeys.remove(key)
            if let meta {
                for sourceKey in series.sourceSeriesKeys {
                    self.metadataMap[sourceKey] = meta
                }
                self.metadataMap[key] = meta
                self.rebuildCatalogs()
                self.loadRemoteImageIfNeeded(urlString: meta.posterURL)
                self.loadRemoteImageIfNeeded(urlString: meta.backdropURL)
            }
        }
    }

    nonisolated private static func extractVideoFile(from message: Message) -> TelegramMediaFile? {
        for media in message.media {
            if let file = media as? TelegramMediaFile {
                if file.isVideo && !file.isAnimated && !file.isInstantVideo {
                    return file
                }
                if file.mimeType.lowercased().hasPrefix("video/") && !file.isAnimated {
                    return file
                }
                if let name = file.fileName?.lowercased() {
                    let exts = [".mp4", ".mkv", ".mov", ".webm", ".avi", ".m4v", ".ts"]
                    if exts.contains(where: { name.hasSuffix($0) }) {
                        return file
                    }
                }
            }
        }
        return nil
    }

    nonisolated private static func extractPlaybackPosition(from message: Message) -> Double? {
        for attribute in message.attributes {
            if let derived = attribute as? DerivedDataMessageAttribute,
               let state = derived.data["mps"]?.get(MediaPlaybackStoredState.self) {
                return state.timestamp
            }
        }
        return nil
    }
}
