import XCTest
@testable import CinemaCore

final class CinemaCoreTests: XCTestCase {
    func testParsesUserScreenshotFansubFormat() {
        let caption3 = "晚街与灯 | Re:Zero kara Hajimeru Isekai Seikatsu Re：从零开始的异世界生活 第四季丧失篇合集 - 03 [WebRip 1080P AVC AAC 合集版 简日双语内嵌]"
        let caption5 = "晚街与灯 | Re:Zero kara Hajimeru Isekai Seikatsu Re：从零开始的异世界生活 第四季丧失篇合集 - 05 [WebRip 1080P AVC AAC 合集版 简日双语内嵌]"

        let parsed3 = CinemaTitleParser.parse(caption: caption3, fileName: nil)
        let parsed5 = CinemaTitleParser.parse(caption: caption5, fileName: nil)

        XCTAssertEqual(parsed3.releaseGroup, "晚街与灯")
        XCTAssertEqual(parsed3.displayTitle, "Re：从零开始的异世界生活")
        XCTAssertEqual(parsed3.originalTitle, "Re:Zero kara Hajimeru Isekai Seikatsu")
        XCTAssertEqual(parsed3.season, 4)
        XCTAssertEqual(parsed3.arcTitle, "丧失篇")
        XCTAssertEqual(parsed3.episodeNumber, 3)
        XCTAssertEqual(parsed3.episodeLabel, "第 03 集")
        XCTAssertEqual(parsed3.resolution, "1080P")
        XCTAssertTrue(parsed3.technicalTags.contains("WebRip"))
        XCTAssertTrue(parsed3.technicalTags.contains("AVC"))
        XCTAssertTrue(parsed3.technicalTags.contains("简日双语"))

        XCTAssertEqual(parsed5.episodeNumber, 5)
        XCTAssertEqual(parsed3.seriesKey, parsed5.seriesKey)
    }

    func testMergesDifferentFansubGroupsIntoMultiVersionEpisode() {
        let r1 = CinemaVideoRecord(
            messageId: 101,
            peerId: 1,
            date: 1000,
            caption: "晚街与灯 | Re:Zero kara Hajimeru Isekai Seikatsu Re：从零开始的异世界生活 第四季丧失篇合集 - 03 [WebRip 1080P AVC AAC 合集版 简日双语内嵌]",
            duration: 1420,
            fileSize: 381_800_000
        )
        let r2 = CinemaVideoRecord(
            messageId: 102,
            peerId: 1,
            date: 1010,
            caption: "[ANi] Re：从零开始的异世界生活 第四季 - 03 [4K][WEB-DL][简日双语]",
            duration: 1420,
            fileSize: 980_000_000
        )
        let r3 = CinemaVideoRecord(
            messageId: 103,
            peerId: 1,
            date: 1020,
            caption: "晚街与灯 | Re:Zero kara Hajimeru Isekai Seikatsu Re：从零开始的异世界生活 第四季丧失篇合集 - 05 [WebRip 1080P AVC AAC 合集版 简日双语内嵌]",
            duration: 1420,
            fileSize: 404_200_000
        )
        let r4 = CinemaVideoRecord(
            messageId: 104,
            peerId: 1,
            date: 1030,
            caption: "晚街与灯 | Re:Zero kara Hajimeru Isekai Seikatsu Re：从零开始的异世界生活 第四季丧失篇合集 - 01 [WebRip 1080P AVC AAC 合集版 简日双语内嵌]",
            duration: 1420,
            fileSize: 390_000_000,
            playbackPosition: 540
        )

        let catalog = CinemaCatalogBuilder.buildCatalog(from: [r3, r1, r2, r4])
        XCTAssertEqual(catalog.series.count, 1)
        let series = catalog.series[0]
        XCTAssertEqual(series.episodes.map(\.episodeNumber), [1, 3, 5])
        XCTAssertEqual(series.episodes[1].versions.count, 2)
        XCTAssertEqual(series.episodes[1].primaryVersion.resolution, "4K")
        XCTAssertEqual(catalog.continueWatching.count, 1)
        XCTAssertEqual(catalog.continueWatching[0].episode.episodeNumber, 1)
    }

    func testParsesWesternSeriesAndMoviesAndBracketEpisodes() {
        let tv = CinemaTitleParser.parse(caption: "", fileName: "Breaking.Bad.S05E14.2160p.WEB-DL.HDR.HEVC.mkv")
        XCTAssertEqual(tv.displayTitle, "Breaking Bad")
        XCTAssertEqual(tv.season, 5)
        XCTAssertEqual(tv.episodeNumber, 14)
        XCTAssertEqual(tv.resolution, "4K")
        XCTAssertTrue(tv.technicalTags.contains("HDR"))

        let anime = CinemaTitleParser.parse(caption: "【喵萌奶茶屋】★04月新番★[夜晚的水母不会游泳 / Yoru no Kurage wa Oyogenai][04][1080p][简日双语]", fileName: nil)
        XCTAssertEqual(anime.releaseGroup, "喵萌奶茶屋")
        XCTAssertEqual(anime.episodeNumber, 4)
        XCTAssertEqual(anime.resolution, "1080P")

        let movie = CinemaTitleParser.parse(caption: "沙丘2 (2024) 4K HDR 杜比视界 #科幻", fileName: nil)
        XCTAssertEqual(movie.displayTitle, "沙丘2")
        XCTAssertEqual(movie.year, 2024)
        XCTAssertEqual(movie.resolution, "4K")
        XCTAssertEqual(movie.hashtags, ["科幻"])
        XCTAssertNil(movie.episodeNumber)

        let singleRomaji = CinemaTitleParser.parse(caption: "[ANi] Horemajo 你好，身為魔女的我，被心上人委託製作迷情藥 - 04 [1080P]", fileName: nil)
        XCTAssertEqual(singleRomaji.displayTitle, "你好，身為魔女的我，被心上人委託製作迷情藥")
        XCTAssertEqual(singleRomaji.originalTitle, "Horemajo")
        XCTAssertEqual(singleRomaji.episodeNumber, 4)

        let simplified = CinemaTitleParser.parse(caption: "[Dynamis One] 转生哥布林有问题吗？ - 08 [1080P]", fileName: nil)
        let traditional = CinemaTitleParser.parse(caption: "[ANi] 轉生哥布林有問題嗎？ - 08 [1080P]", fileName: nil)
        XCTAssertEqual(simplified.seriesKey, traditional.seriesKey)

        let pipeEp = CinemaTitleParser.parse(caption: "XKsub | Jujutsu Kaisen 咒术回战 #jtkaise | 25 | CHS_JAP | 1080P | WEBrip | MP4", fileName: nil)
        XCTAssertEqual(pipeEp.releaseGroup, "XKsub")
        XCTAssertEqual(pipeEp.displayTitle, "咒术回战")
        XCTAssertEqual(pipeEp.originalTitle, "Jujutsu Kaisen")
        XCTAssertEqual(pipeEp.episodeNumber, 25)
        XCTAssertEqual(pipeEp.episodeLabel, "第 25 集")
        XCTAssertEqual(pipeEp.resolution, "1080P")
        XCTAssertTrue(pipeEp.technicalTags.contains("简日双语"))

        let pipeMovie = CinemaTitleParser.parse(caption: "CoolComic404 | Jujutsu Kaisen 咒术回战 #jtkaise 0 | Movie | 1080P | BDRip | CHS", fileName: nil)
        XCTAssertEqual(pipeMovie.releaseGroup, "CoolComic404")
        XCTAssertEqual(pipeMovie.displayTitle, "咒术回战 0")
        XCTAssertEqual(pipeMovie.episodeLabel, "剧场版")
        XCTAssertNotEqual(pipeMovie.seriesKey, pipeEp.seriesKey)
    }

    func testMergesDifferentParsedKeysSharingSameScrapedExternalId() {
        let r1 = CinemaVideoRecord(messageId: 201, peerId: 1, date: 100, caption: "[A] Alias One - 01 [1080P]")
        let r2 = CinemaVideoRecord(messageId: 202, peerId: 1, date: 110, caption: "[B] 别名二 - 02 [1080P]")
        let k1 = CinemaTitleParser.parse(caption: r1.caption, fileName: nil).seriesKey
        let k2 = CinemaTitleParser.parse(caption: r2.caption, fileName: nil).seriesKey
        XCTAssertNotEqual(k1, k2)
        let meta = CinemaMetadata(queryKey: k1, source: .bangumi, externalId: "bgm:999999", title: "统一标题", totalEpisodes: 2)
        let catalogA = CinemaCatalogBuilder.buildCatalog(from: [r1, r2], metadataMap: [k1: meta, k2: meta])
        let catalogB = CinemaCatalogBuilder.buildCatalog(from: [r2, r1], metadataMap: [k1: meta, k2: meta])
        XCTAssertEqual(catalogA.series.count, 1)
        XCTAssertEqual(catalogA.series[0].seriesKey, catalogB.series[0].seriesKey)
        XCTAssertTrue(catalogA.series[0].sourceSeriesKeys.contains(k1))
        XCTAssertTrue(catalogA.series[0].sourceSeriesKeys.contains(k2))
        XCTAssertEqual(catalogA.series[0].episodes.map(\.episodeNumber), [1, 2])
        XCTAssertEqual(catalogA.series[0].episodeCountBadge, "全 2 集")

        let overflowMeta = CinemaMetadata(queryKey: k1, source: .bangumi, externalId: "bgm:888888", title: "测试", totalEpisodes: 1)
        let overflowCatalog = CinemaCatalogBuilder.buildCatalog(from: [r1, r2], metadataMap: [k1: overflowMeta, k2: overflowMeta])
        XCTAssertEqual(overflowCatalog.series[0].episodeCountBadge, "共 2 集")
    }

    func testBangumiScraperRejectsIrrelevantFuzzyResult() async {
        final class GarbageHTTP: CinemaHTTPClient, @unchecked Sendable {
            func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                let url = request.url!
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let json = """
                {
                  "data": [
                    {
                      "id": 197401,
                      "type": 2,
                      "name": "ジャックと豆の木",
                      "name_cn": "杰克与豌豆",
                      "date": "1974-07-20",
                      "eps": 1,
                      "score": 3.0
                    }
                  ]
                }
                """
                return (Data(json.utf8), response)
            }
        }
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("CinemaRejectCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let scraper = CinemaMetadataScraper(http: GarbageHTTP(), cache: CinemaMetadataCache(directory: tempDir))
        let record = CinemaVideoRecord(messageId: 1, peerId: 1, date: 100, caption: "咒术回战 - 05 [1080P]")
        let series = CinemaCatalogBuilder.buildCatalog(from: [record]).series[0]
        let meta = await scraper.metadata(for: series)
        XCTAssertNil(meta)
    }

    func testSearchCatalogGroupsScatteredResults() {
        let records = [
            CinemaVideoRecord(messageId: 10, peerId: 1, date: 300, caption: "晚街与灯 | Re:Zero kara Hajimeru Isekai Seikatsu Re：从零开始的异世界生活 第四季丧失篇合集 - 05 [1080P]"),
            CinemaVideoRecord(messageId: 11, peerId: 1, date: 200, caption: "[ANi] 葬送的芙莉莲 - 01 [1080P]"),
            CinemaVideoRecord(messageId: 12, peerId: 1, date: 100, caption: "晚街与灯 | Re:Zero kara Hajimeru Isekai Seikatsu Re：从零开始的异世界生活 第四季丧失篇合集 - 02 [1080P]")
        ]

        let result = CinemaCatalogBuilder.buildSearchCatalog(from: records, query: "从零开始")
        XCTAssertEqual(result.totalVideos, 2)
        XCTAssertEqual(result.series.count, 1)
        XCTAssertEqual(result.series[0].episodes.map(\.episodeNumber), [2, 5])
    }

    func testPreferencesStorePersistsCinemaChannels() {
        let suiteName = "CinemaCoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CinemaPreferencesStore(defaults: defaults, key: "test.prefs")
        XCTAssertFalse(store.isCinemaChannel(accountId: 1, peerId: 42))
        XCTAssertTrue(store.toggleCinemaChannel(accountId: 1, peerId: 42))
        XCTAssertTrue(store.isCinemaChannel(accountId: 1, peerId: 42))

        let reloaded = CinemaPreferencesStore(defaults: defaults, key: "test.prefs")
        XCTAssertTrue(reloaded.isCinemaChannel(accountId: 1, peerId: 42))
        XCTAssertFalse(reloaded.isCinemaChannel(accountId: 2, peerId: 42))

        reloaded.addSearchHistory("咒术回战")
        reloaded.addSearchHistory("从零开始")
        reloaded.addSearchHistory("咒术回战")
        XCTAssertEqual(reloaded.preferences.searchHistory, ["咒术回战", "从零开始"])

        reloaded.recordWatchHistory(CinemaWatchHistoryEntry(
            accountId: 1,
            peerId: 42,
            messageId: 100,
            seriesKey: "jjk",
            seriesTitle: "咒术回战",
            episodeLabel: "第 25 集",
            duration: 1435,
            position: 320
        ))
        let historyReloaded = CinemaPreferencesStore(defaults: defaults, key: "test.prefs")
        XCTAssertEqual(historyReloaded.watchHistory(accountId: 1, peerId: 42).count, 1)
        XCTAssertEqual(historyReloaded.watchHistory(accountId: 1, peerId: 42)[0].episodeLabel, "第 25 集")
    }

    func testBangumiScraperDecodesSubjectAndEpisodesAndCaches() async {
        final class MockHTTP: CinemaHTTPClient, @unchecked Sendable {
            var calls = 0
            func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                calls += 1
                let url = request.url!
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                if url.path.contains("/search/subjects") {
                    let json = """
                    {
                      "data": [
                        {
                          "id": 500001,
                          "type": 2,
                          "name": "Re:ゼロから始める異世界生活 4th season",
                          "name_cn": "Re：从零开始的异世界生活 第四季",
                          "summary": "菜月昴的新旅程。",
                          "date": "2026-04-01",
                          "eps": 16,
                          "score": 8.6,
                          "images": { "large": "https://lain.bgm.tv/pic/cover/l/test.jpg" },
                          "tags": [{ "name": "奇幻" }, { "name": "异世界" }]
                        }
                      ]
                    }
                    """
                    return (Data(json.utf8), response)
                }
                let epJson = """
                {
                  "data": [
                    { "id": 1, "ep": 3, "sort": 3, "name": "Ep 3", "name_cn": "暗夜微光", "airdate": "2026-04-15", "duration": "23:40" }
                  ]
                }
                """
                return (Data(epJson.utf8), response)
            }
        }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("CinemaTestCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockHTTP()
        let scraper = CinemaMetadataScraper(http: mock, cache: CinemaMetadataCache(directory: tempDir))
        let record = CinemaVideoRecord(
            messageId: 1,
            peerId: 1,
            date: 100,
            caption: "晚街与灯 | Re:Zero kara Hajimeru Isekai Seikatsu Re：从零开始的异世界生活 第四季丧失篇合集 - 03 [WebRip 1080P]"
        )
        let series = CinemaCatalogBuilder.buildCatalog(from: [record]).series[0]

        let meta1 = await scraper.metadata(for: series)
        XCTAssertEqual(meta1?.title, "Re：从零开始的异世界生活 第四季")
        XCTAssertEqual(meta1?.rating, 8.6)
        XCTAssertEqual(meta1?.episodeInfo(for: 3)?.title, "暗夜微光")
        XCTAssertEqual(mock.calls, 2)

        let meta2 = await scraper.metadata(for: series)
        XCTAssertEqual(meta2?.externalId, "bgm:500001")
        XCTAssertEqual(mock.calls, 2)
    }
}
