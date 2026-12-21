import UIKit

final class MainContainerViewController: UIViewController {
    private enum NavChrome {
        case bottom
        case rail
        case sidebar

        static let compactMaxWidth: CGFloat = 600
        static let railMaxWidth: CGFloat = 840

        static func make(width: CGFloat, height: CGFloat) -> NavChrome {
            if width < compactMaxWidth { return .bottom }
            if width < railMaxWidth || height < 480 { return .rail }
            return .sidebar
        }
    }

    private let items: [NavItem] = [
        NavItem(titleKey: "nav.frames", symbolName: "photo.on.rectangle"),
        NavItem(titleKey: "nav.library", symbolName: "photo.stack"),
        NavItem(titleKey: "nav.sources", symbolName: "externaldrive"),
        NavItem(titleKey: "nav.settings", symbolName: "gearshape")
    ]

    private let contentView = UIView()
    private let usableArea = UILayoutGuide()
    private var usableEdges: [NSLayoutConstraint] = []
    private let environment: AppEnvironment
    private var currentChrome: NavChrome?
    private var bookNavigation: CGRect?
    private var installedBookNavigation: CGRect?
    private var chromeView: (any NavChromeBar)?
    private var contentEdgeConstraints: [NSLayoutConstraint] = []
    private var sectionCache: [Int: UIViewController] = [:]
    private var currentChild: UIViewController?
    private var selectedIndex = 0
    private lazy var sourcesSectionIndex = items.firstIndex { $0.titleKey == "nav.sources" } ?? 0
    private lazy var librarySectionIndex = items.firstIndex { $0.titleKey == "nav.library" } ?? 0
    private lazy var framesSectionIndex = items.firstIndex { $0.titleKey == "nav.frames" } ?? 0
    private lazy var settingsSectionIndex = items.firstIndex { $0.titleKey == "nav.settings" } ?? 0

    init(environment: AppEnvironment) {
        self.environment = environment
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    var autoPlayFrameID: String?
    var autoOpenSettingsFrameID: String?
    var initialSectionTitleKey: String?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let frameID = autoOpenSettingsFrameID {
            autoOpenSettingsFrameID = nil
            let settings = PlaybackSettingsViewController(environment: environment, frameID: frameID)
            settings.modalPresentationStyle = .fullScreen
            present(settings, animated: false)
            return
        }
        guard let frameID = autoPlayFrameID else { return }
        autoPlayFrameID = nil
        let player = PlayerViewController(environment: environment, frameID: frameID)
        player.modalPresentationStyle = .fullScreen
        present(player, animated: false)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeColor.canvas
        contentView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentView)
        view.addLayoutGuide(usableArea)
        usableEdges = [
            usableArea.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            usableArea.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            usableArea.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            usableArea.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ]
        NSLayoutConstraint.activate(usableEdges + [
            contentView.topAnchor.constraint(equalTo: usableArea.topAnchor),
            contentView.trailingAnchor.constraint(equalTo: usableArea.trailingAnchor)
        ])
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleForegroundSync),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLanguageChanged),
            name: L10n.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(self, selector: #selector(handleBackgroundAI), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleLowMemoryAI), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        Task { await environment.aiFrames.processPending() }
        let initialIndex = initialSectionTitleKey.flatMap { key in
            items.firstIndex { $0.titleKey == key }
        } ?? selectedIndex
        selectSection(initialIndex)
    }

    @objc private func handleLowMemoryAI() {
        Task { await environment.aiFrames.pauseForLowMemory() }
    }

    @objc private func handleBackgroundAI() {
        Task { await environment.aiFrames.pauseForBackground() }
    }

    @objc private func handleForegroundSync() {
        Task { await environment.aiFrames.processPending() }
        guard presentedViewController == nil else {
            Task { await environment.remoteMedia.references.refreshAll() }
            return
        }
        Task {
            await environment.autoSyncWebDavSources()
        }
    }

    @objc private func handleLanguageChanged() {
        guard let window = view.window else { return }
        let next = MainContainerViewController(environment: environment)
        next.initialSectionTitleKey = items.indices.contains(selectedIndex)
            ? items[selectedIndex].titleKey
            : nil
        RootTransition.setRoot(next, in: window)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = updateUsableArea()
        let chrome: NavChrome = bookNavigation != nil ? .sidebar : (traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            ? .bottom
            : NavChrome.make(width: width, height: usableArea.layoutFrame.height))
        guard chrome != currentChrome || installedBookNavigation != bookNavigation else { return }
        currentChrome = chrome
        installedBookNavigation = bookNavigation
        installChrome(chrome)
    }

    private func updateUsableArea() -> CGFloat {
        let safe = view.safeAreaLayoutGuide.layoutFrame
        var pane = safe
        bookNavigation = nil
        if #available(iOS 27.1, *) {
            for region in view.reservedRegions(kind: .division) where region.isActive {
                let fold = region.frame
                if fold.height >= safe.height * 0.5, fold.minX > safe.minX, fold.maxX < safe.maxX {
                    let leading = fold.minX - safe.minX
                    let trailing = safe.maxX - fold.maxX
                    if leading >= 280, trailing >= 280, safe.height >= 480, !traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
                        bookNavigation = CGRect(x: leading, y: 0, width: fold.width, height: safe.height)
                    } else {
                        pane = leading >= trailing
                            ? CGRect(x: safe.minX, y: safe.minY, width: leading, height: safe.height)
                            : CGRect(x: fold.maxX, y: safe.minY, width: trailing, height: safe.height)
                    }
                    break
                }
                if fold.width >= safe.width * 0.5, fold.minY > safe.minY, fold.maxY < safe.maxY {
                    let upper = fold.minY - safe.minY
                    let lower = safe.maxY - fold.maxY
                    pane = upper >= lower
                        ? CGRect(x: safe.minX, y: safe.minY, width: safe.width, height: upper)
                        : CGRect(x: safe.minX, y: fold.maxY, width: safe.width, height: lower)
                    break
                }
            }
        }
        let offsets = [pane.minX - safe.minX, pane.minY - safe.minY, pane.maxX - safe.maxX, pane.maxY - safe.maxY]
        for (index, constraint) in usableEdges.enumerated() where constraint.constant != offsets[index] {
            constraint.constant = offsets[index]
        }
        return pane.width
    }

    private func installChrome(_ chrome: NavChrome) {
        chromeView?.removeFromSuperview()
        let bar = makeChromeBar(for: chrome)
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.onSelect = { [weak self] index in
            self?.selectSection(index)
        }
        view.addSubview(bar)
        var edges: [NSLayoutConstraint]
        switch chrome {
        case .bottom:
            edges = [
                bar.leadingAnchor.constraint(equalTo: usableArea.leadingAnchor, constant: 12),
                bar.trailingAnchor.constraint(equalTo: usableArea.trailingAnchor, constant: -12),
                bar.bottomAnchor.constraint(equalTo: usableArea.bottomAnchor, constant: -8),
                contentView.leadingAnchor.constraint(equalTo: usableArea.leadingAnchor),
                contentView.bottomAnchor.constraint(equalTo: bar.topAnchor)
            ]
        case .rail:
            edges = [
                bar.leadingAnchor.constraint(equalTo: usableArea.leadingAnchor, constant: 8),
                bar.topAnchor.constraint(equalTo: usableArea.topAnchor, constant: 8),
                bar.bottomAnchor.constraint(equalTo: usableArea.bottomAnchor, constant: -8),
                bar.widthAnchor.constraint(equalToConstant: ThemeMetrics.railWidth),
                contentView.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: 8),
                contentView.bottomAnchor.constraint(equalTo: usableArea.bottomAnchor)
            ]
        case .sidebar:
            edges = [
                bar.leadingAnchor.constraint(equalTo: usableArea.leadingAnchor, constant: 8),
                bar.topAnchor.constraint(equalTo: usableArea.topAnchor, constant: 8),
                bar.bottomAnchor.constraint(equalTo: usableArea.bottomAnchor, constant: -8),
                bar.widthAnchor.constraint(equalToConstant: bookNavigation.map { max(0, $0.minX - 16) } ?? ThemeMetrics.sidebarWidth),
                contentView.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: bookNavigation.map { $0.width + 16 } ?? 8),
                contentView.bottomAnchor.constraint(equalTo: usableArea.bottomAnchor)
            ]
        }
        contentEdgeConstraints.forEach { $0.isActive = false }
        NSLayoutConstraint.activate(edges)
        contentEdgeConstraints = edges
        bar.select(index: selectedIndex)
        chromeView = bar
    }

    private func makeChromeBar(for chrome: NavChrome) -> any NavChromeBar {
        switch chrome {
        case .bottom:
            return BottomNavBar(items: items)
        case .rail:
            return RailNavBar(items: items)
        case .sidebar:
            return SidebarNavBar(items: items)
        }
    }

    private func sectionViewController(at index: Int) -> UIViewController {
        if let cached = sectionCache[index] {
            return cached
        }
        let controller: UIViewController
        if index == framesSectionIndex {
            controller = FramesListViewController(environment: environment)
        } else if index == sourcesSectionIndex {
            controller = SourcesListViewController(environment: environment)
        } else if index == librarySectionIndex {
            controller = LibraryViewController(environment: environment)
        } else if index == settingsSectionIndex {
            controller = SettingsViewController(environment: environment)
        } else {
            controller = SectionPlaceholderViewController(titleKey: items[index].titleKey)
        }
        sectionCache[index] = controller
        return controller
    }

    private func selectSection(_ index: Int) {
        guard index != selectedIndex || currentChild == nil else { return }
        selectedIndex = index
        chromeView?.select(index: index)

        let incoming = sectionViewController(at: index)
        let outgoing = currentChild

        outgoing?.beginAppearanceTransition(false, animated: false)
        incoming.beginAppearanceTransition(true, animated: false)
        outgoing?.willMove(toParent: nil)
        addChild(incoming)
        let childView = incoming.view as UIView
        childView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(childView)
        NSLayoutConstraint.activate([
            childView.topAnchor.constraint(equalTo: contentView.topAnchor),
            childView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            childView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            childView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
        incoming.didMove(toParent: self)
        incoming.endAppearanceTransition()
        outgoing?.view.removeFromSuperview()
        outgoing?.removeFromParent()
        outgoing?.endAppearanceTransition()
        currentChild = incoming
    }
}
