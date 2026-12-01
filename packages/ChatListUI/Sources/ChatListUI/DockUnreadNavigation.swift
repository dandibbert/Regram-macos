import Postbox
import TelegramCore

struct DockUnreadNavigator {
    private(set) var originFolderId: Int32?
    private(set) var lastFolderId: Int32?
    private(set) var lastPeerId: PeerId?

    mutating func reset() {
        originFolderId = nil
        lastFolderId = nil
        lastPeerId = nil
    }

    mutating func orderedFolders(from available: [ChatListFilter], current: ChatListFilter) -> [ChatListFilter] {
        guard !available.isEmpty else {
            return []
        }
        let currentId = current.id
        if lastFolderId != currentId || originFolderId.map({ origin in !available.contains(where: { $0.id == origin }) }) == true {
            originFolderId = available.contains(where: { $0.id == currentId }) ? currentId : available[0].id
            lastPeerId = nil
        }
        let start = available.firstIndex(where: { $0.id == originFolderId }) ?? 0
        return Array(available[start...]) + Array(available[..<start])
    }

    func nextDestination(folders: [ChatListFilter], lists: [[ChatListIndex]]) -> (folder: ChatListFilter, index: ChatListIndex)? {
        var seen = Set<PeerId>()
        var destinations: [(folder: ChatListFilter, index: ChatListIndex)] = []
        for (folder, indices) in zip(folders, lists) {
            for index in indices where seen.insert(index.messageIndex.id.peerId).inserted {
                destinations.append((folder, index))
            }
        }
        guard !destinations.isEmpty else {
            return nil
        }
        let previous = destinations.firstIndex(where: { $0.index.messageIndex.id.peerId == lastPeerId })
        return destinations[previous.map { ($0 + 1) % destinations.count } ?? 0]
    }

    mutating func recordSelection(folderId: Int32, peerId: PeerId) {
        lastFolderId = folderId
        lastPeerId = peerId
    }

    static func visibleFilters(tabs: [ChatListFilter], current: ChatListFilter, isPremium: Bool, defaultLimit: Int) -> [ChatListFilter] {
        let all = tabs.isEmpty ? [current] : tabs
        if isPremium {
            return all
        }
        return Array(all.prefix(max(1, defaultLimit + 1)))
    }
}
