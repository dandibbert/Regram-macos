import Foundation

public enum CinemaPosterAspect: String, Codable, CaseIterable, Sendable {
    case poster
    case landscape
}

public enum CinemaSortOrder: String, Codable, CaseIterable, Sendable {
    case latest
    case title
    case episodeCount
}

public enum CinemaFilterKind: String, Codable, CaseIterable, Sendable {
    case all
    case series
    case movies
    case unwatched
    case cached
}

public struct CinemaPreferences: Codable, Equatable, Sendable {
    public var cinemaChannelKeys: Set<String>
    public var scrapingEnabled: Bool
    public var tmdbAPIKey: String
    public var posterAspect: CinemaPosterAspect
    public var autoPlayNextEpisode: Bool
    public var sortOrder: CinemaSortOrder
    public var customQueryOverrides: [String: String]

    public init(
        cinemaChannelKeys: Set<String> = [],
        scrapingEnabled: Bool = true,
        tmdbAPIKey: String = "",
        posterAspect: CinemaPosterAspect = .poster,
        autoPlayNextEpisode: Bool = true,
        sortOrder: CinemaSortOrder = .latest,
        customQueryOverrides: [String: String] = [:]
    ) {
        self.cinemaChannelKeys = cinemaChannelKeys
        self.scrapingEnabled = scrapingEnabled
        self.tmdbAPIKey = tmdbAPIKey
        self.posterAspect = posterAspect
        self.autoPlayNextEpisode = autoPlayNextEpisode
        self.sortOrder = sortOrder
        self.customQueryOverrides = customQueryOverrides
    }

    public static func channelKey(accountId: Int64, peerId: Int64) -> String {
        return "\(accountId):\(peerId)"
    }
}

public final class CinemaPreferencesStore {
    public static let shared = CinemaPreferencesStore()
    public static let didChange = Notification.Name("RegramCinemaPreferencesDidChange")
    public static let storageKey = "RegramCinema.preferences.v1"

    private let defaults: UserDefaults
    private let key: String
    private let lock = NSLock()
    private var cached: CinemaPreferences

    public init(defaults: UserDefaults = .standard, key: String = CinemaPreferencesStore.storageKey) {
        self.defaults = defaults
        self.key = key
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(CinemaPreferences.self, from: data) {
            self.cached = decoded
        } else {
            self.cached = CinemaPreferences()
        }
    }

    public var preferences: CinemaPreferences {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    public func update(_ transform: (inout CinemaPreferences) -> Void) {
        lock.lock()
        var next = cached
        transform(&next)
        let changed = next != cached
        cached = next
        if changed, let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: key)
        }
        lock.unlock()
        if changed {
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }

    public func isCinemaChannel(accountId: Int64, peerId: Int64) -> Bool {
        let key = CinemaPreferences.channelKey(accountId: accountId, peerId: peerId)
        return preferences.cinemaChannelKeys.contains(key)
    }

    @discardableResult
    public func toggleCinemaChannel(accountId: Int64, peerId: Int64) -> Bool {
        let key = CinemaPreferences.channelKey(accountId: accountId, peerId: peerId)
        var enabled = false
        update { prefs in
            if prefs.cinemaChannelKeys.contains(key) {
                prefs.cinemaChannelKeys.remove(key)
                enabled = false
            } else {
                prefs.cinemaChannelKeys.insert(key)
                enabled = true
            }
        }
        return enabled
    }

    public func setCinemaChannel(_ enabled: Bool, accountId: Int64, peerId: Int64) {
        let key = CinemaPreferences.channelKey(accountId: accountId, peerId: peerId)
        update { prefs in
            if enabled {
                prefs.cinemaChannelKeys.insert(key)
            } else {
                prefs.cinemaChannelKeys.remove(key)
            }
        }
    }

    public func setCustomQuery(_ query: String?, for seriesKey: String) {
        update { prefs in
            let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                prefs.customQueryOverrides.removeValue(forKey: seriesKey)
            } else {
                prefs.customQueryOverrides[seriesKey] = trimmed
            }
        }
    }
}
