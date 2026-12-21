import AVFoundation
import UIKit

struct PlayerSettings: Sendable {
    static let restDisplayValues = ["dim", "clock", "clock_weather", "black"]

    var mediaStorageMode = FrameStorageMode.local
    var holdSeconds = 10
    var transition = PlaybackTiming.transitionRandom
    var transitionSeconds = 0.8
    var fitMode = "fit_blur"
    var clockEnabled = true
    var clockPosition = "bottom_leading"
    var dateEnabled = true
    var hour24: Bool?
    var keepAwakeWhenPaused = true
    var qualityLevel = "auto"
    var solidColor: String?
    var restEnabled = false
    var restStartMinute = 0
    var restEndMinute = 0
    var restDisplay = "clock"
    var brightness: Double?
    var music = MusicSelection()

    private static func restoredTransitionSeconds(_ seconds: Double) -> Double? {
        guard seconds.isFinite, seconds > 0, seconds < 4 else { return nil }
        let canonical = (seconds * 10).rounded() / 10
        guard PlaybackTiming.isValidTransitionSeconds(canonical),
              PlaybackTiming.isValidTransitionSeconds(seconds)
                || seconds == Double(Float(canonical)) else { return nil }
        return canonical
    }

    static func parse(json: String) -> PlayerSettings {
        var settings = PlayerSettings()
        settings.mediaStorageMode = FrameStorageMode.read(json)
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return settings
        }
        if let hold = object["holdSeconds"] as? Double, PlaybackTiming.isValidHoldSeconds(hold) {
            settings.holdSeconds = Int(hold.rounded())
        }
        if let transition = object["transition"] as? String,
           PlaybackTiming.transitionTypes.contains(transition) {
            settings.transition = transition
        }
        if let seconds = object["transitionSeconds"] as? Double,
           let restored = restoredTransitionSeconds(seconds) {
            settings.transitionSeconds = restored
        }
        if let fitMode = object["fitMode"] as? String,
           ["fit_blur", "fit_color", "fill_crop"].contains(fitMode) {
            settings.fitMode = fitMode
        }
        if let clock = object["clock"] as? [String: Any] {
            settings.clockEnabled = clock["enabled"] as? Bool ?? true
            if let position = clock["position"] as? String,
               ["top_leading", "top_center", "top_trailing", "bottom_leading", "bottom_center", "bottom_trailing"].contains(position) {
                settings.clockPosition = position
            }
            settings.hour24 = clock["hour24"] as? Bool
        }
        if let date = object["date"] as? [String: Any] {
            settings.dateEnabled = date["enabled"] as? Bool ?? true
        }
        settings.keepAwakeWhenPaused = object["keepAwakeWhenPaused"] as? Bool ?? true
        if let quality = object["qualityLevel"] as? String,
           ["auto", "balanced", "low"].contains(quality) {
            settings.qualityLevel = quality
        }
        if let rest = object["rest"] as? [String: Any] {
            settings.restEnabled = rest["enabled"] as? Bool ?? false
            settings.restStartMinute = rest["startMinute"] as? Int ?? 0
            settings.restEndMinute = rest["endMinute"] as? Int ?? 0
            if let display = rest["display"] as? String,
               Self.restDisplayValues.contains(display) {
                settings.restDisplay = display
            }
        }
        settings.brightness = object["brightness"] as? Double
        if let solid = object["solidColor"] as? String,
           ["black", "warm_white"].contains(solid) {
            settings.solidColor = solid
        }
        if let music = object["music"] as? [String: Any] {
            settings.music.enabled = music["enabled"] as? Bool ?? false
            if let source = music["source"] as? String,
               [MusicCatalog.sourceBuiltin, MusicCatalog.sourceLocal].contains(source) {
                settings.music.source = source
            }
            settings.music.trackId = music["trackId"] as? String
            settings.music.localPath = music["localPath"] as? String
            settings.music.localTitle = music["localTitle"] as? String
        }
        return settings
    }
}

final class PlayerImageLoader: @unchecked Sendable {
    static let maxDecodePixels: Int64 = 4096

    private let originalsRoot: URL
    private let media: RemoteMediaService?

    init(originalsRoot: URL, media: RemoteMediaService? = nil) {
        self.media = media
        self.originalsRoot = originalsRoot
    }

    static func clearMemoryCache() { RemoteDecodedImages.shared.clear() }

    private static func cacheEntry(for key: NSString) -> (image: UIImage?, generation: Int) {
        (RemoteDecodedImages.shared.image(key: "player:" + (key as String)), RemoteDecodedImages.shared.generation())
    }

    private static func cache(_ image: UIImage, for key: NSString, generation: Int) {
        RemoteDecodedImages.shared.store(image, key: "player:" + (key as String), generation: generation)
    }

    func image(
        assetID: String,
        relPath: String,
        pointSize: CGSize,
        scale: CGFloat,
        quality: String = "auto"
    ) async -> UIImage? {
        if assetID.hasPrefix("remote:"), let media {
            let target = RenderGeometry.decodeTarget(viewW: Int64(max(pointSize.width, 1)), viewH: Int64(max(pointSize.height, 1)),
                scale: Int64(max(scale, 1)), cap: Self.maxDecodePixels)
            var attempt = 0
            while true {
                do {
                    return try await media.image(runtimeID: assetID, width: Int(target.0), height: Int(target.1), priority: .playback)
                } catch RemoteMediaError.busy where attempt < 2 {
                    attempt += 1
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 250_000_000)
                } catch {
                    return nil
                }
            }
        }
        let key = "\(assetID)#\(quality)" as NSString
        let entry = Self.cacheEntry(for: key)
        if let cached = entry.image {
            return cached
        }
        let factor: Double
        switch quality {
        case "balanced":
            factor = 0.75
        case "low":
            factor = 0.5
        default:
            factor = 1
        }
        let root = originalsRoot
        let image: UIImage? = await Task.detached {
            let url = root.appendingPathComponent(relPath)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let target = RenderGeometry.decodeTarget(
                viewW: Int64((Double(max(pointSize.width, 1)) * factor).rounded(.down)),
                viewH: Int64((Double(max(pointSize.height, 1)) * factor).rounded(.down)),
                scale: Int64(max(scale, 1)),
                cap: Self.maxDecodePixels
            )
            if ThumbnailLoader.isVideoPath(relPath) {
                guard let cgImage = ThumbnailLoader.videoThumbnail(
                    url: url,
                    maxPixels: Int(max(target.0, target.1))
                ) else { return nil }
                return UIImage(cgImage: cgImage)
            }
            guard let cgImage = ImageRenderer.thumbnail(
                fileURL: url,
                maxPixelWidth: Int(target.0),
                maxPixelHeight: Int(target.1)
            ) else { return nil }
            return UIImage(cgImage: cgImage)
        }.value
        guard entry.generation == RemoteDecodedImages.shared.generation() else { return nil }
        if let image { Self.cache(image, for: key, generation: entry.generation) }
        return image
    }

    func blurred(assetID: String, image: UIImage) async -> UIImage? {
        let key = "\(assetID)#blur" as NSString
        let entry = Self.cacheEntry(for: key)
        if let cached = entry.image {
            return cached
        }
        let blurred: UIImage? = await Task.detached {
            guard let cgImage = image.cgImage,
                  let output = ImageRenderer.blurredBackground(of: cgImage) else { return nil }
            return UIImage(cgImage: output)
        }.value
        guard entry.generation == RemoteDecodedImages.shared.generation() else { return nil }
        if let blurred { Self.cache(blurred, for: key, generation: entry.generation) }
        return blurred
    }

    func edgeColorHex(of image: UIImage) async -> String? {
        await Task.detached {
            guard let cgImage = image.cgImage else { return nil }
            return ImageRenderer.edgeColor(of: cgImage)
        }.value
    }

    func clear() {
        Self.clearMemoryCache()
    }
}

final class PlayerViewController: UIViewController {
    private let wakeOwner = "player." + UUID().uuidString
    static let blurDimOpacity: CGFloat = 0.4
    private static let backdropFadeSeconds: TimeInterval = 0.35
    private static let controlsHideDelayNanos: UInt64 = 4_000_000_000
    private static let transitionWatchdogNanos: UInt64 = 12_000_000_000
    private(set) static weak var activePlayer: PlayerViewController?

    static func dismissActiveIfAny() {
        activePlayer?.exitPlayer()
    }

    private let environment: AppEnvironment
    private var frameID: String
    private let loader: PlayerImageLoader

    private var settings = PlayerSettings()
    private var randomSeed = 0
    private var selectionVersion: Int64 = 0
    private var queue: [String] = []
    private var relPaths: [String: String] = [:]
    private var index = 0
    var controllerState = PlaybackController.idle
    private var decodeFailStreak = 0
    private var skippedAny = false
    private var pendingSnapshot: PlaybackSnapshotDTO?
    private var pendingRebuild = false
    private var skipRestOnce = false
    private var preHolidayFrameID: String?
    private var activeHolidayRuleID: String?
    private var holidayHandledRuleID: String?
    private var holidayNoticeText: String?
    private var holidayReturnInFlight = false
    private var safeImageShown = false
    private var remainingHoldMs: Int64?
    private var nextTransitionAtMs: Int64 = 0
    private var originalBrightness: CGFloat?
    private var pendingTransitionFitMode: UIView.ContentMode?

    private var holdTask: Task<Void, Never>?
    private var transitionWatchdog: Task<Void, Never>?
    private var workTask: Task<Void, Never>?
    private var imageTask: Task<Void, Never>?
    private var imageGeneration = 0
    private var controlsHideTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var restTask: Task<Void, Never>?
    private var holidayTask: Task<Void, Never>?
    private var frameChangeTask: Task<Void, Never>?
    private var foregroundTask: Task<Void, Never>?
    private var settingsReloadTask: Task<Void, Never>?
    private var holidayNoticeTask: Task<Void, Never>?

    private let backgroundView = UIImageView()
    private let dimView = UIView()
    private let solidView = UIView()
    private let photoLoadingIndicator = UIActivityIndicatorView(style: .large)
    private let frontImageView = UIImageView()
    private let backImageView = UIImageView()
    private let controlsCapsule = UIView()
    private var controlsCenterConstraint: NSLayoutConstraint?
    private let previousButton = UIButton(type: .system)
    private let pauseButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    private let exitButton = UIButton(type: .system)
    private let clockLabel = UILabel()
    private let dateLabel = UILabel()
    private let noticeLabel = UILabel()
    private let singleNoticeLabel = UILabel()
    private let safeOverlay = UIStackView()
    private let emptyOverlay = UIStackView()
    private let restingScreen = UIView()
    private let flipClock = FlipClockView()
    private let restDateLabel = UILabel()
    private let restWeatherLabel = WeatherTextView()
    private let restStack = UIStackView()
    private var videoPlayer: AVPlayer?
    private var videoLayer: AVPlayerLayer?
    private var lastRandomTransition: String?
    private var videoEndObserver: NSObjectProtocol?
    private var videoTruncateTask: Task<Void, Never>?
    private let musicPlayer = MusicPlayer()
    private var musicPausedForRest = false
    private var musicPlayingBeforeBackground = false
    private var videoPlayingBeforeBackground = false
    private let weatherLabel = WeatherTextView()
    private let weatherNoteLabel = UILabel()
    private var controlsPresented = false
    private var weatherTask: Task<Void, Never>?
    private var weatherRenderGeneration = 0
    private var restWeatherRenderGeneration = 0
    private let clockStack = UIStackView()
    private var clockConstraintsByPosition: [String: [NSLayoutConstraint]] = [:]
    private var clockTopConstraints: [NSLayoutConstraint] = []
    private var clockBottomConstraints: [NSLayoutConstraint] = []
    private var clockWidthConstraint: NSLayoutConstraint?

    init(environment: AppEnvironment, frameID: String) {
        self.environment = environment
        self.frameID = frameID
        self.loader = PlayerImageLoader(originalsRoot: environment.originalsRootURL, media: environment.remoteMedia)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var prefersStatusBarHidden: Bool { true }

    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ThemeColor.canvas

        if let existing = Self.activePlayer, existing !== self {
            existing.takeover()
        }
        Self.activePlayer = self

        backgroundView.contentMode = .scaleAspectFill
        backgroundView.clipsToBounds = true
        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backgroundView)

        dimView.backgroundColor = ThemeColor.restSurface.withAlphaComponent(Self.blurDimOpacity)
        dimView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(dimView)

        solidView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(solidView)

        backImageView.contentMode = .scaleAspectFit
        backImageView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backImageView)
        frontImageView.contentMode = .scaleAspectFit
        frontImageView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(frontImageView)

        clockLabel.font = ThemeFont.clock()
        clockLabel.textColor = ThemeColor.textOnPhoto
        clockLabel.adjustsFontForContentSizeCategory = false
        clockLabel.adjustsFontSizeToFitWidth = true
        clockLabel.minimumScaleFactor = 0.65
        dateLabel.font = ThemeFont.meta()
        dateLabel.textColor = ThemeColor.textOnPhoto
        dateLabel.adjustsFontForContentSizeCategory = true
        dateLabel.numberOfLines = 0
        weatherLabel.font = ThemeFont.caption()
        weatherLabel.textColor = ThemeColor.textOnPhoto
        weatherLabel.adjustsFontForContentSizeCategory = true
        weatherLabel.isHidden = true
        weatherNoteLabel.font = ThemeFont.meta()
        weatherNoteLabel.textColor = ThemeColor.textOnPhoto
        weatherNoteLabel.adjustsFontForContentSizeCategory = true
        weatherNoteLabel.numberOfLines = 0
        weatherNoteLabel.isHidden = true
        [clockLabel, dateLabel, weatherLabel, weatherNoteLabel].forEach { applyOverlayShadow($0) }
        clockStack.axis = .vertical
        clockStack.spacing = ThemeMetrics.space4
        clockStack.addArrangedSubview(clockLabel)
        clockStack.addArrangedSubview(dateLabel)
        clockStack.addArrangedSubview(weatherLabel)
        clockStack.addArrangedSubview(weatherNoteLabel)
        clockStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(clockStack)

        noticeLabel.text = L10n.string("player.decode_failed_notice")
        noticeLabel.font = ThemeFont.meta()
        noticeLabel.adjustsFontForContentSizeCategory = true
        noticeLabel.textColor = ThemeColor.textOnPhoto
        noticeLabel.numberOfLines = 0
        noticeLabel.isHidden = true
        noticeLabel.isUserInteractionEnabled = true
        noticeLabel.accessibilityTraits.insert(.button)
        noticeLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(retryRemotePhotos)))
        noticeLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(noticeLabel)

        singleNoticeLabel.text = L10n.string("player.single_photo_notice")
        singleNoticeLabel.font = ThemeFont.meta()
        singleNoticeLabel.adjustsFontForContentSizeCategory = true
        singleNoticeLabel.textColor = ThemeColor.textOnPhoto
        singleNoticeLabel.isHidden = true
        singleNoticeLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(singleNoticeLabel)

        [noticeLabel, singleNoticeLabel].forEach { applyOverlayShadow($0) }

        buildControls()
        buildOverlays()
        photoLoadingIndicator.color = ThemeColor.textPrimary
        photoLoadingIndicator.backgroundColor = ThemeColor.canvas.withAlphaComponent(0.85)
        photoLoadingIndicator.layer.cornerRadius = ThemeMetrics.space8
        photoLoadingIndicator.hidesWhenStopped = true
        photoLoadingIndicator.accessibilityIdentifier = "player.photo_loading"
        photoLoadingIndicator.accessibilityLabel = L10n.string("common.loading")
        photoLoadingIndicator.isAccessibilityElement = true
        photoLoadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(photoLoadingIndicator)
        NSLayoutConstraint.activate([
            photoLoadingIndicator.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            photoLoadingIndicator.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            photoLoadingIndicator.widthAnchor.constraint(equalToConstant: 64),
            photoLoadingIndicator.heightAnchor.constraint(equalToConstant: 64),
        ])

        NSLayoutConstraint.activate([
            backgroundView.topAnchor.constraint(equalTo: view.topAnchor),
            backgroundView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            dimView.topAnchor.constraint(equalTo: view.topAnchor),
            dimView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dimView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dimView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            solidView.topAnchor.constraint(equalTo: view.topAnchor),
            solidView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            solidView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            solidView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backImageView.topAnchor.constraint(equalTo: view.topAnchor),
            backImageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backImageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backImageView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            frontImageView.topAnchor.constraint(equalTo: backImageView.topAnchor),
            frontImageView.leadingAnchor.constraint(equalTo: backImageView.leadingAnchor),
            frontImageView.trailingAnchor.constraint(equalTo: backImageView.trailingAnchor),
            frontImageView.bottomAnchor.constraint(equalTo: backImageView.bottomAnchor),
            noticeLabel.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            noticeLabel.topAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.topAnchor,
                constant: ThemeMetrics.space16
            ),
            singleNoticeLabel.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            singleNoticeLabel.topAnchor.constraint(
                equalTo: noticeLabel.bottomAnchor,
                constant: ThemeMetrics.space8
            ),
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)

        let clockWidth = clockStack.widthAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.widthAnchor, constant: -2 * ThemeMetrics.contentInsetCompact)
        clockWidthConstraint = clockWidth
        NSLayoutConstraint.activate([
            clockWidth,
            clockStack.widthAnchor.constraint(lessThanOrEqualToConstant: ThemeMetrics.bodyMaxWidth),
            weatherLabel.widthAnchor.constraint(equalTo: clockStack.widthAnchor),
        ])
        buildClockConstraints()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(self, selector: #selector(remoteMediaDidChange(_:)), name: .remoteMediaChanged, object: nil)
        startClock()
        startRestMonitor()
        startHolidayMonitor()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard controllerState == PlaybackController.idle else {
            reloadPlaybackSettingsFromStore()
            checkRevocation()
            startWeatherTask()
            dispatch(PlaybackEvent(type: "selection_changed"))
            return
        }
        workTask = Task { [weak self] in
            guard let self else { return }
            guard let bundle = try? await environment.frameManager.framePlaybackBundle(frameID: frameID) else {
                showEmptyOverlay()
                return
            }
            guard !Task.isCancelled else { return }
            settings = PlayerSettings.parse(json: bundle.settingsJSON)
            applyBrightness()
            randomSeed = bundle.randomSeed
            selectionVersion = bundle.selectionVersion
            pendingSnapshot = try? await environment.frameManager.playbackSnapshot(frameID: frameID)
            guard !Task.isCancelled else { return }
            updateClockVisibility()
            updateClock()
            startWeatherTask()
            if restActiveNow(), !skipRestOnce {
                controllerState = PlaybackController.resting
                updateStateChrome()
                return
            }
            dispatch(PlaybackEvent(type: "start"))
            startMusicIfNeeded()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        restoreBrightness()
        ScreenWakeOwner.shared.set(wakeOwner, enabled: false)
        if Self.activePlayer === self {
            Self.activePlayer = nil
        }
    }

    private func takeover() {
        stopPlaybackTasks()
        _ = PlaybackController.reduce(
            state: controllerState,
            event: PlaybackEvent(type: "takeover_by_other_window")
        )
        musicPlayer.stop()
        clearTextures()
        dismiss(animated: false)
    }

    private func dispatch(_ event: PlaybackEvent) {
        let outcome = PlaybackController.reduce(state: controllerState, event: event)
        let enteredTransition = outcome.state == PlaybackController.transitioning
            && controllerState != PlaybackController.transitioning
        controllerState = outcome.state
        if controllerState != PlaybackController.transitioning {
            transitionWatchdog?.cancel()
            transitionWatchdog = nil
        }
        if controllerState == PlaybackController.resting {
            if musicPlayer.isPlaying {
                musicPausedForRest = true
                musicPlayer.pause()
            }
            videoPlayer?.pause()
        } else if musicPausedForRest {
            musicPausedForRest = false
            if controllerState != PlaybackController.paused {
                resumeOrStartMusic()
            }
        }
        for effect in outcome.effects {
            perform(effect: effect)
        }
        if enteredTransition {
            transitionWatchdog?.cancel()
            transitionWatchdog = Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.transitionWatchdogNanos)
                guard !Task.isCancelled else { return }
                guard let self, controllerState == PlaybackController.transitioning else { return }
                transitionWatchdog = nil
                dispatch(PlaybackEvent(type: "transition_finished"))
            }
            advance(by: event.type == "user_prev" ? queue.count - 1 : 1)
        }
        if controllerState == PlaybackController.holding,
           holdTask == nil,
           queue.count > 1,
           !currentIsVideo() {
            scheduleHoldTimer()
        }
        updateStateChrome()
    }

    private func perform(effect: String) {
        switch effect {
        case PlaybackController.effectClearTextures:
            clearTextures()
        case PlaybackController.effectShowSafeImage:
            showSafeImage()
        case PlaybackController.effectRebuildQueue:
            rebuildQueue(keepIndex: false)
        case PlaybackController.effectRebuildAtSafePoint:
            if controllerState == PlaybackController.transitioning {
                pendingRebuild = true
            } else {
                rebuildQueue(keepIndex: true)
            }
        case PlaybackController.effectApplyPendingRebuild:
            if pendingRebuild {
                pendingRebuild = false
                rebuildQueue(keepIndex: true)
            }
        case PlaybackController.effectPersistSnapshot:
            persistSnapshot()
        case PlaybackController.effectSaveRemainingHold:
            saveRemainingHold()
        case PlaybackController.effectCompleteTransition:
            completeTransition()
        case PlaybackController.effectResetHoldTimer:
            if !currentIsVideo() {
                scheduleHoldTimer()
            }
        case PlaybackController.effectResumeUntilRestEnd:
            resumeFromRest()
        case PlaybackController.effectSkipToNext:
            advance(by: 1)
        default:
            break
        }
    }

    func rebuildQueue(keepIndex: Bool) {
        workTask?.cancel()
        invalidateImageLoad()
        workTask = Task { [weak self] in
            guard let self else { return }
            let newQueue = (try? await environment.frames.buildPlayQueue(frameID: frameID)) ?? []
            guard !Task.isCancelled else { return }
            if !keepIndex, let snapshot = pendingSnapshot,
               snapshot.selectionVersion == Int(selectionVersion),
               snapshot.seed == randomSeed,
               let cursor = Self.parseCursor(snapshot.cursorJSON),
               !cursor.queue.isEmpty, !newQueue.isEmpty {
                pendingSnapshot = nil
                let allowed = Set(newQueue)
                var seen = Set<String>()
                queue = (cursor.queue + newQueue).filter { allowed.contains($0) && seen.insert($0).inserted }
                let savedID = cursor.queue.indices.contains(cursor.index) ? cursor.queue[cursor.index] : nil
                let restoredIndex = savedID.flatMap { queue.firstIndex(of: $0) }
                index = restoredIndex ?? 0
                remainingHoldMs = restoredIndex == nil ? nil : Int64(max(0, snapshot.remainingHoldMs))
                safeImageShown = false
                if controllerState == PlaybackController.empty {
                    controllerState = PlaybackController.preparing
                }
                await refreshRelPaths()
                guard !Task.isCancelled else { return }
                loadCurrent()
                return
            }
            pendingSnapshot = nil
            if newQueue.isEmpty {
                queue = []
                clearTextures()
                safeImageShown = true
                if ![PlaybackController.resting, PlaybackController.paused, PlaybackController.suspended]
                    .contains(controllerState) {
                    controllerState = PlaybackController.empty
                }
                updateStateChrome()
                return
            }
            let currentID = keepIndex && index < queue.count ? queue[index] : nil
            queue = newQueue
            if let currentID, let found = newQueue.firstIndex(of: currentID) {
                index = found
            } else {
                index = min(index, newQueue.count - 1)
            }
            safeImageShown = false
            if controllerState == PlaybackController.empty {
                controllerState = PlaybackController.preparing
            }
            await refreshRelPaths()
            guard !Task.isCancelled else { return }
            loadCurrent()
        }
    }

    private func refreshRelPaths() async {
        let items = (try? await environment.assets.libraryItems()) ?? []
        guard !Task.isCancelled else { return }
        relPaths = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.originalRelPath) })
    }

    private func loadCurrent() {
        guard index < queue.count else { return }
        let assetID = queue[index]
        if let relPath = relPaths[assetID], ThumbnailLoader.isVideoPath(relPath) {
            setupVideo(assetID: assetID, animated: false, firstEntry: true)
            return
        }
        invalidateImageLoad()
        let generation = imageGeneration
        if assetID.hasPrefix("remote:") {
            frontImageView.image = nil
            backImageView.image = nil
            backgroundView.image = nil
            photoLoadingIndicator.startAnimating()
        }
        imageTask = Task { [weak self] in
            guard let self else { return }
            if assetID.hasPrefix("remote:") {
                let preview = try? await environment.remoteMedia.cachedImage(runtimeID: assetID, mode: settings.mediaStorageMode, width: 512, height: 512)
                guard !Task.isCancelled, generation == imageGeneration else { return }
                if let preview {
                    frontImageView.image = preview
                    frontImageView.alpha = 1
                    frontImageView.transform = .identity
                    updateBackdrop(for: preview, assetID: assetID + "#preview")
                }
            }
            let loaded = await loadImage(assetID: assetID)
            guard !Task.isCancelled, generation == imageGeneration else { return }
            photoLoadingIndicator.stopAnimating()
            imageGeneration &+= 1
            guard let image = loaded else {
                frontImageView.image = nil
                backgroundView.image = nil
                handleDecodeFail()
                return
            }
            decodeFailStreak = 0
            show(image: image, assetID: assetID, animated: false)
            prefetchNext()
            dispatch(PlaybackEvent(type: "first_ready"))
            markPlayedOnce()
        }
    }

    private func loadImage(assetID: String, waitingForNext: Bool = false) async -> UIImage? {
        if assetID.hasPrefix("remote:") {
            do {
                let target = RenderGeometry.decodeTarget(viewW: Int64(max(view.bounds.width, 1)), viewH: Int64(max(view.bounds.height, 1)),
                    scale: Int64(max(view.traitCollection.displayScale, 1)), cap: PlayerImageLoader.maxDecodePixels)
                var image: UIImage
                var retries = 0
                while true {
                    do {
                        image = try await environment.remoteMedia.image(runtimeID: assetID, mode: settings.mediaStorageMode,
                            width: Int(target.0), height: Int(target.1), priority: .playback)
                        break
                    } catch RemoteMediaError.busy where waitingForNext || retries < 8 {
                        retries = min(retries + 1, waitingForNext ? 4 : 8)
                        try await Task.sleep(nanoseconds: UInt64(min(retries, 4)) * 250_000_000)
                    }
                }
                guard await environment.remoteMedia.authorized(runtimeID: assetID, mode: settings.mediaStorageMode), !Task.isCancelled else { return nil }
                relPaths[assetID] = assetID
                return image
            } catch {
                guard !Task.isCancelled else { return nil }
                noticeLabel.text = (error as? RemoteMediaError) == .busy
                    ? AIText.value("Photo loading timed out. Tap to retry.", "照片加载超时，点按重试。")
                    : error.localizedDescription
                noticeLabel.isHidden = false
                return nil
            }
        }
        guard let relPath = relPaths[assetID] else {
            let asset = try? await environment.assets.fetchAsset(id: assetID)
            guard let relPath = asset?.originalRelPath else { return nil }
            relPaths[assetID] = relPath
            return await loader.image(
                assetID: assetID,
                relPath: relPath,
                pointSize: view.bounds.size,
                scale: view.traitCollection.displayScale,
                quality: settings.qualityLevel
            )
        }
        return await loader.image(
            assetID: assetID,
            relPath: relPath,
            pointSize: view.bounds.size,
            scale: view.traitCollection.displayScale,
            quality: settings.qualityLevel
        )
    }

    private var prefetchTask: Task<Void, Never>?
    private var readyNextID: String?

    private func prefetchNext() {
        prefetchTask?.cancel()
        readyNextID = nil
        guard queue.count > 1 else { return }
        prefetchTask = Task { [weak self] in
            guard let self else { return }
            while queue.count > 1, !Task.isCancelled {
                let nextIndex = (index + 1) % queue.count
                let nextID = queue[nextIndex]
                let image = await loadImage(assetID: nextID, waitingForNext: true)
                guard !Task.isCancelled else { return }
                if image != nil {
                    readyNextID = nextID
                    let upcoming = (0..<min(2, queue.count - 2)).map { queue[(nextIndex + $0 + 1) % queue.count] }
                    if controllerState == PlaybackController.holding, nextTransitionAtMs <= Int64(Date().timeIntervalSince1970 * 1000) {
                        dispatch(PlaybackEvent(type: "hold_elapsed", nextReady: true))
                    }
                    for id in upcoming where id.hasPrefix("remote:") {
                        guard !Task.isCancelled else { return }
                        do {
                            guard try await environment.remoteMedia.prefetchPlaybackOriginal(runtimeID: id, mode: settings.mediaStorageMode) else { break }
                        } catch {
                            break
                        }
                    }
                    return
                }
                queue.remove(at: nextIndex)
                if nextIndex < index { index -= 1 }
                skippedAny = true
            }
            if !Task.isCancelled {
                noticeLabel.text = AIText.value("No other photos are available. Tap to retry.", "其他照片暂不可用，轻点重试。")
                noticeLabel.isHidden = false
            }
        }
    }

    @objc private func retryRemotePhotos() {
        noticeLabel.isHidden = true
        rebuildQueue(keepIndex: true)
    }

    private func isNextReady() -> Bool {
        guard queue.count > 1 else { return false }
        let nextID = queue[(index + 1) % queue.count]
        return readyNextID == nextID
    }

    private func handleDecodeFail() {
        skippedAny = true
        decodeFailStreak += 1
        let limit = PlaybackController.decodeFailLimit(queueLength: max(queue.count, 1))
        let reached = decodeFailStreak >= limit
        dispatch(PlaybackEvent(type: "decode_fail", limitReached: reached))
        if !reached, controllerState == PlaybackController.preparing, !queue.isEmpty {
            index = (index + 1) % queue.count
            loadCurrent()
        }
    }

    private func setupVideo(assetID: String, animated: Bool, firstEntry: Bool) {
        guard let relPath = relPaths[assetID] else {
            handleDecodeFail()
            return
        }
        let url = environment.originalsRootURL.appendingPathComponent(relPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            handleDecodeFail()
            return
        }
        let item = AVPlayerItem(url: url)
        item.asset.loadValuesAsynchronously(forKeys: ["playable"]) { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard item.asset.statusOfValue(forKey: "playable", error: nil) == .loaded,
                      item.asset.isPlayable else {
                    self.handleDecodeFail()
                    return
                }
                self.startVideoPlayback(item: item, relPath: relPath, animated: animated, firstEntry: firstEntry)
            }
        }
    }

    private func startVideoPlayback(
        item: AVPlayerItem,
        relPath: String,
        animated: Bool,
        firstEntry: Bool
    ) {
        stopVideo()
        holdTask?.cancel()
        remainingHoldMs = nil
        nextTransitionAtMs = 0
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = settings.fitMode == "fill_crop" ? .resizeAspectFill : .resizeAspect
        layer.frame = view.bounds
        if let controls = view.subviews.last?.layer {
            view.layer.insertSublayer(layer, below: controls)
        } else {
            view.layer.addSublayer(layer)
        }
        videoPlayer = player
        videoLayer = layer

        if let cgImage = ThumbnailLoader.videoThumbnail(
            url: environment.originalsRootURL.appendingPathComponent(relPath),
            maxPixels: 256
        ) {
            updateBackdrop(for: UIImage(cgImage: cgImage), assetID: relPath)
        }

        let reduced = UIAccessibility.isReduceMotionEnabled
        if animated, !reduced, settings.transition != PlaybackTiming.transitionNone {
            layer.opacity = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = settings.transitionSeconds
            fade.isRemovedOnCompletion = false
            fade.fillMode = .forwards
            layer.add(fade, forKey: "videoFade")
        }

        videoEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.handleVideoEnded()
        }
        let seconds = CMTimeGetSeconds(item.asset.duration)
        if seconds * 1000 > Double(AssetFileProber.videoTruncationMillis) {
            videoTruncateTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(AssetFileProber.videoTruncationMillis) * 1_000_000)
                guard !Task.isCancelled else { return }
                self?.handleVideoEnded()
            }
        }
        player.play()
        decodeFailStreak = 0
        prefetchNext()
        if firstEntry {
            dispatch(PlaybackEvent(type: "first_ready"))
            markPlayedOnce()
        } else {
            dispatch(PlaybackEvent(type: "transition_finished"))
        }
    }

    private func handleVideoEnded() {
        guard videoPlayer != nil else { return }
        dispatch(PlaybackEvent(type: "hold_elapsed", nextReady: isNextReady()))
    }

    private func stopVideo() {
        if let videoEndObserver {
            NotificationCenter.default.removeObserver(videoEndObserver)
        }
        videoEndObserver = nil
        videoTruncateTask?.cancel()
        videoTruncateTask = nil
        videoPlayer?.pause()
        videoLayer?.removeFromSuperlayer()
        videoPlayer = nil
        videoLayer = nil
    }

    private func advance(by offset: Int) {
        guard !queue.isEmpty else { return }
        stopVideo()
        let next = (index + offset + queue.count) % queue.count
        transitionTo(index: next, direction: offset == 1 ? 1 : -1)
    }

    private func transitionTo(index target: Int, direction: Int = 1) {
        guard target < queue.count else { return }
        let assetID = queue[target]
        if let relPath = relPaths[assetID], ThumbnailLoader.isVideoPath(relPath) {
            index = target
            setupVideo(assetID: assetID, animated: true, firstEntry: false)
            return
        }
        invalidateImageLoad()
        let generation = imageGeneration
        imageTask = Task { [weak self] in
            guard let self else { return }
            let loaded = await loadImage(assetID: assetID)
            guard !Task.isCancelled, generation == imageGeneration else { return }
            guard let image = loaded else {
                handleDecodeFail()
                return
            }
            decodeFailStreak = 0
            index = target
            show(image: image, assetID: assetID, animated: true, direction: direction)
            prefetchNext()
        }
    }

    private func show(image: UIImage, assetID: String, animated: Bool, direction: Int = 1) {
        skippedAny = false
        noticeLabel.text = holidayNoticeText ?? L10n.string("player.decode_failed_notice")
        noticeLabel.isHidden = holidayNoticeText == nil
        let generation = imageGeneration
        let reduced = UIAccessibility.isReduceMotionEnabled
        let duration = animated && !reduced && settings.transition != PlaybackTiming.transitionNone
            ? settings.transitionSeconds
            : 0
        let fitMode = fitContentMode(for: image)
        guard duration > 0 else {
            frontImageView.image = image
            frontImageView.alpha = 1
            frontImageView.transform = .identity
            frontImageView.contentMode = fitMode
            backImageView.image = nil
            backImageView.alpha = 0
            backImageView.transform = .identity
            updateBackdrop(for: image, assetID: assetID)
            dispatch(PlaybackEvent(type: "transition_finished"))
            return
        }
        let incoming = backImageView
        let outgoing = frontImageView
        pendingTransitionFitMode = fitMode
        incoming.image = image
        incoming.alpha = 0
        incoming.transform = .identity
        incoming.contentMode = fitMode
        outgoing.alpha = 1
        outgoing.transform = .identity
        let effect = resolveTransition()
        let edge = view.bounds.width * CGFloat(direction >= 0 ? 1 : -1)
        let drift = view.bounds.height * 0.06
        switch effect {
        case PlaybackTiming.transitionSlide, PlaybackTiming.transitionWipe:
            incoming.alpha = 1
            incoming.transform = CGAffineTransform(translationX: edge, y: 0)
        case PlaybackTiming.transitionZoom:
            incoming.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
        case PlaybackTiming.transitionRipple:
            incoming.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        case PlaybackTiming.transitionDepth:
            incoming.transform = CGAffineTransform(scaleX: 1.06, y: 1.06)
        case PlaybackTiming.transitionDiagonal:
            incoming.transform = CGAffineTransform(translationX: edge * 0.45, y: drift * CGFloat(direction))
        default:
            break
        }
        view.insertSubview(incoming, aboveSubview: outgoing)
        UIView.animate(
            withDuration: duration,
            delay: 0,
            options: [.curveEaseInOut, .beginFromCurrentState],
            animations: {
                switch effect {
                case PlaybackTiming.transitionSlide:
                    incoming.transform = .identity
                    outgoing.transform = CGAffineTransform(translationX: -edge, y: 0)
                case PlaybackTiming.transitionWipe:
                    incoming.transform = .identity
                case PlaybackTiming.transitionDepth:
                    incoming.alpha = 1
                    incoming.transform = .identity
                    outgoing.alpha = 0
                    outgoing.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
                case PlaybackTiming.transitionDiagonal:
                    incoming.alpha = 1
                    incoming.transform = .identity
                    outgoing.alpha = 0
                    outgoing.transform = CGAffineTransform(
                        scaleX: 0.98, y: 0.98
                    ).translatedBy(x: -edge * 0.12, y: 0)
                default:
                    incoming.alpha = 1
                    incoming.transform = .identity
                    outgoing.alpha = 0
                }
            },
            completion: { [weak self] _ in
                guard let self, generation == imageGeneration else { return }
                frontImageView.image = incoming.image
                frontImageView.contentMode = fitMode
                frontImageView.alpha = 1
                frontImageView.transform = .identity
                backImageView.image = nil
                backImageView.alpha = 0
                backImageView.transform = .identity
                pendingTransitionFitMode = nil
                updateBackdrop(for: image, assetID: assetID, crossfade: true)
                dispatch(PlaybackEvent(type: "transition_finished"))
            }
        )
    }

    private func resolveTransition() -> String {
        guard settings.transition == PlaybackTiming.transitionRandom else { return settings.transition }
        let candidates = PlaybackTiming.randomTransitionPool.filter { $0 != lastRandomTransition }
        let picked = candidates.randomElement() ?? PlaybackTiming.transitionCrossfade
        lastRandomTransition = picked
        return picked
    }

    private func fitContentMode(for image: UIImage) -> UIView.ContentMode {
        let fillFallsBack = settings.fitMode == "fill_crop"
            && !RenderGeometry.fillCropKeepsEnough(
                srcW: Int64(image.size.width),
                srcH: Int64(image.size.height),
                dstW: Int64(view.bounds.width),
                dstH: Int64(view.bounds.height)
            )
        let effectiveFitMode = fillFallsBack ? "fit_blur" : settings.fitMode
        switch effectiveFitMode {
        case "fill_crop":
            return .scaleAspectFill
        case "fit_color":
            return .scaleAspectFit
        default:
            return adaptiveFitContentMode(for: image)
        }
    }

    private func updateBackdrop(for image: UIImage, assetID: String, crossfade: Bool = false) {
        let generation = imageGeneration
        let fillFallsBack = settings.fitMode == "fill_crop"
            && !RenderGeometry.fillCropKeepsEnough(
                srcW: Int64(image.size.width),
                srcH: Int64(image.size.height),
                dstW: Int64(view.bounds.width),
                dstH: Int64(view.bounds.height)
            )
        let effectiveFitMode = fillFallsBack ? "fit_blur" : settings.fitMode
        let mode = fitContentMode(for: image)
        frontImageView.contentMode = mode
        backImageView.contentMode = mode
        switch effectiveFitMode {
        case "fill_crop":
            backgroundView.image = nil
            crossfadeChrome(duration: crossfade ? Self.backdropFadeSeconds : 0) {
                self.dimView.isHidden = true
                self.solidView.isHidden = true
            }
        case "fit_color":
            backgroundView.image = nil
            crossfadeChrome(duration: crossfade ? Self.backdropFadeSeconds : 0) {
                self.dimView.isHidden = true
                self.solidView.isHidden = false
            }
            if let solid = settings.solidColor {
                solidView.backgroundColor = Self.solidBackgroundColor(for: solid)
            } else {
                Task { [weak self, loader] in
                    guard let hex = await loader.edgeColorHex(of: image) else { return }
                    guard let self, generation == imageGeneration else { return }
                    solidView.backgroundColor = Self.color(fromHex: hex) ?? ThemeColor.canvas
                }
            }
        default:
            if mode == .scaleAspectFill {
                backgroundView.image = nil
                crossfadeChrome(duration: crossfade ? Self.backdropFadeSeconds : 0) {
                    self.dimView.isHidden = true
                    self.solidView.isHidden = true
                }
                return
            }
            crossfadeChrome(duration: crossfade ? Self.backdropFadeSeconds : 0) {
                self.dimView.isHidden = false
                self.solidView.isHidden = true
            }
            Task { [weak self, loader] in
                guard let blurred = await loader.blurred(assetID: assetID, image: image) else { return }
                guard let self, generation == imageGeneration else { return }
                self.backgroundView.image = blurred
                if crossfade {
                    self.backgroundView.alpha = 0
                    UIView.animate(withDuration: Self.backdropFadeSeconds) {
                        self.backgroundView.alpha = 1
                    }
                }
            }
        }
    }

    private func crossfadeChrome(duration: TimeInterval, changes: () -> Void) {
        changes()
        guard duration > 0 else { return }
        for layer in [backgroundView, dimView, solidView] where !layer.isHidden {
            layer.alpha = 0
            UIView.animate(withDuration: duration) { layer.alpha = 1 }
        }
    }

    private func adaptiveFitContentMode(for image: UIImage) -> UIView.ContentMode {
        RenderGeometry.narrowBarCrop(
            srcW: Int64(image.size.width),
            srcH: Int64(image.size.height),
            dstW: Int64(view.bounds.width),
            dstH: Int64(view.bounds.height)
        ) ? .scaleAspectFill : .scaleAspectFit
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self,
                  settings.fitMode != "fit_color",
                  index < queue.count,
                  let relPath = relPaths[queue[index]],
                  let image = frontImageView.image else { return }
            updateBackdrop(for: image, assetID: relPath)
        }
    }

    private func currentIsVideo() -> Bool {
        guard index < queue.count else { return false }
        guard let relPath = relPaths[queue[index]] else { return false }
        return ThumbnailLoader.isVideoPath(relPath)
    }

    private func scheduleHoldTimer() {
        holdTask?.cancel()
        let holdMs = remainingHoldMs ?? Int64(settings.holdSeconds * 1000)
        remainingHoldMs = nil
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        nextTransitionAtMs = now + holdMs
        guard queue.count > 1 else { return }
        holdTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(holdMs, 0)) * 1_000_000)
            guard !Task.isCancelled else { return }
            guard let self else { return }
            holdTask = nil
            dispatch(PlaybackEvent(type: "hold_elapsed", nextReady: isNextReady()))
        }
    }

    private func saveRemainingHold() {
        holdTask?.cancel()
        if !currentIsVideo() {
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            remainingHoldMs = PlaybackTiming.remainingAtPause(
                nextTransitionAt: nextTransitionAtMs,
                pauseAt: now
            )
        }
        persistSnapshot()
    }

    private func persistSnapshot() {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if remainingHoldMs == nil, nextTransitionAtMs > now {
            remainingHoldMs = PlaybackTiming.remainingAtPause(
                nextTransitionAt: nextTransitionAtMs,
                pauseAt: now
            )
        }
        let cursor = Self.cursorJSON(queue: queue, index: index)
        let remaining = Int(remainingHoldMs ?? 0)
        let snapshotFrameID = frameID
        let snapshotSeed = randomSeed
        let snapshotVersion = selectionVersion
        Task { [weak self] in
            guard let self else { return }
            try? await environment.frameManager.savePlaybackSnapshot(
                frameID: snapshotFrameID,
                remainingHoldMs: remaining,
                cursorJSON: cursor,
                seed: snapshotSeed,
                selectionVersion: Int(snapshotVersion)
            )
        }
    }

    private func completeTransition() {
        view.layer.removeAllAnimations()
        frontImageView.layer.removeAllAnimations()
        backImageView.layer.removeAllAnimations()
        if backImageView.image != nil {
            frontImageView.image = backImageView.image
            backImageView.image = nil
        }
        if let pendingTransitionFitMode {
            frontImageView.contentMode = pendingTransitionFitMode
            self.pendingTransitionFitMode = nil
        }
        frontImageView.alpha = 1
        frontImageView.transform = .identity
        backImageView.alpha = 0
        backImageView.transform = .identity
    }

    private func invalidateImageLoad() {
        photoLoadingIndicator.stopAnimating()
        imageGeneration &+= 1
        imageTask?.cancel()
        imageTask = nil
    }

    private func clearTextures() {
        prefetchTask?.cancel()
        prefetchTask = nil
        readyNextID = nil
        workTask?.cancel()
        invalidateImageLoad()
        frontImageView.layer.removeAllAnimations()
        backImageView.layer.removeAllAnimations()
        holdTask?.cancel()
        holdTask = nil
        stopVideo()
        frontImageView.image = nil
        backImageView.image = nil
        backgroundView.image = nil
        loader.clear()
    }

    private func showSafeImage() {
        safeImageShown = true
        updateStateChrome()
    }

    private func resumeFromRest() {
        if queue.isEmpty {
            rebuildQueue(keepIndex: false)
        } else if currentIsVideo() {
            guard let player = videoPlayer, let item = player.currentItem else {
                scheduleHoldTimer()
                return
            }
            let duration = item.duration
            if duration.isNumeric, player.currentTime() >= duration {
                dispatch(PlaybackEvent(type: "hold_elapsed", nextReady: isNextReady()))
            } else {
                player.play()
            }
        } else {
            scheduleHoldTimer()
        }
    }

    private func markPlayedOnce() {
        Task { [weak self] in
            guard let self else { return }
            try? environment.settings.setValue("true", forKey: AppSettingsRepository.playbackHasPlayedOnceKey)
            try? environment.settings.setValue(frameID, forKey: AppSettingsRepository.playbackLastFrameIDKey)
        }
    }

    @objc private func remoteMediaDidChange(_ notification: Notification) {
        guard queue.contains(where: { $0.hasPrefix("remote:") }) || settings.mediaStorageMode == .remote else { return }
        if notification.userInfo?["revoked"] as? Bool == true {
            clearTextures()
            dispatch(PlaybackEvent(type: "selection_changed", playableRemaining: true, category: "revoke"))
            rebuildQueue(keepIndex: true)
        } else {
            dispatch(PlaybackEvent(type: "selection_changed", category: "add"))
        }
    }

    private func checkRevocation() {
        guard PhotoLibrarySourceAdapter.currentAccess() == .denied else { return }
        dispatch(PlaybackEvent(
            type: "selection_changed",
            playableRemaining: queue.count > 1,
            category: "revoke"
        ))
    }

    private func restActiveNow() -> Bool {
        restWindowActive() && !skipRestOnce
    }

    private func restWindowActive() -> Bool {
        let components = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        return PlaybackTiming.restActive(
            enabled: settings.restEnabled,
            startMinute: settings.restStartMinute,
            endMinute: settings.restEndMinute,
            nowMinute: minute
        )
    }

    private func startRestMonitor() {
        restTask?.cancel()
        restTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.evaluateRestWindow()
            }
        }
    }

    private func evaluateRestWindow() {
        if !restWindowActive() {
            skipRestOnce = false
        }
        let active = restActiveNow()
        if active {
            dispatch(PlaybackEvent(type: "rest_window_start"))
        } else if controllerState == PlaybackController.resting {
            dispatch(PlaybackEvent(type: "user_tap"))
        }
        if controllerState == PlaybackController.resting {
            updateRestClock()
        }
    }

    private func startHolidayMonitor() {
        holidayTask?.cancel()
        holidayTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            while !Task.isCancelled {
                await self?.evaluateHolidayWindow()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    private func canApplyHolidaySwitch() -> Bool {
        !restActiveNow() && (
            controllerState == PlaybackController.holding
            || controllerState == PlaybackController.paused
            || controllerState == PlaybackController.empty
            || controllerState == PlaybackController.failed
        )
    }

    private func holidayNow() -> (date: String, minute: Int) {
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        let components = Calendar.current.dateComponents([.hour, .minute], from: now)
        return (formatter.string(from: now), (components.hour ?? 0) * 60 + (components.minute ?? 0))
    }

    private func evaluateHolidayWindow() async {
        let rules = (try? await environment.holidayStore.rules()) ?? []
        guard !Task.isCancelled else { return }
        let now = holidayNow()
        let hitID = HolidayTiming.pick(rules: rules, date: now.date, minute: now.minute)
        if let activeID = activeHolidayRuleID, hitID != activeID {
            returnFromHoliday()
            return
        }
        guard let hitID else { return }
        guard let rule = rules.first(where: { $0.id == hitID }) else { return }
        guard rule.frameID != frameID else { return }
        guard holidayHandledRuleID != rule.id else { return }
        guard canApplyHolidaySwitch() else { return }
        holidayHandledRuleID = rule.id
        enterHoliday(rule: rule)
    }

    private func enterHoliday(rule: HolidayRule) {
        let previousFrameID = frameID
        frameChangeTask?.cancel()
        frameChangeTask = Task { [weak self] in
            guard let self else { return }
            let bundle = try? await environment.frameManager.framePlaybackBundle(frameID: rule.frameID)
            guard !Task.isCancelled else { return }
            guard let bundle else {
                holidayHandledRuleID = nil
                showHolidayNotice(L10n.format("holiday.notice_missing", rule.name))
                return
            }
            let newQueue = (try? await environment.frames.buildPlayQueue(frameID: rule.frameID)) ?? []
            guard !Task.isCancelled else { return }
            guard !newQueue.isEmpty else {
                holidayHandledRuleID = nil
                showHolidayNotice(L10n.format("holiday.notice_missing", rule.name))
                return
            }
            guard canApplyHolidaySwitch() else {
                holidayHandledRuleID = nil
                return
            }
            clearTextures()
            preHolidayFrameID = previousFrameID
            frameID = rule.frameID
            settings = PlayerSettings.parse(json: bundle.settingsJSON)
            restartMusicForFrameSwitch()
            randomSeed = bundle.randomSeed
            selectionVersion = bundle.selectionVersion
            pendingSnapshot = nil
            activeHolidayRuleID = rule.id
            queue = newQueue
            index = min(index, newQueue.count - 1)
            safeImageShown = false
            decodeFailStreak = 0
            await refreshRelPaths()
            guard !Task.isCancelled else { return }
            if controllerState == PlaybackController.empty || controllerState == PlaybackController.failed {
                dispatch(PlaybackEvent(type: "start"))
            } else {
                loadCurrent()
            }
            applyBrightness()
            updateClockVisibility()
            showHolidayNotice(L10n.format("holiday.notice_switched", rule.name))
        }
    }

    private func returnFromHoliday() {
        guard canApplyHolidaySwitch() else { return }
        guard let previousFrameID = preHolidayFrameID else {
            activeHolidayRuleID = nil
            return
        }
        guard !holidayReturnInFlight else { return }
        holidayReturnInFlight = true
        frameChangeTask?.cancel()
        frameChangeTask = Task { [weak self] in
            guard let self else { return }
            let bundle = try? await environment.frameManager.framePlaybackBundle(frameID: previousFrameID)
            guard !Task.isCancelled else { return }
            guard let bundle else {
                holidayReturnInFlight = false
                return
            }
            let newQueue = (try? await environment.frames.buildPlayQueue(frameID: previousFrameID)) ?? []
            guard !Task.isCancelled else { return }
            guard canApplyHolidaySwitch() else {
                holidayReturnInFlight = false
                return
            }
            clearTextures()
            frameID = previousFrameID
            settings = PlayerSettings.parse(json: bundle.settingsJSON)
            restartMusicForFrameSwitch()
            randomSeed = bundle.randomSeed
            selectionVersion = bundle.selectionVersion
            pendingSnapshot = nil
            queue = newQueue
            index = newQueue.isEmpty ? 0 : min(index, newQueue.count - 1)
            safeImageShown = false
            decodeFailStreak = 0
            activeHolidayRuleID = nil
            preHolidayFrameID = nil
            holidayHandledRuleID = nil
            holidayReturnInFlight = false
            await refreshRelPaths()
            guard !Task.isCancelled else { return }
            if newQueue.isEmpty {
                showEmptyOverlay()
            } else if controllerState == PlaybackController.empty || controllerState == PlaybackController.failed {
                dispatch(PlaybackEvent(type: "start"))
            } else {
                loadCurrent()
            }
            applyBrightness()
            updateClockVisibility()
            showHolidayNotice(L10n.string("holiday.notice_returned"))
        }
    }

    private func showHolidayNotice(_ text: String) {
        holidayNoticeText = text
        noticeLabel.text = text
        updateStateChrome()
        holidayNoticeTask?.cancel()
        holidayNoticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            self?.holidayNoticeText = nil
            self?.noticeLabel.text = L10n.string("player.decode_failed_notice")
            self?.updateStateChrome()
        }
    }

    private func startClock() {
        updateClock()
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled else { return }
                self?.updateClock()
            }
        }
    }

    private func updateClock() {
        let now = Date()
        clockLabel.text = currentTimeText(now)
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .full
        dateFormatter.timeStyle = .none
        dateLabel.text = dateFormatter.string(from: now)
    }

    private var restClockTask: Task<Void, Never>?

    private func startRestClockTicker() {
        guard restClockTask == nil else { return }
        restClockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                self?.updateRestClock()
            }
        }
    }

    private func updateRestClock() {
        flipClock.hour24 = settings.hour24
        flipClock.setDate(Date())
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .full
        dateFormatter.timeStyle = .none
        restDateLabel.text = dateFormatter.string(from: Date())
    }

    private func applyRestDisplayMode() {
        switch settings.restDisplay {
        case "dim":
            restingScreen.backgroundColor = ThemeColor.restSurface.withAlphaComponent(0.75)
            flipClock.isHidden = true
            restDateLabel.isHidden = true
            restWeatherLabel.isHidden = true
        case "black":
            restingScreen.backgroundColor = ThemeColor.restSurface
            flipClock.isHidden = true
            restDateLabel.isHidden = true
            restWeatherLabel.isHidden = true
        case "clock_weather":
            restingScreen.backgroundColor = ThemeColor.restSurface
            flipClock.isHidden = false
            restDateLabel.isHidden = false
            updateRestWeather()
        default:
            restingScreen.backgroundColor = ThemeColor.restSurface
            flipClock.isHidden = false
            restDateLabel.isHidden = false
            restWeatherLabel.isHidden = true
        }
    }

    private func updateRestWeather() {
        restWeatherRenderGeneration += 1
        let generation = restWeatherRenderGeneration
        let weatherGeneration = weatherRenderGeneration
        guard settings.restDisplay == "clock_weather" else {
            restWeatherLabel.isHidden = true
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let display = await currentWeatherDisplay()
            guard !Task.isCancelled, generation == restWeatherRenderGeneration,
                  weatherGeneration == weatherRenderGeneration else { return }
            guard settings.restDisplay == "clock_weather", weatherGloballyEnabled else {
                restWeatherLabel.isHidden = true
                return
            }
            guard let (placeID, placeName, text, conditionCode) = display else {
                restWeatherLabel.setPlace("")
                restWeatherLabel.text = nil
                restWeatherLabel.isHidden = true
                return
            }
            let selectedID = await currentWeatherPlace()?.placeId
            guard !Task.isCancelled, generation == restWeatherRenderGeneration,
                  weatherGeneration == weatherRenderGeneration else { return }
            guard selectedID == placeID, weatherGloballyEnabled,
                  settings.restDisplay == "clock_weather" else {
                restWeatherLabel.isHidden = true
                return
            }
            restWeatherLabel.setPlace(placeName)
            restWeatherLabel.attributedText = weatherOverlayText(
                text,
                conditionCode: conditionCode,
                font: ThemeFont.meta()
            )
            restWeatherLabel.isHidden = false
        }
    }

    private func currentWeatherDisplay() async -> (String, String, String, String)? {
        guard weatherGloballyEnabled else { return nil }
        guard let place = await currentWeatherPlace() else { return nil }
        guard let snapshot = try? await environment.weatherRepository.snapshot(placeId: place.placeId)
        else { return nil }
        let now = Int(Date().timeIntervalSince1970 * 1000)
        if case .unavailable = WeatherRepository.freshness(
            observedAtMillis: snapshot.observedAt,
            nowMillis: now
        ) {
            return nil
        }
        let temperature = temperatureText(milliCelsius: snapshot.temperatureMilli)
        let condition = conditionText(for: snapshot.conditionCode)
        let placeName = place.compactName(chinese: AppLanguage.preferChinese)
        let weatherText = condition.map { "\(temperature) \($0)" } ?? temperature
        return (place.placeId, placeName, weatherText, snapshot.conditionCode)
    }

    private func currentTimeText(_ date: Date) -> String {
        let clockFormatter = DateFormatter()
        if let hour24 = settings.hour24 {
            clockFormatter.dateFormat = hour24 ? "HH:mm" : "h:mm a"
        } else {
            clockFormatter.setLocalizedDateFormatFromTemplate("jmm")
        }
        return clockFormatter.string(from: date)
    }

    private func updateClockVisibility() {
        clockLabel.isHidden = !settings.clockEnabled
        dateLabel.isHidden = !settings.dateEnabled
        updateClockPosition()
    }

    private func startMusicIfNeeded() {
        guard controllerState != PlaybackController.resting else {
            musicPlayer.stop()
            return
        }
        guard settings.music.enabled, MusicCatalog.url(for: settings.music) != nil else {
            musicPlayer.stop()
            return
        }
        musicPlayer.start(selection: settings.music)
    }

    private func resumeOrStartMusic() {
        guard settings.music.enabled else { return }
        guard controllerState != PlaybackController.resting else { return }
        if musicPlayer.hasPlayableContent {
            musicPlayer.resume()
        } else {
            startMusicIfNeeded()
        }
    }

    private func restartMusicForFrameSwitch() {
        musicPlayer.stop()
        guard controllerState != PlaybackController.paused,
              controllerState != PlaybackController.resting else { return }
        startMusicIfNeeded()
    }

    private lazy var weatherAutoLocator: WeatherAutoLocator = {
        let locator = WeatherAutoLocator(repository: environment.weatherRepository)
        locator.onPlaceUpdated = { [weak self] in
            Task { await self?.refreshWeather(manual: false) }
        }
        return locator
    }()

    private func startWeatherTask() {
        weatherTask?.cancel()
        guard weatherGloballyEnabled else {
            updateWeather()
            return
        }
        weatherTask = Task { [weak self] in
            if await self?.shouldLocateWeatherOnPlayback() == true {
                self?.weatherAutoLocator.refreshCurrentLocation()
            }
            await self?.refreshWeather(manual: false)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30 * 60 * 1_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.refreshWeather(manual: false)
            }
        }
    }

    private var weatherGloballyEnabled: Bool {
        (try? environment.settings.value(forKey: WeatherRepository.enabledKey)) == "true"
    }

    private func shouldLocateWeatherOnPlayback() async -> Bool {
        let follows = (try? await environment.weatherRepository.followsLocation()) ?? false
        return WeatherRepository.shouldLocateOnPlayback(
            weatherEnabled: weatherGloballyEnabled,
            followsLocation: follows
        )
    }

    private func currentWeatherPlace() async -> WeatherPlace? {
        try? await environment.weatherRepository.selectedPlace()
    }

    private func refreshWeather(manual: Bool) async {
        updateWeather()
        guard weatherGloballyEnabled, let place = await currentWeatherPlace(), !Task.isCancelled else { return }
        _ = await environment.weatherRefresher.refresh(place: place, manual: manual)
        guard !Task.isCancelled else { return }
        updateWeather()
    }

    private func updateWeather() {
        weatherRenderGeneration += 1
        let generation = weatherRenderGeneration
        guard weatherGloballyEnabled else {
            weatherLabel.isHidden = true
            weatherNoteLabel.isHidden = true
            updateRestWeather()
            return
        }
        Task { [weak self] in
            guard let self else { return }
            defer { updateRestWeather() }
            let selectedPlace = await currentWeatherPlace()
            guard !Task.isCancelled, generation == weatherRenderGeneration,
                  weatherGloballyEnabled else { return }
            guard let place = selectedPlace else {
                weatherLabel.isHidden = true
                weatherNoteLabel.isHidden = true
                return
            }
            let snapshot = try? await environment.weatherRepository.snapshot(placeId: place.placeId)
            guard !Task.isCancelled, generation == weatherRenderGeneration,
                  weatherGloballyEnabled else { return }
            guard let snapshot else {
                weatherLabel.isHidden = true
                weatherNoteLabel.isHidden = true
                return
            }
            let now = Int(Date().timeIntervalSince1970 * 1000)
            let temperature = temperatureText(milliCelsius: snapshot.temperatureMilli)
            let condition = conditionText(for: snapshot.conditionCode)
            let placeName = place.compactName(chinese: AppLanguage.preferChinese)
            let weatherText = condition.map { "\(temperature) \($0)" } ?? temperature
            let display = weatherText
            weatherLabel.setPlace(placeName)
            switch WeatherRepository.freshness(observedAtMillis: snapshot.observedAt, nowMillis: now) {
            case .normal:
                weatherLabel.attributedText = weatherOverlayText(
                    display,
                    conditionCode: snapshot.conditionCode,
                    font: ThemeFont.caption()
                )
                weatherLabel.isHidden = false
                weatherNoteLabel.isHidden = true
            case .delayed:
                weatherLabel.attributedText = weatherOverlayText(
                    display,
                    conditionCode: snapshot.conditionCode,
                    font: ThemeFont.caption()
                )
                weatherLabel.isHidden = false
                weatherNoteLabel.text = L10n.string("weather.delayed")
                weatherNoteLabel.isHidden = false
            case .unavailable:
                weatherLabel.isHidden = true
                weatherNoteLabel.isHidden = true
            }
            weatherLabel.accessibilityLabel = FormatStrings.string(
                "a11y.weather_overlay",
                condition ?? "",
                "\(placeName), \(display)"
            )
        }
    }

    private func conditionText(for code: String) -> String? {
        guard code != "unknown" else { return nil }
        let key = "weather.condition.\(code)"
        let text = L10n.string(key)
        return text == key ? nil : text
    }

    private func applyOverlayShadow(_ label: UIView) {
        label.layer.shadowColor = UIColor.black.cgColor
        label.layer.shadowOpacity = 0.55
        label.layer.shadowOffset = CGSize(width: 0, height: 1)
        label.layer.shadowRadius = 6
    }

    private func weatherOverlayText(_ text: String, conditionCode: String, font: UIFont) -> NSAttributedString {
        let result = NSMutableAttributedString()
        if let symbol = UIImage(
            systemName: WeatherIcon.symbolName(for: conditionCode),
            withConfiguration: UIImage.SymbolConfiguration(font: font)
        ) {
            let attachment = NSTextAttachment()
            attachment.image = symbol.withTintColor(ThemeColor.textOnPhoto, renderingMode: .alwaysOriginal)
            result.append(NSAttributedString(attachment: attachment))
            result.append(NSAttributedString(string: " "))
        }
        result.append(NSAttributedString(string: text))
        return result
    }

    private func temperatureText(milliCelsius: Int) -> String {
        let units = try? environment.settings.value(forKey: WeatherRepository.unitsKey)
        let fahrenheit = units == "fahrenheit"
            || (units == nil && !Locale.current.usesMetricSystem)
        let milli = fahrenheit
            ? OpenMeteoProvider.celsiusMilliToFahrenheit(milliCelsius)
            : milliCelsius
        return FormatStrings.string("format.temperature", Int((Double(milli) / 1000).rounded()))
    }

    private func buildClockConstraints() {
        let safeArea = view.safeAreaLayoutGuide
        let inset = ThemeMetrics.contentInsetCompact
        let vertical = ThemeMetrics.space16
        let bottom = vertical
        clockConstraintsByPosition = [
            "top_leading": [
                clockStack.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: inset),
                clockStack.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: vertical),
            ],
            "top_center": [
                clockStack.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
                clockStack.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: vertical),
            ],
            "top_trailing": [
                clockStack.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -inset),
                clockStack.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: vertical),
            ],
            "bottom_leading": [
                clockStack.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: inset),
                clockStack.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -bottom),
            ],
            "bottom_center": [
                clockStack.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
                clockStack.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -bottom),
            ],
            "bottom_trailing": [
                clockStack.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -inset),
                clockStack.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -bottom),
            ],
        ]
        clockTopConstraints = clockConstraintsByPosition.filter { $0.key.hasPrefix("top") }.map { $0.value[1] }
        clockBottomConstraints = clockConstraintsByPosition.filter { $0.key.hasPrefix("bottom") }.map { $0.value[1] }
        updateClockPosition()
    }

    private func updateClockGeometry() {
        let safe = view.safeAreaLayoutGuide.layoutFrame
        guard safe.width > 0, safe.height > 0 else { return }
        var pane = safe
        if #available(iOS 27.1, *) {
            for region in view.reservedRegions(kind: .division) where region.isActive {
                let fold = region.frame
                guard fold.height >= safe.height * 0.5, fold.minX > safe.minX, fold.maxX < safe.maxX else { continue }
                let left = CGRect(x: safe.minX, y: safe.minY, width: fold.minX - safe.minX, height: safe.height)
                let right = CGRect(x: fold.maxX, y: safe.minY, width: safe.maxX - fold.maxX, height: safe.height)
                if settings.clockPosition.hasSuffix("leading"), left.width >= 160 {
                    pane = left
                } else if settings.clockPosition.hasSuffix("trailing"), right.width >= 160 {
                    pane = right
                } else {
                    pane = left.width >= right.width ? left : right
                }
                break
            }
        }
        let shortSide = min(pane.width, pane.height)
        let inset = shortSide < 600 ? ThemeMetrics.contentInsetCompact : ThemeMetrics.contentInset
        let vertical = shortSide < 600 ? ThemeMetrics.space16 : ThemeMetrics.space24
        let widthOffset = pane.width - safe.width - 2 * inset
        if clockWidthConstraint?.constant != widthOffset { clockWidthConstraint?.constant = widthOffset }
        for (position, constraints) in clockConstraintsByPosition {
            let horizontal: CGFloat
            if position.hasSuffix("leading") {
                horizontal = pane.minX - safe.minX + inset
            } else if position.hasSuffix("trailing") {
                horizontal = pane.maxX - safe.maxX - inset
            } else {
                horizontal = pane.midX - safe.midX
            }
            if constraints[0].constant != horizontal { constraints[0].constant = horizontal }
        }
        let baseSize = min(72, max(32, shortSide * 0.12))
        let font = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(
            for: UIFont.monospacedDigitSystemFont(ofSize: baseSize, weight: .medium),
            maximumPointSize: min(88, max(baseSize, shortSide * 0.18)), compatibleWith: traitCollection
        )
        if clockLabel.font != font { clockLabel.font = font }
        let controlHeight = max(controlsCapsule.bounds.height, ThemeMetrics.touchTarget + 2 * ThemeMetrics.space8)
        let controlsVisible = !controlsCapsule.isHidden && controlsCapsule.alpha > 0
        let bottom = controlsVisible ? ThemeMetrics.space24 + controlHeight + ThemeMetrics.space8 : vertical
        for constraint in clockTopConstraints where constraint.constant != vertical { constraint.constant = vertical }
        for constraint in clockBottomConstraints where constraint.constant != -bottom { constraint.constant = -bottom }
    }

    private func updateClockPosition() {
        NSLayoutConstraint.deactivate(clockConstraintsByPosition.values.flatMap { $0 })
        NSLayoutConstraint.activate(clockConstraintsByPosition[settings.clockPosition] ?? [])
        if settings.clockPosition.hasSuffix("trailing") {
            clockStack.alignment = .trailing
            clockLabel.textAlignment = .right
            dateLabel.textAlignment = .right
        } else if settings.clockPosition.hasSuffix("center") {
            clockStack.alignment = .center
            clockLabel.textAlignment = .center
            dateLabel.textAlignment = .center
        } else {
            clockStack.alignment = .leading
            clockLabel.textAlignment = .left
            dateLabel.textAlignment = .left
        }
        weatherLabel.textAlignment = clockLabel.textAlignment
        weatherNoteLabel.textAlignment = clockLabel.textAlignment
        updateClockGeometry()
    }

    private func applyBrightness() {
        guard let brightness = settings.brightness else {
            restoreBrightness()
            return
        }
        if originalBrightness == nil {
            originalBrightness = UIScreen.main.brightness
        }
        UIScreen.main.brightness = CGFloat(min(max(brightness, 0), 1))
    }

    func reloadPlaybackSettingsFromStore() {
        settingsReloadTask?.cancel()
        let requestedFrameID = frameID
        settingsReloadTask = Task { [weak self] in
            guard let self,
                  let bundle = try? await environment.frameManager.framePlaybackBundle(frameID: frameID) else { return }
            guard !Task.isCancelled, frameID == requestedFrameID else { return }
            let updated = PlayerSettings.parse(json: bundle.settingsJSON)
            let musicChanged = updated.music != settings.music
            settings = updated
            applyBrightness()
            updateClockVisibility()
            updateClock()
            updateStateChrome()
            if musicChanged {
                if controllerState == PlaybackController.paused
                    || controllerState == PlaybackController.resting
                    || controllerState == PlaybackController.suspended {
                    musicPlayer.stop()
                } else {
                    startMusicIfNeeded()
                }
            } else if controllerState == PlaybackController.holding
                || controllerState == PlaybackController.transitioning {
                resumeOrStartMusic()
            }
        }
    }

    private func restoreBrightness() {
        guard let originalBrightness else { return }
        UIScreen.main.brightness = originalBrightness
        self.originalBrightness = nil
    }

    private func buildControls() {
        configure(controlButton: previousButton, symbol: "backward.fill", labelKey: "player.previous", action: #selector(handlePrevious))
        configure(controlButton: pauseButton, symbol: "pause.fill", labelKey: "player.pause", action: #selector(handlePauseResume))
        configure(controlButton: nextButton, symbol: "forward.fill", labelKey: "player.next", action: #selector(handleNext))
        configure(controlButton: moreButton, symbol: "ellipsis", labelKey: "player.more", action: #selector(handleMore))
        configure(controlButton: exitButton, symbol: "xmark", labelKey: "player.exit", action: #selector(handleExit))

        let stack = UIStackView(arrangedSubviews: [
            previousButton, pauseButton, nextButton, moreButton, exitButton,
        ])
        stack.axis = .horizontal
        stack.spacing = ThemeMetrics.space4
        stack.translatesAutoresizingMaskIntoConstraints = false

        GlassSurfaceView.install(in: controlsCapsule, onPhoto: true)
        controlsCapsule.alpha = 1
        controlsCapsule.translatesAutoresizingMaskIntoConstraints = false
        controlsCapsule.addSubview(stack)
        if UIAccessibility.isReduceTransparencyEnabled {
            controlsCapsule.alpha = 1
        }
        view.addSubview(controlsCapsule)
        controlsCapsule.accessibilityLabel = L10n.string("a11y.player_controls")
        let center = controlsCapsule.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor)
        controlsCenterConstraint = center

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: controlsCapsule.topAnchor, constant: ThemeMetrics.space8),
            stack.bottomAnchor.constraint(
                equalTo: controlsCapsule.bottomAnchor,
                constant: -ThemeMetrics.space8
            ),
            stack.leadingAnchor.constraint(
                equalTo: controlsCapsule.leadingAnchor,
                constant: ThemeMetrics.space16
            ),
            stack.trailingAnchor.constraint(
                equalTo: controlsCapsule.trailingAnchor,
                constant: -ThemeMetrics.space16
            ),
            center,
            controlsCapsule.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 4),
            controlsCapsule.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -4),
            controlsCapsule.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                constant: -ThemeMetrics.space24
            ),
        ])
        controlsCapsule.layoutIfNeeded()
    }

    private func configure(controlButton button: UIButton, symbol: String, labelKey: String, action: Selector) {
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.tintColor = ThemeColor.textOnPhoto
        button.accessibilityLabel = L10n.string(labelKey)
        button.addTarget(self, action: action, for: .touchUpInside)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: ThemeMetrics.touchTarget),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: ThemeMetrics.touchTarget),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        controlsCapsule.layer.cornerRadius = controlsCapsule.bounds.height / 2
        let safe = view.safeAreaLayoutGuide.layoutFrame
        var offset: CGFloat = 0
        if #available(iOS 27.1, *) {
            for region in view.reservedRegions(kind: .division) where region.isActive {
                let fold = region.frame
                guard fold.height >= safe.height * 0.5, fold.minX > safe.minX, fold.maxX < safe.maxX else { continue }
                let leading = fold.minX - safe.minX
                let trailing = safe.maxX - fold.maxX
                if max(leading, trailing) >= controlsCapsule.bounds.width + 8 {
                    let center = leading >= trailing ? safe.minX + leading / 2 : fold.maxX + trailing / 2
                    offset = center - safe.midX
                }
                break
            }
        }
        if controlsCenterConstraint?.constant != offset { controlsCenterConstraint?.constant = offset }
        updateClockGeometry()
        videoLayer?.frame = view.bounds
    }

    private func buildOverlays() {
        let safeLabel = UILabel()
        safeLabel.text = L10n.string("player.revoked_fallback")
        safeLabel.font = ThemeFont.body()
        safeLabel.adjustsFontForContentSizeCategory = true
        safeLabel.textColor = ThemeColor.textPrimary
        safeLabel.textAlignment = .center
        safeLabel.numberOfLines = 0
        safeOverlay.axis = .vertical
        safeOverlay.alignment = .center
        safeOverlay.spacing = ThemeMetrics.space16
        safeOverlay.addArrangedSubview(safeLabel)
        safeOverlay.isHidden = true
        safeOverlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(safeOverlay)

        let emptyTitle = UILabel()
        emptyTitle.text = L10n.string("player.empty_title")
        emptyTitle.font = ThemeFont.heading()
        emptyTitle.adjustsFontForContentSizeCategory = true
        emptyTitle.textColor = ThemeColor.textPrimary
        emptyTitle.textAlignment = .center
        emptyTitle.numberOfLines = 0
        emptyTitle.accessibilityTraits.insert(.header)
        let emptyBody = UILabel()
        emptyBody.text = AIText.value(
            "Choose other photos, or retry after your NAS is available.",
            "可以重新选片，或在 NAS 恢复连接后重试。"
        )
        emptyBody.font = ThemeFont.body()
        emptyBody.adjustsFontForContentSizeCategory = true
        emptyBody.textColor = ThemeColor.textSecondary
        emptyBody.textAlignment = .center
        emptyBody.numberOfLines = 0
        let chooseButton = ActionButton(titleKey: "player.empty_action_choose", style: .primary)
        chooseButton.addTarget(self, action: #selector(handleEmptyChoose), for: .touchUpInside)
        let retryButton = ActionButton(titleKey: "common.retry", style: .secondary)
        retryButton.addTarget(self, action: #selector(handleEmptyRetry), for: .touchUpInside)
        let backButton = ActionButton(titleKey: "common.back", style: .secondary)
        backButton.addTarget(self, action: #selector(handleExit), for: .touchUpInside)
        let recoveryActions = UIStackView(arrangedSubviews: [backButton, retryButton])
        recoveryActions.spacing = ThemeMetrics.space8
        recoveryActions.distribution = .fillEqually
        emptyOverlay.axis = .vertical
        emptyOverlay.alignment = .center
        emptyOverlay.spacing = ThemeMetrics.space16
        emptyOverlay.addArrangedSubview(emptyTitle)
        emptyOverlay.addArrangedSubview(emptyBody)
        emptyOverlay.addArrangedSubview(chooseButton)
        emptyOverlay.addArrangedSubview(recoveryActions)
        emptyOverlay.isHidden = true
        emptyOverlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyOverlay)

        restingScreen.backgroundColor = ThemeColor.restSurface
        restingScreen.isHidden = true
        restingScreen.translatesAutoresizingMaskIntoConstraints = false
        restingScreen.isAccessibilityElement = false
        restStack.isAccessibilityElement = false
        restingScreen.accessibilityLabel = L10n.string("player.resting_title")
        restingScreen.accessibilityHint = L10n.string("player.resting_resume")
        restingScreen.accessibilityTraits = [.button]
        let restTap = UITapGestureRecognizer(target: self, action: #selector(handleRestingResume))
        restingScreen.addGestureRecognizer(restTap)
        restDateLabel.font = ThemeFont.heading()
        restDateLabel.adjustsFontForContentSizeCategory = true
        restDateLabel.textColor = ThemeColor.textOnPhoto
        restDateLabel.textAlignment = .center
        flipClock.translatesAutoresizingMaskIntoConstraints = false
        flipClock.isAccessibilityElement = true
        flipClock.accessibilityTraits = [.button]
        flipClock.accessibilityHint = L10n.string("player.resting_resume")
        restWeatherLabel.font = ThemeFont.body()
        restWeatherLabel.adjustsFontForContentSizeCategory = true
        restWeatherLabel.textColor = ThemeColor.textOnPhoto
        restWeatherLabel.textAlignment = .center
        restWeatherLabel.isHidden = true
        restStack.axis = .vertical
        restStack.alignment = .center
        restStack.spacing = ThemeMetrics.space16
        restStack.addArrangedSubview(restDateLabel)
        restStack.addArrangedSubview(flipClock)
        restStack.addArrangedSubview(restWeatherLabel)
        restStack.translatesAutoresizingMaskIntoConstraints = false
        restingScreen.addSubview(restStack)
        let flipHeight = flipClock.heightAnchor.constraint(equalToConstant: 180)
        flipHeight.priority = .defaultLow
        NSLayoutConstraint.activate([
            restStack.centerXAnchor.constraint(equalTo: restingScreen.centerXAnchor),
            restStack.centerYAnchor.constraint(equalTo: restingScreen.centerYAnchor),
            restStack.topAnchor.constraint(greaterThanOrEqualTo: restingScreen.safeAreaLayoutGuide.topAnchor),
            restStack.bottomAnchor.constraint(lessThanOrEqualTo: restingScreen.safeAreaLayoutGuide.bottomAnchor),
            restStack.leadingAnchor.constraint(
                equalTo: restingScreen.leadingAnchor,
                constant: ThemeMetrics.contentInset
            ),
            restStack.trailingAnchor.constraint(
                equalTo: restingScreen.trailingAnchor,
                constant: -ThemeMetrics.contentInset
            ),
            restWeatherLabel.widthAnchor.constraint(equalTo: restStack.widthAnchor),
            flipClock.widthAnchor.constraint(equalTo: restStack.widthAnchor),
            flipClock.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            flipClock.heightAnchor.constraint(
                lessThanOrEqualTo: restingScreen.heightAnchor,
                multiplier: 0.28
            ),
            flipHeight,
        ])
        view.addSubview(restingScreen)
        NSLayoutConstraint.activate([
            restingScreen.topAnchor.constraint(equalTo: view.topAnchor),
            restingScreen.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            restingScreen.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            restingScreen.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        for overlay in [safeOverlay, emptyOverlay] {
            NSLayoutConstraint.activate([
                overlay.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
                overlay.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
                overlay.leadingAnchor.constraint(
                    greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor,
                    constant: ThemeMetrics.contentInset
                ),
                overlay.trailingAnchor.constraint(
                    lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                    constant: -ThemeMetrics.contentInset
                ),
            ])
        }
    }

    private func updateStateChrome() {
        let isResting = controllerState == PlaybackController.resting
        let isEmpty = controllerState == PlaybackController.empty
            || controllerState == PlaybackController.failed
        restingScreen.isHidden = !isResting
        if isResting {
            updateRestClock()
            applyRestDisplayMode()
            startRestClockTicker()
        } else {
            restClockTask?.cancel()
            restClockTask = nil
        }
        emptyOverlay.isHidden = !isEmpty
        safeOverlay.isHidden = !safeImageShown || isEmpty
        if isResting {
            view.backgroundColor = ThemeColor.restSurface
        } else {
            view.backgroundColor = ThemeColor.canvas
        }
        let chromeHidden = isResting || isEmpty || safeImageShown
        controlsCapsule.isHidden = chromeHidden
        if !chromeHidden, !controlsPresented {
            showControls()
            controlsPresented = true
        }
        clockLabel.superview?.isHidden = chromeHidden
        noticeLabel.isHidden = (!skippedAny && holidayNoticeText == nil) || chromeHidden
        singleNoticeLabel.isHidden = queue.count != 1 || chromeHidden
        frontImageView.isAccessibilityElement = !queue.isEmpty
        frontImageView.accessibilityLabel = queue.isEmpty
            ? nil
            : FormatStrings.string("a11y.current_photo", index + 1, queue.count)
        ScreenWakeOwner.shared.set(wakeOwner, enabled: idleTimerShouldBeDisabled())
        if controllerState == PlaybackController.paused {
            pauseButton.setImage(UIImage(systemName: "play.fill"), for: .normal)
            pauseButton.accessibilityLabel = L10n.string("player.play")
        } else {
            pauseButton.setImage(UIImage(systemName: "pause.fill"), for: .normal)
            pauseButton.accessibilityLabel = L10n.string("player.pause")
        }
    }

    private func showEmptyOverlay() {
        controllerState = PlaybackController.empty
        updateStateChrome()
    }

    private func idleTimerShouldBeDisabled() -> Bool {
        switch controllerState {
        case PlaybackController.holding, PlaybackController.transitioning, PlaybackController.preparing,
             PlaybackController.resting:
            return true
        case PlaybackController.paused:
            return settings.keepAwakeWhenPaused
        default:
            return false
        }
    }

    @objc private func handleTap() {
        if controllerState == PlaybackController.resting {
            handleRestingResume()
            return
        }
        if controlsCapsule.isHidden { return }
        if controlsCapsule.alpha > 0 {
            controlsHideTask?.cancel()
            controlsCapsule.alpha = 0
            updateClockGeometry()
        } else {
            showControls()
        }
    }

    private func showControls() {
        controlsCapsule.alpha = 1
        updateClockGeometry()
        scheduleControlsHide()
    }

    private func scheduleControlsHide() {
        controlsHideTask?.cancel()
        guard !UIAccessibility.isVoiceOverRunning else { return }
        controlsHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.controlsHideDelayNanos)
            guard !Task.isCancelled else { return }
            guard let self, !controlsCapsule.isHidden, controlsCapsule.alpha > 0 else { return }
            UIView.animate(withDuration: RootTransition.crossfadeDuration) {
                self.controlsCapsule.alpha = 0
                self.updateClockGeometry()
                self.view.layoutIfNeeded()
            }
        }
    }

    @objc private func handlePrevious() {
        dispatch(PlaybackEvent(type: "user_prev"))
        showControls()
    }

    @objc private func handleNext() {
        dispatch(PlaybackEvent(type: "user_next"))
        showControls()
    }

    @objc private func handlePauseResume() {
        if controllerState == PlaybackController.paused {
            dispatch(PlaybackEvent(type: "user_resume"))
            if !currentIsVideo() {
                scheduleHoldTimer()
            }
            videoPlayer?.play()
            resumeOrStartMusic()
        } else {
            dispatch(PlaybackEvent(type: "user_pause"))
            videoPlayer?.pause()
            musicPlayer.pause()
        }
        showControls()
    }

    @objc private func handleMore() {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(
            title: L10n.string("frames.playback_settings"),
            style: .default,
            handler: { [weak self] _ in self?.openPlaybackSettings() }
        ))
        sheet.addAction(UIAlertAction(
            title: L10n.string("player.remove_current"),
            style: .destructive,
            handler: { [weak self] _ in self?.removeCurrent() }
        ))
        sheet.addAction(UIAlertAction(
            title: L10n.string("player.exit"),
            style: .default,
            handler: { [weak self] _ in self?.exitPlayer() }
        ))
        sheet.addAction(UIAlertAction(
            title: L10n.string("common.cancel"),
            style: .cancel
        ))
        sheet.popoverPresentationController?.sourceView = moreButton
        present(sheet, animated: true)
    }

    @objc private func handleExit() {
        exitPlayer()
    }

    private func removeCurrent() {
        guard index < queue.count else { return }
        let assetID = queue[index]
        Task { [weak self] in
            guard let self else { return }
            let baseVersion = (try? await environment.frames.latestSelectionVersion(frameID: frameID)) ?? selectionVersion
            let addExclude = MediaReference(runtimeID: assetID).selection
            var result = try? await environment.frames.save(
                frameID: frameID,
                baseVersion: baseVersion,
                addExcludes: [addExclude]
            )
            if case .conflict = result {
                let refresh = try? await environment.frames.latestSelectionVersion(frameID: frameID)
                if let refreshed = refresh {
                    selectionVersion = refreshed
                    result = try? await environment.frames.save(
                        frameID: frameID,
                        baseVersion: refreshed,
                        addExcludes: [addExclude]
                    )
                }
            }
            if case .ok(let newVersion, _, _, _) = result {
                selectionVersion = newVersion
            }
            dispatch(PlaybackEvent(type: "selection_changed"))
        }
    }

    private func openPlaybackSettings() {
        musicPlayer.pause()
        let settings = PlaybackSettingsViewController(environment: environment, frameID: frameID)
        settings.modalPresentationStyle = .fullScreen
        present(settings, animated: true)
    }

    private func stopPlaybackTasks() {
        weatherRenderGeneration += 1
        holdTask?.cancel()
        transitionWatchdog?.cancel()
        workTask?.cancel()
        clockTask?.cancel()
        restTask?.cancel()
        holidayTask?.cancel()
        holidayNoticeTask?.cancel()
        weatherTask?.cancel()
        controlsHideTask?.cancel()
        frameChangeTask?.cancel()
        foregroundTask?.cancel()
        settingsReloadTask?.cancel()
        restClockTask?.cancel()
    }

    private func exitPlayer() {
        stopPlaybackTasks()
        musicPlayer.stop()
        clearTextures()
        restoreBrightness()
        ScreenWakeOwner.shared.set(wakeOwner, enabled: false)
        dismiss(animated: true)
    }

    @objc private func handleBackground() {
        foregroundTask?.cancel()
        settingsReloadTask?.cancel()
        musicPlayingBeforeBackground = musicPlayer.isPlaying
        musicPlayer.stop()
        videoPlayingBeforeBackground = videoPlayer != nil && videoPlayer?.rate != 0
        videoPlayer?.pause()
        dispatch(PlaybackEvent(type: "app_background"))
        restoreBrightness()
    }

    @objc private func handleForeground() {
        applyBrightness()
        checkRevocation()
        foregroundTask?.cancel()
        let requestedFrameID = frameID
        foregroundTask = Task { [weak self] in
            guard let self else { return }
            let current = (try? await environment.frameManager.framePlaybackBundle(frameID: frameID))
            guard !Task.isCancelled, frameID == requestedFrameID else { return }
            let intact = current.map {
                $0.selectionVersion == selectionVersion && !$0.settingsJSON.isEmpty
            } ?? false
            dispatch(PlaybackEvent(type: "app_foreground", queueIntact: intact))
            evaluateRestWindow()
            if musicPlayingBeforeBackground {
                musicPlayingBeforeBackground = false
                if controllerState == PlaybackController.resting {
                    musicPausedForRest = true
                } else if controllerState != PlaybackController.paused {
                    startMusicIfNeeded()
                }
            }

            if controllerState == PlaybackController.holding {
                if currentIsVideo() {
                    if videoPlayingBeforeBackground {
                        videoPlayingBeforeBackground = false
                        videoPlayer?.play()
                    }
                } else {
                    scheduleHoldTimer()
                }
            }
        }
    }

    @objc private func handleRestingResume() {
        skipRestOnce = true
        dispatch(PlaybackEvent(type: "user_tap"))
    }

    @objc private func handleEmptyChoose() {
        guard presentedViewController == nil else { return }
        let editor = FrameEditViewController(environment: environment, frameID: frameID)
        editor.modalPresentationStyle = .fullScreen
        present(editor, animated: true)
    }

    @objc private func handleEmptyRetry() {
        guard presentedViewController == nil else { return }
        if controllerState == PlaybackController.failed {
            dispatch(PlaybackEvent(type: "user_retry"))
        } else {
            rebuildQueue(keepIndex: true)
        }
    }

    private static func cursorJSON(queue: [String], index: Int) -> String {
        guard let data = try? JSONSerialization.data(
            withJSONObject: ["queue": queue, "index": index],
            options: [.sortedKeys]
        ) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func parseCursor(_ json: String) -> (queue: [String], index: Int)? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let queue = object["queue"] as? [String] else { return nil }
        return (queue, object["index"] as? Int ?? 0)
    }

    private static func solidBackgroundColor(for solid: String) -> UIColor {
        switch solid {
        case "black":
            return ThemeColor.restSurface
        default:
            return ThemeColor.canvas
        }
    }

    private static func color(fromHex hex: String) -> UIColor? {
        var raw = hex
        if raw.hasPrefix("#") { raw.removeFirst() }
        guard raw.count == 6, let value = UInt32(raw, radix: 16) else { return nil }
        return UIColor(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}

final class WeatherTextView: UIView {
    let placeLabel = UILabel()
    let conditionLabel = UILabel()
    private var fullPlace = ""
    private var rowAlignment: NSTextAlignment = .natural
    private var fullCondition: NSAttributedString?

    override init(frame: CGRect) {
        super.init(frame: frame)
        [placeLabel, conditionLabel].forEach {
            $0.numberOfLines = 1
            $0.lineBreakMode = .byTruncatingTail
            $0.isAccessibilityElement = false
            addSubview($0)
        }
        setContentCompressionResistancePriority(.required, for: .vertical)
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    var font: UIFont! {
        get { conditionLabel.font }
        set { placeLabel.font = newValue; conditionLabel.font = newValue; refreshLayout() }
    }

    var textColor: UIColor! {
        get { conditionLabel.textColor }
        set { placeLabel.textColor = newValue; conditionLabel.textColor = newValue }
    }

    var adjustsFontForContentSizeCategory: Bool {
        get { conditionLabel.adjustsFontForContentSizeCategory }
        set { placeLabel.adjustsFontForContentSizeCategory = newValue; conditionLabel.adjustsFontForContentSizeCategory = newValue }
    }

    var textAlignment: NSTextAlignment {
        get { rowAlignment }
        set { rowAlignment = newValue; setNeedsLayout() }
    }

    var text: String? {
        get { fullCondition?.string }
        set { fullCondition = newValue.map { NSAttributedString(string: $0) }; conditionLabel.attributedText = fullCondition; updateAccessibility(); refreshLayout() }
    }

    var attributedText: NSAttributedString? {
        get { fullCondition }
        set { fullCondition = newValue?.copy() as? NSAttributedString; conditionLabel.attributedText = fullCondition; updateAccessibility(); refreshLayout() }
    }

    override var intrinsicContentSize: CGSize {
        let place = placeLabel.isHidden ? CGSize.zero : placeLabel.intrinsicContentSize
        let condition = measured(fullCondition)
        return CGSize(width: max(0, place.width) + max(0, condition.width) + (place.width > 0 && condition.width > 0 ? ThemeMetrics.space8 : 0),
                      height: max(place.height, condition.height, 0))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let placeSize = placeLabel.isHidden ? CGSize.zero : placeLabel.intrinsicContentSize
        let placeFull = max(0, placeSize.width)
        let fullSize = measured(fullCondition)
        let gap = placeFull > 0 && fullSize.width > 0 ? min(ThemeMetrics.space8, bounds.width) : 0
        let available = max(0, bounds.width - gap)
        let placeFloor = min(placeFull, 44, available)
        let display = conditionContent(available: max(0, available - placeFloor))
        conditionLabel.attributedText = display.text
        conditionLabel.lineBreakMode = display.temperatureOnly ? .byClipping : .byTruncatingTail
        let conditionSize = measured(display.text)
        let conditionFull = conditionSize.width
        let conditionFloor = min(display.minimum, available)
        var conditionWidth = min(conditionFull, available, max(conditionFloor, placeFull > 0 ? available / 2 : available))
        let placeWidth = min(placeFull, max(0, available - conditionWidth))
        conditionWidth = min(conditionFull, max(0, available - placeWidth))
        let width = placeWidth + conditionWidth + gap
        let origin: CGFloat
        switch rowAlignment {
        case .center: origin = max(0, (bounds.width - width) / 2)
        case .right: origin = max(0, bounds.width - width)
        default: origin = 0
        }
        placeLabel.frame = CGRect(x: origin, y: (bounds.height - max(0, placeSize.height)) / 2,
                                  width: placeWidth, height: max(0, placeSize.height))
        conditionLabel.frame = CGRect(x: origin + placeWidth + gap, y: (bounds.height - max(0, conditionSize.height)) / 2,
                                      width: conditionWidth, height: max(0, conditionSize.height))
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        refreshLayout()
    }

    func setPlace(_ text: String) {
        fullPlace = text
        placeLabel.text = text.isEmpty ? nil : "\u{2068}\(text)\u{2069}"
        placeLabel.isHidden = text.isEmpty
        updateAccessibility()
        refreshLayout()
    }

    private func measured(_ content: NSAttributedString?) -> CGSize {
        guard let content, content.length > 0 else { return .zero }
        let measured = NSMutableAttributedString(string: content.string, attributes: [.font: conditionLabel.font ?? UIFont.systemFont(ofSize: 17)])
        content.enumerateAttributes(in: NSRange(location: 0, length: content.length)) { attributes, range, _ in
            measured.addAttributes(attributes, range: range)
        }
        let size = measured.size()
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    private func conditionContent(available: CGFloat) -> (text: NSAttributedString?, minimum: CGFloat, temperatureOnly: Bool) {
        guard let fullCondition,
              let range = fullCondition.string.range(of: #"[+−-]?\d+(?:[.,]\d+)?\s*[°℃℉](?:[CF])?"#, options: .regularExpression) else {
            return (fullCondition, 0, false)
        }
        let temperature = NSRange(range, in: fullCondition.string)
        let prefixLength = temperature.location + temperature.length
        let prefix = fullCondition.attributedSubstring(from: NSRange(location: 0, length: prefixLength))
        let hasDescription = prefixLength < fullCondition.length
        let ellipsis = NSAttributedString(string: "…", attributes: prefix.attributes(at: max(0, prefix.length - 1), effectiveRange: nil))
        let minimum = measured(prefix).width + (hasDescription ? measured(ellipsis).width : 0)
        guard measured(fullCondition).width > available, minimum > available else {
            return (fullCondition, minimum, false)
        }
        if measured(prefix).width > available, temperature.location > 0 {
            let temperatureText = fullCondition.attributedSubstring(from: temperature)
            return (temperatureText, measured(temperatureText).width, true)
        }
        return (prefix, measured(prefix).width, true)
    }

    private func refreshLayout() {
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func updateAccessibility() {
        accessibilityLabel = [fullPlace, fullCondition?.string ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
