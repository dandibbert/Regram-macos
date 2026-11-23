import Foundation
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext

public struct CinemaUIHooks {
    public static var shared = CinemaUIHooks()
    public static let playbackCompletedNotification = Notification.Name("RegramCinemaPlaybackCompleted")

    public var showVideoMessage: (any AccountContextProtocol, Message, PeerId) -> Void = { _, _, _ in }
    public var openPlayerSettings: (Window) -> Void = { _ in }

    public init() {}
}
