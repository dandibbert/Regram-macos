import XCTest
import Postbox
import TelegramCore
@testable import ChatListUI

final class DockUnreadNavigationTests: XCTestCase {
    private func filter(_ id: Int32, title: String) -> ChatListFilter {
        return .filter(id: id, title: .init(text: title, entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [.contacts], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: .init(), excludePeers: [], color: nil))
    }

    private func index(peerId: Int64, timestamp: Int32, msgId: Int32 = 1) -> ChatListIndex {
        return ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(peerId)), namespace: Namespaces.Message.Cloud, id: msgId), timestamp: timestamp))
    }

    func testCyclesDeduplicatedPeersAcrossFoldersAndWraps() {
        let allChats = ChatListFilter.allChats
        let work = filter(2, title: "Work")
        let personal = filter(3, title: "Personal")
        let available = [allChats, work, personal]

        var navigator = DockUnreadNavigator()
        let ordered1 = navigator.orderedFolders(from: available, current: work)
        XCTAssertEqual(ordered1.map(\.id), [2, 3, 0])

        let p1 = index(peerId: 101, timestamp: 500)
        let p2 = index(peerId: 102, timestamp: 400)
        let p3 = index(peerId: 103, timestamp: 300)
        let lists = [[p1], [p1, p2], [p2, p3]]

        let first = navigator.nextDestination(folders: ordered1, lists: lists)
        XCTAssertEqual(first?.folder.id, 2)
        XCTAssertEqual(first?.index.messageIndex.id.peerId, p1.messageIndex.id.peerId)
        navigator.recordSelection(folderId: first!.folder.id, peerId: first!.index.messageIndex.id.peerId)

        let ordered2 = navigator.orderedFolders(from: available, current: work)
        XCTAssertEqual(ordered2.map(\.id), [2, 3, 0])
        let second = navigator.nextDestination(folders: ordered2, lists: lists)
        XCTAssertEqual(second?.folder.id, 3)
        XCTAssertEqual(second?.index.messageIndex.id.peerId, p2.messageIndex.id.peerId)
        navigator.recordSelection(folderId: second!.folder.id, peerId: second!.index.messageIndex.id.peerId)

        let ordered3 = navigator.orderedFolders(from: available, current: personal)
        XCTAssertEqual(ordered3.map(\.id), [2, 3, 0])
        let third = navigator.nextDestination(folders: ordered3, lists: lists)
        XCTAssertEqual(third?.folder.id, 0)
        XCTAssertEqual(third?.index.messageIndex.id.peerId, p3.messageIndex.id.peerId)
        navigator.recordSelection(folderId: third!.folder.id, peerId: third!.index.messageIndex.id.peerId)

        let ordered4 = navigator.orderedFolders(from: available, current: allChats)
        let wrapped = navigator.nextDestination(folders: ordered4, lists: lists)
        XCTAssertEqual(wrapped?.folder.id, 2)
        XCTAssertEqual(wrapped?.index.messageIndex.id.peerId, p1.messageIndex.id.peerId)
    }

    func testManualFolderSwitchResetsOrigin() {
        let allChats = ChatListFilter.allChats
        let work = filter(2, title: "Work")
        let available = [allChats, work]
        var navigator = DockUnreadNavigator()

        let ordered1 = navigator.orderedFolders(from: available, current: allChats)
        let p1 = index(peerId: 101, timestamp: 500)
        let target = navigator.nextDestination(folders: ordered1, lists: [[p1], []])!
        navigator.recordSelection(folderId: target.folder.id, peerId: target.index.messageIndex.id.peerId)

        let ordered2 = navigator.orderedFolders(from: available, current: work)
        XCTAssertEqual(ordered2.map(\.id), [2, 0])
        XCTAssertNil(navigator.lastPeerId)
        XCTAssertEqual(navigator.originFolderId, 2)
    }

    func testVisibleFiltersRespectAllChatsFallbackAndNonPremiumCap() {
        let allChats = ChatListFilter.allChats
        let folders = (1...12).map { filter(Int32($0), title: "F\($0)") }

        let fallback = DockUnreadNavigator.visibleFilters(tabs: [], current: allChats, isPremium: false, defaultLimit: 10)
        XCTAssertEqual(fallback.map(\.id), [0])

        let capped = DockUnreadNavigator.visibleFilters(tabs: [allChats] + folders, current: allChats, isPremium: false, defaultLimit: 10)
        XCTAssertEqual(capped.count, 11)

        let uncapped = DockUnreadNavigator.visibleFilters(tabs: [allChats] + folders, current: allChats, isPremium: true, defaultLimit: 10)
        XCTAssertEqual(uncapped.count, 13)
    }
}
