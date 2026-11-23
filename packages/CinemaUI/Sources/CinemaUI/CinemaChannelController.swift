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
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        let host = MainActor.assumeIsolated {
            NSHostingView(rootView: CinemaRootView(viewModel: viewModel))
        }
        host.translatesAutoresizingMaskIntoConstraints = false
        if #available(macOS 13.0, *) {
            host.sizingOptions = []
        }
        if #available(macOS 13.3, *) {
            host.safeAreaRegions = []
        }
        view.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.topAnchor.constraint(equalTo: view.topAnchor),
            host.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hostingView = host
        readyOnce()
    }

    public override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        view.needsLayout = true
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        MainActor.assumeIsolated {
            viewModel.syncTheme()
        }
    }
}
