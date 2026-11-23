import Cocoa
import SwiftUI
import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import CinemaCore

public final class CinemaChannelController: ViewController {
    private let viewModel: CinemaChannelViewModel
    private var hostingView: NSHostingView<CinemaRootView>?

    public init(
        context: any AccountContextProtocol,
        peerId: PeerId,
        onSwitchToChat: @escaping () -> Void,
        onLocateMessage: @escaping (MessageId) -> Void,
        onDisableCinemaMode: @escaping () -> Void
    ) {
        self.viewModel = MainActor.assumeIsolated {
            CinemaChannelViewModel(context: context, peerId: peerId)
        }
        super.init()
        self.bar = .init(height: 0)
        MainActor.assumeIsolated {
            self.viewModel.onSwitchToChat = onSwitchToChat
            self.viewModel.onLocateMessage = onLocateMessage
            self.viewModel.onDisableCinemaMode = onDisableCinemaMode
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        let host = MainActor.assumeIsolated {
            NSHostingView(rootView: CinemaRootView(viewModel: viewModel))
        }
        host.frame = view.bounds
        host.autoresizingMask = [.width, .height]
        view.addSubview(host)
        hostingView = host
        readyOnce()
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        MainActor.assumeIsolated {
            viewModel.syncTheme()
        }
    }
}
