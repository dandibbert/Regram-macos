import Cocoa
import SwiftUI
import CinemaCore

private struct CinemaPalette {
    let isDark: Bool
    let accent: Color

    var background: Color {
        isDark ? Color(red: 0.075, green: 0.082, blue: 0.105) : Color(red: 0.96, green: 0.965, blue: 0.978)
    }

    var elevatedSurface: Color {
        isDark ? Color(red: 0.115, green: 0.125, blue: 0.158) : Color.white
    }

    var cardSurface: Color {
        isDark ? Color(red: 0.135, green: 0.145, blue: 0.182) : Color.white
    }

    var subtleFill: Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
    }

    var border: Color {
        isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)
    }

    var primaryText: Color {
        isDark ? Color.white : Color(red: 0.11, green: 0.12, blue: 0.15)
    }

    var secondaryText: Color {
        isDark ? Color.white.opacity(0.64) : Color.black.opacity(0.56)
    }

    var tertiaryText: Color {
        isDark ? Color.white.opacity(0.42) : Color.black.opacity(0.38)
    }
}

public struct CinemaRootView: View {
    @ObservedObject var viewModel: CinemaChannelViewModel

    public init(viewModel: CinemaChannelViewModel) {
        self.viewModel = viewModel
    }

    private var palette: CinemaPalette {
        CinemaPalette(isDark: viewModel.isDarkTheme, accent: viewModel.accentColor)
    }

    public var body: some View {
        GeometryReader { geo in
            let width = max(320, geo.size.width)
            ZStack {
                palette.background
                VStack(spacing: 0) {
                    CinemaTopBar(viewModel: viewModel, palette: palette, containerWidth: width)
                    Divider().opacity(viewModel.isDarkTheme ? 0.14 : 0.08)
                    Group {
                        if let series = viewModel.selectedSeries {
                            CinemaSeriesDetailView(viewModel: viewModel, series: series, palette: palette, containerWidth: width)
                        } else if viewModel.showHistoryView {
                            CinemaHistoryView(viewModel: viewModel, palette: palette, containerWidth: width)
                        } else if viewModel.isSearching {
                            CinemaSearchResultsView(viewModel: viewModel, palette: palette, containerWidth: width)
                        } else {
                            CinemaHomeView(viewModel: viewModel, palette: palette, containerWidth: width)
                        }
                    }
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                }
                .frame(width: width, height: geo.size.height, alignment: .top)
            }
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(viewModel.isDarkTheme ? .dark : .light)
        .sheet(item: $viewModel.customMatchSeries) { series in
            CinemaCustomMatchSheet(viewModel: viewModel, series: series, palette: palette)
        }
    }
}

private struct CinemaTopBar: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let palette: CinemaPalette
    let containerWidth: CGFloat

    private var inlineSearch: Bool {
        containerWidth >= 820
    }

    private var compactButtons: Bool {
        containerWidth < 560
    }

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                if viewModel.selectedSeries != nil {
                    Button(action: { viewModel.closeSeriesDetail() }) {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12.5, weight: .semibold))
                            if !compactButtons {
                                Text("返回")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                        }
                        .foregroundColor(palette.primaryText)
                        .padding(.horizontal, compactButtons ? 8 : 10)
                        .padding(.vertical, 6)
                        .background(palette.subtleFill)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                } else if viewModel.showHistoryView {
                    Button(action: { viewModel.closeHistoryView() }) {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12.5, weight: .semibold))
                            if !compactButtons {
                                Text("返回")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                        }
                        .foregroundColor(palette.primaryText)
                        .padding(.horizontal, compactButtons ? 8 : 10)
                        .padding(.vertical, 6)
                        .background(palette.subtleFill)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(viewModel.channelTitle.isEmpty ? "影院频道" : viewModel.channelTitle)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(palette.primaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text("影院")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(palette.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(palette.accent.opacity(0.16))
                            .clipShape(Capsule())
                            .fixedSize()
                    }
                    Text(subtitleLine)
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                if inlineSearch {
                    searchField
                        .frame(width: min(260, max(180, containerWidth * 0.25)))
                }

                HStack(spacing: 6) {
                    Button(action: { viewModel.toggleHistoryView() }) {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 12.5))
                            if !compactButtons {
                                Text("历史")
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .foregroundColor(viewModel.showHistoryView ? .white : palette.primaryText)
                        .padding(.horizontal, compactButtons ? 8 : 9)
                        .padding(.vertical, 6)
                        .background(viewModel.showHistoryView ? palette.accent : palette.subtleFill)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help("观看历史与搜索历史")

                    Button(action: { viewModel.togglePosterAspect() }) {
                        Image(systemName: viewModel.posterAspect == .poster ? "rectangle.grid.2x2" : "rectangle.split.2x2")
                            .font(.system(size: 12.5))
                            .foregroundColor(palette.primaryText)
                            .frame(width: 28, height: 28)
                            .background(palette.subtleFill)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help(viewModel.posterAspect == .poster ? "切换为横版封面" : "切换为竖版海报")

                    Button(action: { viewModel.showSettingsPopover.toggle() }) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 12.5))
                            .foregroundColor(palette.primaryText)
                            .frame(width: 28, height: 28)
                            .background(palette.subtleFill)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help("影院与刮削设置")
                    .popover(isPresented: $viewModel.showSettingsPopover, arrowEdge: .bottom) {
                        CinemaSettingsPopover(viewModel: viewModel, palette: palette)
                    }

                    Button(action: { viewModel.onSwitchToChat?() }) {
                        HStack(spacing: 4) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 12))
                            if !compactButtons {
                                Text("聊天")
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                        .foregroundColor(palette.primaryText)
                        .padding(.horizontal, compactButtons ? 8 : 10)
                        .padding(.vertical, 6)
                        .background(palette.subtleFill)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help("切换回聊天模式")
                }
                .fixedSize()
            }

            if !inlineSearch {
                searchField
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(width: containerWidth)
        .background(palette.elevatedSurface.opacity(viewModel.isDarkTheme ? 0.92 : 0.96))
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundColor(palette.secondaryText)
            TextField("搜索片名、集数、字幕组…", text: Binding(
                get: { viewModel.searchText },
                set: { viewModel.handleSearchTextChanged($0) }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .foregroundColor(palette.primaryText)
            .onSubmit {
                viewModel.submitSearchNow()
            }
            if viewModel.isSearchingServer {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
            } else if !viewModel.searchText.isEmpty {
                Button(action: { viewModel.clearSearch() }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(palette.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(palette.subtleFill)
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(palette.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private var subtitleLine: String {
        if viewModel.isLoadingInitial && viewModel.catalog.totalVideos == 0 {
            return "正在加载频道影片…"
        }
        let seriesCount = viewModel.catalog.series.count
        let videoCount = viewModel.catalog.totalVideos
        if viewModel.totalServerCount > videoCount {
            return "已整理 \(seriesCount) 部作品 · 已加载 \(videoCount)/\(viewModel.totalServerCount) 个视频"
        }
        return "已整理 \(seriesCount) 部作品 · 共 \(videoCount) 个视频"
    }
}

private struct CinemaSettingsPopover: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let palette: CinemaPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("影院模式设置")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(palette.primaryText)

            Toggle("自动刮削海报与分集信息（Bangumi）", isOn: Binding(
                get: { viewModel.scrapingEnabled },
                set: { viewModel.updateScrapingEnabled($0) }
            ))
            .font(.system(size: 12.5))

            Toggle("播完自动连播下一集", isOn: Binding(
                get: { viewModel.autoPlayNextEpisode },
                set: { viewModel.updateAutoPlayNext($0) }
            ))
            .font(.system(size: 12.5))

            VStack(alignment: .leading, spacing: 5) {
                Text("TMDB API Key（可选，用于高清背景图与电影/美剧刮削）")
                    .font(.system(size: 11.5))
                    .foregroundColor(palette.secondaryText)
                TextField("粘贴 TMDB v3 Key 或 v4 Token", text: Binding(
                    get: { viewModel.tmdbAPIKey },
                    set: { viewModel.updateTMDBAPIKey($0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
            }

            Divider()

            HStack(spacing: 8) {
                Button("刷新片单") {
                    viewModel.showSettingsPopover = false
                    viewModel.refreshChannel()
                }
                Button("清除缓存重刮") {
                    viewModel.showSettingsPopover = false
                    viewModel.clearMetadataCacheAndRescrape()
                }
                Spacer()
                Button("播放器设置") {
                    viewModel.showSettingsPopover = false
                    viewModel.openPlayerSettings()
                }
            }
            .controlSize(.small)

            Divider()

            Button(role: .destructive) {
                viewModel.showSettingsPopover = false
                viewModel.onDisableCinemaMode?()
            } label: {
                Text("取消此频道的影院模式")
                    .font(.system(size: 12.5))
            }
            .buttonStyle(.plain)
            .foregroundColor(.red)
        }
        .padding(16)
        .frame(width: 340)
    }
}

private struct CinemaCustomMatchSheet: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let series: CinemaSeries
    let palette: CinemaPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("手动指定刮削名称")
                .font(.system(size: 15, weight: .semibold))
            Text("当前解析名：\(series.title)")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            TextField("输入准确的番剧或影视名称", text: $viewModel.customMatchQuery)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    viewModel.commitCustomMatch()
                }
            HStack {
                Spacer()
                Button("取消") {
                    viewModel.customMatchSeries = nil
                }
                Button("重新刮削") {
                    viewModel.commitCustomMatch()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

private struct CinemaHomeView: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let palette: CinemaPalette
    let containerWidth: CGFloat

    private var gridColumns: [GridItem] {
        let horizontalPad: CGFloat = containerWidth < 520 ? 28 : 40
        let available = max(240, containerWidth - horizontalPad)
        let targetMin: CGFloat = viewModel.posterAspect == .poster
            ? (containerWidth < 520 ? 128 : 152)
            : (containerWidth < 520 ? 200 : 236)
        let count = max(2, Int((available + 14) / (targetMin + 14)))
        return Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: count)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if !viewModel.searchHistory.isEmpty {
                    CinemaSearchHistoryStrip(viewModel: viewModel, palette: palette)
                }

                if !viewModel.watchHistory.isEmpty {
                    recentHistoryShelf
                } else if !viewModel.catalog.continueWatching.isEmpty {
                    continueWatchingSection
                }

                filterAndSortBar

                if viewModel.isLoadingInitial && viewModel.catalog.series.isEmpty {
                    loadingPlaceholder
                } else if viewModel.catalog.series.isEmpty {
                    emptyPlaceholder
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 18) {
                        ForEach(viewModel.catalog.series) { series in
                            CinemaSeriesCard(
                                viewModel: viewModel,
                                series: series,
                                aspect: viewModel.posterAspect,
                                palette: palette
                            )
                        }
                    }

                    if viewModel.hasMore {
                        HStack {
                            Spacer()
                            Button(action: { viewModel.loadMoreVideos() }) {
                                HStack(spacing: 8) {
                                    if viewModel.isLoadingMore {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "arrow.down.circle")
                                    }
                                    Text(viewModel.isLoadingMore ? "正在加载更早的视频…" : "加载更早的视频")
                                        .font(.system(size: 13, weight: .medium))
                                }
                                .foregroundColor(palette.primaryText)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(palette.subtleFill)
                                .overlay(Capsule().stroke(palette.border, lineWidth: 1))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.isLoadingMore)
                            Spacer()
                        }
                        .padding(.top, 8)
                    }
                }
            }
            .padding(.horizontal, containerWidth < 520 ? 14 : 20)
            .padding(.vertical, 16)
            .frame(width: containerWidth, alignment: .topLeading)
        }
    }

    private var recentHistoryShelf: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近观看")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(palette.primaryText)
                Spacer()
                Button(action: { viewModel.toggleHistoryView() }) {
                    Text("查看全部 (\(viewModel.watchHistory.count))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.accent)
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(viewModel.watchHistory.prefix(10)) { entry in
                        CinemaWatchHistoryCard(viewModel: viewModel, entry: entry, palette: palette)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("继续观看")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(palette.primaryText)
                Spacer()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(viewModel.catalog.continueWatching) { item in
                        CinemaContinueCard(viewModel: viewModel, item: item, palette: palette)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var filterAndSortBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(CinemaFilterKind.allCases, id: \.self) { kind in
                        let selected = viewModel.filter == kind
                        Button(action: { viewModel.updateFilter(kind) }) {
                            Text(filterTitle(kind))
                                .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                                .foregroundColor(selected ? Color.white : palette.secondaryText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(selected ? palette.accent : palette.subtleFill)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Menu {
                ForEach(CinemaSortOrder.allCases, id: \.self) { order in
                    Button(action: { viewModel.updateSortOrder(order) }) {
                        if viewModel.sortOrder == order {
                            Label(sortTitle(order), systemImage: "checkmark")
                        } else {
                            Text(sortTitle(order))
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11))
                    Text(sortTitle(viewModel.sortOrder))
                        .font(.system(size: 12.5))
                }
                .foregroundColor(palette.secondaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(palette.subtleFill)
                .clipShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private var loadingPlaceholder: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text("正在扫描频道视频并聚合剧集…")
                .font(.system(size: 13))
                .foregroundColor(palette.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 90)
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "film.stack")
                .font(.system(size: 36))
                .foregroundColor(palette.tertiaryText)
            Text(viewModel.filter == .all ? "这个频道里暂时没有检测到视频" : "当前筛选条件下没有视频")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(palette.secondaryText)
            if viewModel.filter != .all {
                Button("显示全部") {
                    viewModel.updateFilter(.all)
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 90)
    }

    private func filterTitle(_ kind: CinemaFilterKind) -> String {
        switch kind {
        case .all: return "全部"
        case .series: return "剧集"
        case .movies: return "单片"
        case .unwatched: return "未看完"
        case .cached: return "已缓存"
        }
    }

    private func sortTitle(_ order: CinemaSortOrder) -> String {
        switch order {
        case .latest: return "最近更新"
        case .title: return "按名称"
        case .episodeCount: return "按集数"
        }
    }
}

private struct CinemaContinueCard: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let item: CinemaContinueItem
    let palette: CinemaPalette
    @State private var hovered = false

    var body: some View {
        Button(action: { viewModel.playEpisode(item.episode, in: item.series, version: item.version) }) {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomLeading) {
                    CinemaArtworkImage(
                        remoteImage: item.series.metadata?.backdropURL.flatMap { viewModel.remoteImages[$0] },
                        fallbackThumb: viewModel.videoThumbnails[item.version.record.uniqueKey],
                        title: item.series.displayTitle,
                        palette: palette
                    )
                    .frame(width: 248, height: 140)
                    .clipped()

                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.75)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    if hovered {
                        ZStack {
                            Color.black.opacity(0.28)
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 40))
                                .foregroundColor(.white)
                                .shadow(radius: 8)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.episode.episodeLabel)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.65))
                                .clipShape(Capsule())
                            Spacer()
                            let remaining = max(0, item.version.record.duration - (item.version.record.playbackPosition ?? 0))
                            Text("剩余 \(CinemaFormatting.duration(remaining))")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(.white.opacity(0.9))
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.25))
                                Capsule().fill(palette.accent)
                                    .frame(width: max(6, geo.size.width * item.version.record.watchProgress))
                            }
                        }
                        .frame(height: 3.5)
                    }
                    .padding(10)
                }
                .frame(width: 248, height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(hovered ? palette.accent.opacity(0.7) : palette.border, lineWidth: 1)
                )

                Text(item.series.displayTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1)
            }
            .frame(width: 248)
            .scaleEffect(hovered ? 1.02 : 1.0)
            .animation(.easeOut(duration: 0.16), value: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .onAppear {
            viewModel.loadThumbnailIfNeeded(for: item.version.record)
            viewModel.loadRemoteImageIfNeeded(urlString: item.series.metadata?.backdropURL)
        }
    }
}

private struct CinemaSeriesCard: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let series: CinemaSeries
    let aspect: CinemaPosterAspect
    let palette: CinemaPalette
    @State private var hovered = false

    private var aspectRatio: CGFloat {
        aspect == .poster ? (2.0 / 3.0) : (16.0 / 9.0)
    }

    private var preferredRemoteURL: String? {
        if aspect == .poster {
            return series.metadata?.posterURL ?? series.metadata?.backdropURL
        }
        return series.metadata?.backdropURL ?? series.metadata?.posterURL
    }

    var body: some View {
        Button(action: { viewModel.openSeries(series) }) {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .overlay(
                        CinemaArtworkImage(
                            remoteImage: preferredRemoteURL.flatMap { viewModel.remoteImages[$0] },
                            fallbackThumb: viewModel.videoThumbnails[series.representativeRecord.uniqueKey],
                            title: series.displayTitle,
                            palette: palette
                        )
                    )
                    .overlay(
                        VStack {
                            HStack {
                                if let res = series.bestResolution {
                                    Text(res)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2.5)
                                        .background(Color.black.opacity(0.68))
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                }
                                Spacer()
                                Text(series.episodeCountBadge)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.72))
                                    .clipShape(Capsule())
                            }
                            Spacer()
                            HStack {
                                if let rating = series.metadata?.rating {
                                    HStack(spacing: 3) {
                                        Image(systemName: "star.fill")
                                            .font(.system(size: 9.5))
                                            .foregroundColor(Color(red: 1.0, green: 0.78, blue: 0.25))
                                        Text(String(format: "%.1f", rating))
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(.white)
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.72))
                                    .clipShape(Capsule())
                                }
                                Spacer()
                            }
                        }
                        .padding(8)
                    )
                    .overlay(
                        Group {
                            if hovered {
                                ZStack {
                                    Color.black.opacity(0.32)
                                    Button(action: { viewModel.playSeries(series) }) {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 20))
                                            .foregroundColor(.white)
                                            .frame(width: 48, height: 48)
                                            .background(palette.accent.opacity(0.92))
                                            .clipShape(Circle())
                                            .shadow(color: .black.opacity(0.35), radius: 10)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(hovered ? palette.accent.opacity(0.75) : palette.border, lineWidth: hovered ? 1.5 : 1)
                    )
                    .shadow(color: Color.black.opacity(hovered ? 0.32 : 0.14), radius: hovered ? 12 : 5, y: hovered ? 6 : 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(series.displayTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(cardSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 2)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .scaleEffect(hovered ? 1.025 : 1.0)
            .animation(.easeOut(duration: 0.16), value: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .contextMenu {
            Button("立即播放") { viewModel.playSeries(series) }
            Button("查看剧集详情") { viewModel.openSeries(series) }
            Divider()
            Button("重新刮削元数据") { viewModel.rescrapeSeries(series) }
            Button("手动指定名称匹配…") { viewModel.beginCustomMatch(for: series) }
            Divider()
            Button("在聊天中定位最新消息") { viewModel.locateRecordInChat(series.representativeRecord) }
        }
        .onAppear {
            viewModel.loadThumbnailIfNeeded(for: series.representativeRecord)
            viewModel.loadRemoteImageIfNeeded(urlString: preferredRemoteURL)
            viewModel.requestScrapeIfNeeded(for: series)
        }
    }

    private var cardSubtitle: String {
        var parts: [String] = []
        if let badge = series.seasonBadgeText {
            parts.append(badge)
        }
        if let year = series.year {
            parts.append("\(year)")
        } else if let airDate = series.metadata?.airDate, airDate.count >= 4 {
            parts.append(String(airDate.prefix(4)))
        }
        if let group = series.episodes.first?.primaryVersion.parsed.releaseGroup {
            parts.append(group)
        }
        return parts.isEmpty ? "共 \(series.episodes.count) 个视频" : parts.joined(separator: " · ")
    }
}

private struct CinemaSeriesDetailView: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let series: CinemaSeries
    let palette: CinemaPalette
    let containerWidth: CGFloat
    @State private var expandedSummary = false
    @State private var reverseOrder = false
    @State private var selectedReleaseGroup: String?

    private var availableReleaseGroups: [String] {
        var groups: [String] = []
        for ep in series.episodes {
            for v in ep.versions {
                if let g = v.parsed.releaseGroup, !g.isEmpty, !groups.contains(g) {
                    groups.append(g)
                }
            }
        }
        return groups
    }

    private var displayedEpisodes: [CinemaEpisode] {
        let filtered: [CinemaEpisode]
        if let group = selectedReleaseGroup {
            filtered = series.episodes.compactMap { ep in
                let matching = ep.versions.filter { $0.parsed.releaseGroup == group }
                guard !matching.isEmpty else { return nil }
                return CinemaEpisode(
                    id: ep.id,
                    seriesKey: ep.seriesKey,
                    season: ep.season,
                    episodeNumber: ep.episodeNumber,
                    episodeLabel: ep.episodeLabel,
                    isSpecial: ep.isSpecial,
                    versions: matching,
                    scrapedInfo: ep.scrapedInfo
                )
            }
        } else {
            filtered = series.episodes
        }
        return reverseOrder ? filtered.reversed() : filtered
    }

    private var posterImage: NSImage? {
        series.metadata?.posterURL.flatMap { viewModel.remoteImages[$0] }
    }

    private var backdropImage: NSImage? {
        (series.metadata?.backdropURL ?? series.metadata?.posterURL).flatMap { viewModel.remoteImages[$0] }
            ?? viewModel.videoThumbnails[series.representativeRecord.uniqueKey]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heroHeader
                VStack(alignment: .leading, spacing: 18) {
                    let seasons = viewModel.relatedSeasons(for: series)
                    if !seasons.isEmpty {
                        seasonSwitcher(seasons)
                    }

                    HStack(spacing: 10) {
                        Text(series.isSeries ? "选集（共 \(displayedEpisodes.count) 集）" : "影片文件")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(palette.primaryText)
                        if series.episodes.count > 1 {
                            Button(action: { reverseOrder.toggle() }) {
                                HStack(spacing: 4) {
                                    Image(systemName: reverseOrder ? "arrow.down" : "arrow.up")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(reverseOrder ? "倒序" : "正序")
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                                .foregroundColor(palette.secondaryText)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(palette.subtleFill)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        if viewModel.scrapingKeys.contains(series.seriesKey) {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("正在刮削元数据…")
                                    .font(.system(size: 12))
                                    .foregroundColor(palette.secondaryText)
                            }
                        }
                    }

                    let groups = availableReleaseGroups
                    if groups.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                Button(action: { selectedReleaseGroup = nil }) {
                                    Text("全部字幕组")
                                        .font(.system(size: 11.5, weight: selectedReleaseGroup == nil ? .semibold : .regular))
                                        .foregroundColor(selectedReleaseGroup == nil ? .white : palette.secondaryText)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4.5)
                                        .background(selectedReleaseGroup == nil ? palette.accent : palette.subtleFill)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                ForEach(groups, id: \.self) { group in
                                    let isSel = selectedReleaseGroup == group
                                    Button(action: { selectedReleaseGroup = isSel ? nil : group }) {
                                        Text(group)
                                            .font(.system(size: 11.5, weight: isSel ? .semibold : .regular))
                                            .foregroundColor(isSel ? .white : palette.secondaryText)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4.5)
                                            .background(isSel ? palette.accent : palette.subtleFill)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    LazyVStack(spacing: 10) {
                        ForEach(displayedEpisodes) { episode in
                            CinemaEpisodeRow(
                                viewModel: viewModel,
                                series: series,
                                episode: episode,
                                palette: palette,
                                containerWidth: containerWidth
                            )
                        }
                    }
                }
                .padding(.horizontal, containerWidth < 560 ? 14 : 22)
                .padding(.vertical, 18)
            }
            .frame(width: containerWidth, alignment: .topLeading)
        }
        .onAppear {
            viewModel.loadThumbnailIfNeeded(for: series.representativeRecord)
            viewModel.loadRemoteImageIfNeeded(urlString: series.metadata?.posterURL)
            viewModel.loadRemoteImageIfNeeded(urlString: series.metadata?.backdropURL)
        }
    }

    private var heroHeader: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { geo in
                ZStack {
                    if let backdrop = backdropImage {
                        Image(nsImage: backdrop)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .blur(radius: 26)
                            .scaleEffect(1.12)
                            .clipped()
                    } else {
                        LinearGradient(
                            colors: [palette.accent.opacity(0.32), palette.background],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
                    LinearGradient(
                        colors: [
                            palette.background.opacity(viewModel.isDarkTheme ? 0.35 : 0.55),
                            palette.background.opacity(viewModel.isDarkTheme ? 0.84 : 0.90),
                            palette.background
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }

            HStack(alignment: .bottom, spacing: containerWidth < 560 ? 14 : 20) {
                let posterW: CGFloat = containerWidth < 560 ? 112 : 148
                let posterH: CGFloat = posterW * 1.48
                CinemaArtworkImage(
                    remoteImage: posterImage,
                    fallbackThumb: viewModel.videoThumbnails[series.representativeRecord.uniqueKey],
                    title: series.displayTitle,
                    palette: palette
                )
                .frame(width: posterW, height: posterH)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.42), radius: 18, y: 8)

                VStack(alignment: .leading, spacing: 9) {
                    Text(series.displayTitle)
                        .font(.system(size: containerWidth < 560 ? 20 : 24, weight: .bold))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(2)

                    if let orig = series.displayOriginalTitle, !orig.isEmpty {
                        Text(orig)
                            .font(.system(size: 12.5))
                            .foregroundColor(palette.secondaryText)
                            .lineLimit(1)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            if let rating = series.metadata?.rating {
                                HStack(spacing: 3) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(red: 1.0, green: 0.78, blue: 0.25))
                                    Text(String(format: "%.1f", rating))
                                        .font(.system(size: 12, weight: .bold))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(palette.subtleFill)
                                .clipShape(Capsule())
                            }
                            if let badge = series.seasonBadgeText {
                                heroPill(badge)
                            }
                            if let airDate = series.metadata?.airDate, !airDate.isEmpty {
                                heroPill(String(airDate.prefix(10)))
                            } else if let year = series.year {
                                heroPill("\(year)")
                            }
                            if let res = series.bestResolution {
                                heroPill(res)
                            }
                            if let meta = series.metadata {
                                heroPill(meta.source == .tmdb ? "TMDB" : (meta.source == .combined ? "Bangumi + TMDB" : "Bangumi"))
                            }
                        }
                    }

                    let tags = (series.metadata?.tags ?? []).isEmpty ? Array(series.tags.prefix(5)) : series.metadata!.tags
                    if !tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(tags.prefix(5), id: \.self) { tag in
                                    Text(tag)
                                        .font(.system(size: 11))
                                        .foregroundColor(palette.secondaryText)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2.5)
                                        .background(palette.subtleFill)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                            }
                        }
                    }

                    if let summary = series.metadata?.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 12.5))
                            .foregroundColor(palette.secondaryText)
                            .lineLimit(expandedSummary ? nil : 3)
                            .onTapGesture { expandedSummary.toggle() }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button(action: { viewModel.playSeries(series) }) {
                                HStack(spacing: 6) {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 12))
                                    Text(primaryPlayTitle)
                                        .font(.system(size: 13, weight: .semibold))
                                        .lineLimit(1)
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8.5)
                                .background(palette.accent)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            Button(action: { viewModel.rescrapeSeries(series) }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11))
                                    Text("重刮")
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .foregroundColor(palette.primaryText)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .background(palette.subtleFill)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            Button(action: { viewModel.beginCustomMatch(for: series) }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "wand.and.stars")
                                        .font(.system(size: 11))
                                    Text("手动匹配")
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .foregroundColor(palette.primaryText)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .background(palette.subtleFill)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 2)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, containerWidth < 560 ? 14 : 22)
            .padding(.top, 20)
            .padding(.bottom, 18)
        }
        .frame(width: containerWidth)
        .frame(minHeight: containerWidth < 560 ? 220 : 264)
        .clipped()
    }

    private func seasonSwitcher(_ seasons: [CinemaSeries]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(seasons) { item in
                    let isCurrent = item.seriesKey == series.seriesKey
                    Button(action: { viewModel.openSeries(item) }) {
                        Text(item.seasonBadgeText ?? (item.metadata?.airDate.map { String($0.prefix(4)) + " 正篇" } ?? "正篇"))
                            .font(.system(size: 12.5, weight: isCurrent ? .semibold : .regular))
                            .foregroundColor(isCurrent ? .white : palette.secondaryText)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .background(isCurrent ? palette.accent : palette.subtleFill)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func heroPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(palette.primaryText.opacity(0.9))
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(palette.subtleFill)
            .clipShape(Capsule())
    }

    private var primaryPlayTitle: String {
        guard let next = series.nextPlayableEpisode else { return "开始播放" }
        if next.isInProgress, let pos = next.bestPlaybackVersion.record.playbackPosition {
            return "继续播放 \(next.episodeLabel) (\(CinemaFormatting.duration(pos)))"
        }
        return series.isSeries ? "播放 \(next.episodeLabel)" : "立即播放"
    }
}

private struct CinemaEpisodeRow: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let series: CinemaSeries
    let episode: CinemaEpisode
    let palette: CinemaPalette
    let containerWidth: CGFloat
    @State private var hovered = false

    private var primary: CinemaEpisodeVersion {
        episode.bestPlaybackVersion
    }

    private var thumbWidth: CGFloat {
        containerWidth < 560 ? 116 : 148
    }

    private var thumbHeight: CGFloat {
        (thumbWidth * 9.0 / 16.0).rounded()
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: { viewModel.playEpisode(episode, in: series, version: primary) }) {
                ZStack(alignment: .bottomTrailing) {
                    CinemaArtworkImage(
                        remoteImage: nil,
                        fallbackThumb: viewModel.videoThumbnails[primary.record.uniqueKey],
                        title: episode.episodeLabel,
                        palette: palette
                    )
                    .frame(width: thumbWidth, height: thumbHeight)
                    .clipped()

                    if hovered {
                        ZStack {
                            Color.black.opacity(0.32)
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 30))
                                .foregroundColor(.white)
                        }
                    }

                    if primary.record.duration > 0 {
                        Text(CinemaFormatting.duration(primary.record.duration))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.75))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .padding(6)
                    }

                    if episode.watchProgress > 0.01 {
                        GeometryReader { geo in
                            VStack {
                                Spacer()
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(Color.white.opacity(0.22))
                                    Rectangle().fill(palette.accent)
                                        .frame(width: geo.size.width * episode.watchProgress)
                                }
                                .frame(height: 3)
                            }
                        }
                    }
                }
                .frame(width: thumbWidth, height: thumbHeight)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(palette.border, lineWidth: 1))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Text(episode.episodeLabel)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                        .fixedSize()
                    if let epTitle = episode.scrapedInfo?.title, !epTitle.isEmpty {
                        Text(epTitle)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(palette.primaryText.opacity(0.88))
                            .lineLimit(1)
                    }
                    if episode.isWatched {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundColor(palette.accent)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let group = primary.parsed.releaseGroup {
                            metaChip(group, highlighted: true)
                        }
                        if let res = primary.resolution {
                            metaChip(res, highlighted: false)
                        }
                        ForEach(primary.parsed.technicalTags.filter { $0 != primary.resolution }.prefix(3), id: \.self) { tag in
                            metaChip(tag, highlighted: false)
                        }
                        if primary.record.fileSize > 0 {
                            Text(CinemaFormatting.fileSize(primary.record.fileSize))
                                .font(.system(size: 11))
                                .foregroundColor(palette.secondaryText)
                        }
                        if primary.record.isCached {
                            metaChip("已缓存", highlighted: true)
                        }
                    }
                }

                if !primary.record.caption.isEmpty {
                    Text(primary.record.caption.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 11.5))
                        .foregroundColor(palette.tertiaryText)
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                viewModel.playEpisode(episode, in: series, version: primary)
            }

            HStack(spacing: 8) {
                if episode.versions.count > 1 {
                    Menu {
                        ForEach(episode.versions) { version in
                            Button(action: { viewModel.playEpisode(episode, in: series, version: version) }) {
                                Text("\(version.displayBadge) (\(CinemaFormatting.fileSize(version.record.fileSize)))")
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.stack.3d.up")
                                .font(.system(size: 11))
                            Text("\(episode.versions.count) 版本")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundColor(palette.primaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(palette.subtleFill)
                        .clipShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                Button(action: { viewModel.locateRecordInChat(primary.record) }) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 13))
                        .foregroundColor(palette.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(palette.subtleFill)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help("在聊天记录中定位原消息")
            }
        }
        .padding(10)
        .background(hovered ? palette.cardSurface : palette.cardSurface.opacity(viewModel.isDarkTheme ? 0.62 : 0.85))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(hovered ? palette.accent.opacity(0.45) : palette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hovered = $0 }
        .onAppear {
            viewModel.loadThumbnailIfNeeded(for: primary.record)
        }
    }

    private func metaChip(_ text: String, highlighted: Bool) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundColor(highlighted ? palette.accent : palette.secondaryText)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(highlighted ? palette.accent.opacity(0.14) : palette.subtleFill)
            .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

private struct CinemaSearchResultsView: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let palette: CinemaPalette
    let containerWidth: CGFloat

    private var gridColumns: [GridItem] {
        let horizontalPad: CGFloat = containerWidth < 520 ? 28 : 40
        let available = max(240, containerWidth - horizontalPad)
        let targetMin: CGFloat = viewModel.posterAspect == .poster
            ? (containerWidth < 520 ? 128 : 152)
            : (containerWidth < 520 ? 200 : 236)
        let count = max(2, Int((available + 14) / (targetMin + 14)))
        return Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: count)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !viewModel.searchHistory.isEmpty {
                    CinemaSearchHistoryStrip(viewModel: viewModel, palette: palette)
                }

                HStack(spacing: 10) {
                    Text("搜索「\(viewModel.activeSearchQuery)」")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                    if viewModel.isSearchingServer {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                    Text("\(viewModel.searchCatalog.series.count) 部 · \(viewModel.searchCatalog.totalVideos) 视频")
                        .font(.system(size: 12))
                        .foregroundColor(palette.secondaryText)
                        .fixedSize()
                }

                if viewModel.searchCatalog.series.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 32))
                            .foregroundColor(palette.tertiaryText)
                        Text(viewModel.isSearchingServer ? "正在从 Telegram 搜索并聚合剧集…" : "没有找到匹配的视频")
                            .font(.system(size: 14))
                            .foregroundColor(palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 80)
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 18) {
                        ForEach(viewModel.searchCatalog.series) { series in
                            CinemaSeriesCard(
                                viewModel: viewModel,
                                series: series,
                                aspect: viewModel.posterAspect,
                                palette: palette
                            )
                        }
                    }

                    if viewModel.serverSearchHasMore {
                        HStack {
                            Spacer()
                            Button(action: { viewModel.loadMoreSearchResults() }) {
                                HStack(spacing: 8) {
                                    if viewModel.isSearchingServer {
                                        ProgressView().controlSize(.small)
                                    }
                                    Text("加载更多搜索结果")
                                        .font(.system(size: 13, weight: .medium))
                                }
                                .foregroundColor(palette.primaryText)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(palette.subtleFill)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.isSearchingServer)
                            Spacer()
                        }
                        .padding(.top, 6)
                    }
                }
            }
            .padding(.horizontal, containerWidth < 520 ? 14 : 20)
            .padding(.vertical, 16)
            .frame(width: containerWidth, alignment: .topLeading)
        }
    }
}

private struct CinemaSearchHistoryStrip: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let palette: CinemaPalette

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "clock")
                .font(.system(size: 11))
                .foregroundColor(palette.tertiaryText)
            Text("最近搜索")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(palette.secondaryText)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(viewModel.searchHistory, id: \.self) { query in
                        HStack(spacing: 4) {
                            Button(action: { viewModel.applySearchHistory(query) }) {
                                Text(query)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(palette.primaryText)
                            }
                            .buttonStyle(.plain)
                            Button(action: { viewModel.removeSearchHistory(query) }) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundColor(palette.tertiaryText)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(palette.subtleFill)
                        .clipShape(Capsule())
                    }
                }
            }
            Button("清空") {
                viewModel.clearSearchHistory()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundColor(palette.tertiaryText)
        }
    }
}

private struct CinemaWatchHistoryCard: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let entry: CinemaWatchHistoryEntry
    let palette: CinemaPalette
    @State private var hovered = false

    var body: some View {
        Button(action: { viewModel.playHistoryEntry(entry) }) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .frame(width: 224, height: 126)
                    .overlay(
                        CinemaArtworkImage(
                            remoteImage: viewModel.metadataMap[entry.seriesKey]?.backdropURL.flatMap { viewModel.remoteImages[$0] }
                                ?? viewModel.metadataMap[entry.seriesKey]?.posterURL.flatMap { viewModel.remoteImages[$0] },
                            fallbackThumb: viewModel.videoThumbnails[entry.recordUniqueKey],
                            title: entry.seriesTitle,
                            palette: palette
                        )
                    )
                    .overlay(
                        LinearGradient(
                            colors: [.clear, Color.black.opacity(0.78)],
                            startPoint: .center,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Group {
                            if hovered {
                                ZStack {
                                    Color.black.opacity(0.28)
                                    Image(systemName: "play.circle.fill")
                                        .font(.system(size: 36))
                                        .foregroundColor(.white)
                                }
                            }
                        }
                    )
                    .overlay(
                        VStack(alignment: .leading, spacing: 5) {
                            Spacer()
                            HStack {
                                Text(entry.episodeLabel)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.68))
                                    .clipShape(Capsule())
                                Spacer()
                                if entry.position > 5 {
                                    Text(CinemaFormatting.duration(entry.position))
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundColor(.white.opacity(0.9))
                                } else if entry.duration > 0 {
                                    Text(CinemaFormatting.duration(entry.duration))
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundColor(.white.opacity(0.85))
                                }
                            }
                            if entry.progress > 0.01 {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.25))
                                        Capsule().fill(palette.accent)
                                            .frame(width: max(5, geo.size.width * entry.progress))
                                    }
                                }
                                .frame(height: 3)
                            }
                        }
                        .padding(9)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(hovered ? palette.accent.opacity(0.75) : palette.border, lineWidth: 1)
                    )

                Text(entry.seriesTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1)
            }
            .frame(width: 224)
            .scaleEffect(hovered ? 1.02 : 1.0)
            .animation(.easeOut(duration: 0.15), value: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .contextMenu {
            Button("继续播放") { viewModel.playHistoryEntry(entry) }
            Button("在聊天中定位") { viewModel.locateHistoryEntryInChat(entry) }
            Divider()
            Button("从历史记录移除") { viewModel.removeWatchHistoryEntry(entry) }
        }
    }
}

private struct CinemaHistoryView: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let palette: CinemaPalette
    let containerWidth: CGFloat

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !viewModel.searchHistory.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("搜索历史")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(palette.primaryText)
                            Spacer()
                            Button("清空搜索历史") {
                                viewModel.clearSearchHistory()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                        }
                        CinemaSearchHistoryStrip(viewModel: viewModel, palette: palette)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("观看历史（共 \(viewModel.watchHistory.count) 条）")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(palette.primaryText)
                        Spacer()
                        if !viewModel.watchHistory.isEmpty {
                            Button("清空观看历史") {
                                viewModel.clearWatchHistory()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundColor(.red.opacity(0.85))
                        }
                    }

                    if viewModel.watchHistory.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 34))
                                .foregroundColor(palette.tertiaryText)
                            Text("还没有播放记录，点击任意剧集开始观看后会记录在这里")
                                .font(.system(size: 13.5))
                                .foregroundColor(palette.secondaryText)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 70)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(viewModel.watchHistory) { entry in
                                CinemaHistoryListRow(viewModel: viewModel, entry: entry, palette: palette)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, containerWidth < 560 ? 14 : 22)
            .padding(.vertical, 18)
            .frame(width: containerWidth, alignment: .topLeading)
        }
    }
}

private struct CinemaHistoryListRow: View {
    @ObservedObject var viewModel: CinemaChannelViewModel
    let entry: CinemaWatchHistoryEntry
    let palette: CinemaPalette
    @State private var hovered = false

    private static let timeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    var body: some View {
        HStack(spacing: 14) {
            Button(action: { viewModel.playHistoryEntry(entry) }) {
                Color.clear
                    .frame(width: 144, height: 82)
                    .overlay(
                        CinemaArtworkImage(
                            remoteImage: viewModel.metadataMap[entry.seriesKey]?.backdropURL.flatMap { viewModel.remoteImages[$0] }
                                ?? viewModel.metadataMap[entry.seriesKey]?.posterURL.flatMap { viewModel.remoteImages[$0] },
                            fallbackThumb: viewModel.videoThumbnails[entry.recordUniqueKey],
                            title: entry.seriesTitle,
                            palette: palette
                        )
                    )
                    .overlay(
                        Group {
                            if hovered {
                                ZStack {
                                    Color.black.opacity(0.32)
                                    Image(systemName: "play.circle.fill")
                                        .font(.system(size: 28))
                                        .foregroundColor(.white)
                                }
                            }
                        }
                    )
                    .overlay(
                        VStack {
                            Spacer()
                            if entry.progress > 0.01 {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Rectangle().fill(Color.white.opacity(0.22))
                                        Rectangle().fill(palette.accent)
                                            .frame(width: geo.size.width * entry.progress)
                                    }
                                }
                                .frame(height: 3)
                            }
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 5) {
                Text(entry.seriesTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(palette.primaryText)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(entry.episodeLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(palette.accent.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    if entry.position > 5 && entry.duration > 0 {
                        Text("已看 \(CinemaFormatting.duration(entry.position)) / \(CinemaFormatting.duration(entry.duration))")
                            .font(.system(size: 11.5))
                            .foregroundColor(palette.secondaryText)
                    } else if entry.duration > 0 {
                        Text("时长 \(CinemaFormatting.duration(entry.duration))")
                            .font(.system(size: 11.5))
                            .foregroundColor(palette.secondaryText)
                    }
                    Text("· \(Self.timeFormatter.localizedString(for: entry.watchedAt, relativeTo: Date()))")
                        .font(.system(size: 11.5))
                        .foregroundColor(palette.tertiaryText)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { viewModel.playHistoryEntry(entry) }

            Spacer()

            HStack(spacing: 8) {
                Button(action: { viewModel.locateHistoryEntryInChat(entry) }) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 12.5))
                        .foregroundColor(palette.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(palette.subtleFill)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help("在聊天记录中定位")

                Button(action: { viewModel.removeWatchHistoryEntry(entry) }) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundColor(palette.tertiaryText)
                        .frame(width: 28, height: 28)
                        .background(palette.subtleFill)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help("删除此条历史")
            }
        }
        .padding(10)
        .background(hovered ? palette.cardSurface : palette.cardSurface.opacity(viewModel.isDarkTheme ? 0.62 : 0.85))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(hovered ? palette.accent.opacity(0.45) : palette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onHover { hovered = $0 }
    }
}

private struct CinemaArtworkImage: View {
    let remoteImage: NSImage?
    let fallbackThumb: NSImage?
    let title: String
    let palette: CinemaPalette

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image = remoteImage ?? fallbackThumb {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    LinearGradient(
                        colors: [
                            palette.accent.opacity(0.32),
                            palette.cardSurface
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    VStack(spacing: 6) {
                        Image(systemName: "film")
                            .font(.system(size: 24))
                            .foregroundColor(palette.tertiaryText)
                        Text(title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(palette.secondaryText)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 10)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
    }
}
