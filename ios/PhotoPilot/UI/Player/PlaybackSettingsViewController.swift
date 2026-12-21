import UIKit

final class PlaybackSettingsViewController: UIViewController, UITextFieldDelegate {
    private static let holdPresets = [5, 10, 15, 30, 60]
    private static let transitionWireValues = [
        PlaybackTiming.transitionNone,
        PlaybackTiming.transitionRandom,
        PlaybackTiming.transitionCrossfade,
        PlaybackTiming.transitionSlide,
        PlaybackTiming.transitionWipe,
        PlaybackTiming.transitionZoom,
        PlaybackTiming.transitionRipple,
        PlaybackTiming.transitionDepth,
        PlaybackTiming.transitionDiagonal,
    ]
    private static let transitionTitleKeys = [
        "playback.transition_none",
        "playback.transition_random",
        "playback.transition_crossfade",
        "playback.transition_slide",
        "playback.transition_wipe",
        "playback.transition_zoom",
        "playback.transition_ripple",
        "playback.transition_depth",
        "playback.transition_diagonal",
    ]
    private static let fitWireValues = ["fit_blur", "fit_color", "fill_crop"]
    private static let solidWireValues = ["", "black", "warm_white"]
    private static let positionWireValues = [
        "top_leading", "top_center", "top_trailing",
        "bottom_leading", "bottom_center", "bottom_trailing",
    ]
    private static let positionTitleKeys = [
        "playback.position_top_leading",
        "playback.position_top_center",
        "playback.position_top_trailing",
        "playback.position_bottom_leading",
        "playback.position_bottom_center",
        "playback.position_bottom_trailing",
    ]
    private static let orderWireValues = [
        PlaybackQueue.orderCapturedAsc,
        PlaybackQueue.orderRandom,
        PlaybackQueue.orderManual,
    ]
    private static let qualityWireValues = ["auto", "balanced", "low"]
    private static let restDisplayWireValues = ["dim", "clock", "clock_weather", "black"]
    private static let restDisplayTitleKeys = [
        "settings.rest_display_dim",
        "settings.rest_display_clock",
        "settings.rest_display_clock_weather",
        "settings.rest_display_black",
    ]

    private let environment: AppEnvironment
    private let frameID: String
    private let loader: ThumbnailLoader
    private let playerLoader: PlayerImageLoader

    private var originalSettings: [String: Any] = [:]
    private var originalOrderMode = PlaybackQueue.orderCapturedAsc
    private var previewImage: UIImage?
    private var previewImageNext: UIImage?
    private var previewTask: Task<Void, Never>?
    private var settingsLoaded = false
    private var previewStorageMode = FrameStorageMode.local
    private var previewRenderTask: Task<Void, Never>?
    private var previewRenderGeneration = 0
    private let previewCacheID = UUID().uuidString
    private var dirty = false

    private let previewBackground = UIImageView()
    private let previewDim = UIView()
    private let previewImageView = UIImageView()
    private let demoImageView = UIImageView()
    private let previewContainer = UIView()
    private var isDemoRunning = false
    private let holdSegmented = UISegmentedControl()
    private let customField = UITextField()
    private let unitSegmented = UISegmentedControl()
    private let holdErrorLabel = UILabel()
    private var transitionIndex = 1
    private let transitionMenuButton = MenuFieldButton.makeMenuButton()
    private let durationSlider = UISlider()
    private let durationValueLabel = UILabel()
    private let durationDisabledLabel = UILabel()
    private let reduceMotionLabel = UILabel()
    private var fitIndex = 0
    private let fitOptionButtons = [
        ActionButton(titleKey: "playback.fit_blur", style: .secondary),
        ActionButton(titleKey: "playback.fit_color", style: .secondary),
        ActionButton(titleKey: "playback.fill_crop", style: .secondary),
    ]
    private let solidSegmented = UISegmentedControl()
    private let cropWarningLabel = UILabel()
    private let clockSwitch = UISwitch()
    private let dateSwitch = UISwitch()
    private var positionIndex = 3
    private let positionMenuButton = MenuFieldButton.makeMenuButton()
    private let hourSegmented = UISegmentedControl()
    private let orderSegmented = UISegmentedControl()
    private let orderHintLabel = UILabel()
    private let brightnessSegmented = UISegmentedControl()
    private let brightnessSlider = UISlider()
    private var originalScreenBrightness: CGFloat?
    private var brightnessPreviewApplied = false
    private let keepAwakeSwitch = UISwitch()
    private let restSwitch = UISwitch()
    private let restStartPicker = UIDatePicker()
    private let restEndPicker = UIDatePicker()
    private let restErrorLabel = UILabel()
    private var restStartRow = UIView()
    private var restEndRow = UIView()
    private var restDisplayIndex = 1
    private let restDisplayMenuButton = MenuFieldButton.makeMenuButton()
    private var restDisplayRow = UIView()
    private let weatherNoticeLabel = UILabel()
    private let weatherNoticeButton = ActionButton(titleKey: "weather.enable_and_choose_city", style: .secondary)
    private var weatherNoticeRow = UIView()
    private let qualitySegmented = UISegmentedControl()
    private var musicSelection = MusicSelection()
    private let musicButton = MenuFieldButton(type: .system)
    private let formStack = UIStackView()

    init(environment: AppEnvironment, frameID: String) {
        self.environment = environment
        self.frameID = frameID
        self.loader = ThumbnailLoader(originalsRoot: environment.originalsRootURL, media: environment.remoteMedia)
        self.playerLoader = PlayerImageLoader(originalsRoot: environment.originalsRootURL)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateFoldFormSafeArea()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        enableEdgeSwipeBack { [weak self] in self?.handleBack() }
        view.backgroundColor = ThemeColor.canvas
        buildLayout()
        enableKeyboardDismissal()
        NotificationCenter.default.addObserver(self, selector: #selector(previewMediaChanged), name: .remoteMediaChanged, object: nil)
        load()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if settingsLoaded { loadPreview() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        previewTask?.cancel()
        previewTask = nil
        clearPreview()
    }

    private func clearPreview() {
        previewRenderTask?.cancel()
        previewRenderTask = nil
        previewRenderGeneration &+= 1
        previewImage = nil
        previewImageNext = nil
        for image in [previewImageView, demoImageView, previewBackground] {
            image.layer.removeAllAnimations()
            image.image = nil
        }
        demoImageView.alpha = 0
        isDemoRunning = false
        previewBackground.backgroundColor = ThemeColor.canvas
    }

    @objc private func previewMediaChanged(_ notification: Notification) {
        if notification.userInfo?["revoked"] as? Bool == true {
            previewTask?.cancel()
            clearPreview()
        }
        if viewIfLoaded?.window != nil { loadPreview() }
    }

    @objc private func openPhotoStorage() {
        let navigation = UINavigationController(rootViewController: FrameStorageViewController(environment: environment, frameID: frameID))
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }

    private func buildLayout() {
        let backButton = ActionButton(titleKey: "common.back", style: .secondary)
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        let titleLabel = UILabel()
        titleLabel.text = L10n.string("playback.title")
        titleLabel.font = ThemeFont.heading()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = ThemeColor.textPrimary
        titleLabel.accessibilityTraits.insert(.header)
        let topBar = UIStackView(arrangedSubviews: [backButton, titleLabel, UIView()])
        topBar.axis = .horizontal
        topBar.alignment = .center
        topBar.spacing = ThemeMetrics.space12
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        formStack.axis = .vertical
        formStack.spacing = ThemeMetrics.space12
        formStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(formStack)
        view.addSubview(scrollView)
        let storageButton = UIButton(type: .system)
        storageButton.setTitle(AIText.value("Photo storage and offline playback", "照片存储与离线播放"), for: .normal)
        storageButton.titleLabel?.font = ThemeFont.body()
        storageButton.titleLabel?.adjustsFontForContentSizeCategory = true
        storageButton.titleLabel?.numberOfLines = 0
        storageButton.accessibilityIdentifier = "playback.storage"
        storageButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ThemeMetrics.touchTarget).isActive = true
        storageButton.addTarget(self, action: #selector(openPhotoStorage), for: .touchUpInside)
        formStack.addArrangedSubview(storageButton)

        let cancelButton = ActionButton(titleKey: "common.cancel", style: .secondary)
        cancelButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        let saveButton = ActionButton(titleKey: "common.save", style: .primary)
        saveButton.addTarget(self, action: #selector(handleSave), for: .touchUpInside)
        let bottomBar = UIStackView(arrangedSubviews: [cancelButton, saveButton])
        bottomBar.axis = .horizontal
        bottomBar.distribution = .fillEqually
        bottomBar.spacing = ThemeMetrics.space12
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomBar)

        let readable = formStack.widthAnchor.constraint(
            lessThanOrEqualToConstant: ThemeMetrics.bodyMaxWidth
        )
        let fillWidth = formStack.widthAnchor.constraint(
            equalTo: scrollView.frameLayoutGuide.widthAnchor,
            constant: -2 * ThemeMetrics.contentInsetCompact
        )
        fillWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.topAnchor,
                constant: ThemeMetrics.space8
            ),
            topBar.leadingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.leadingAnchor,
                constant: ThemeMetrics.contentInsetCompact
            ),
            topBar.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor,
                constant: -ThemeMetrics.contentInsetCompact
            ),
            scrollView.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: ThemeMetrics.space8),
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            formStack.topAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.topAnchor,
                constant: ThemeMetrics.space8
            ),
            formStack.bottomAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.bottomAnchor,
                constant: -ThemeMetrics.space24
            ),
            formStack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            formStack.leadingAnchor.constraint(
                greaterThanOrEqualTo: scrollView.frameLayoutGuide.leadingAnchor,
                constant: ThemeMetrics.contentInset
            ),
            formStack.trailingAnchor.constraint(
                lessThanOrEqualTo: scrollView.frameLayoutGuide.trailingAnchor,
                constant: -ThemeMetrics.contentInset
            ),
            readable,
            fillWidth,
            bottomBar.leadingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.leadingAnchor,
                constant: ThemeMetrics.contentInset
            ),
            bottomBar.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor,
                constant: -ThemeMetrics.contentInset
            ),
            bottomBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])

        buildForm()
    }

    private func buildForm() {
        formStack.addArrangedSubview(makeSectionLabel(key: "playback.preview"))
        previewBackground.contentMode = .scaleAspectFill
        previewBackground.clipsToBounds = true
        previewDim.backgroundColor = ThemeColor.restSurface
            .withAlphaComponent(PlayerViewController.blurDimOpacity)
        previewImageView.contentMode = .scaleAspectFit
        previewImageView.clipsToBounds = true
        previewContainer.clipsToBounds = true
        previewContainer.layer.cornerRadius = ThemeMetrics.radiusGroup
        previewContainer.backgroundColor = ThemeColor.panel
        demoImageView.contentMode = .scaleAspectFit
        demoImageView.clipsToBounds = true
        demoImageView.alpha = 0
        for subview in [previewBackground, previewDim, previewImageView, demoImageView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            previewContainer.addSubview(subview)
            NSLayoutConstraint.activate([
                subview.topAnchor.constraint(equalTo: previewContainer.topAnchor),
                subview.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
                subview.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
            ])
        }
        previewContainer.heightAnchor.constraint(
            equalToConstant: ThemeMetrics.gridCellMax
        ).isActive = true
        formStack.addArrangedSubview(previewContainer)
        let managePhotosButton = ActionButton(titleKey: "playback.manage_photos", style: .secondary)
        managePhotosButton.addTarget(self, action: #selector(handleManagePhotos), for: .touchUpInside)
        formStack.addArrangedSubview(managePhotosButton)

        formStack.addArrangedSubview(makeSectionLabel(key: "playback.hold_duration"))
        formStack.addArrangedSubview(makeHelpLabel(key: "playback.hold_duration_help"))
        configure(
            segmented: holdSegmented,
            items: Self.holdPresets.map { FormatStrings.string("format.seconds_short", $0) }
                + [L10n.string("common.custom")],
            action: #selector(handleControlChanged)
        )
        formStack.addArrangedSubview(holdSegmented)
        customField.placeholder = L10n.string("playback.hold_custom_title")
        customField.font = ThemeFont.body()
        customField.adjustsFontForContentSizeCategory = true
        customField.textColor = ThemeColor.textPrimary
        customField.borderStyle = .roundedRect
        customField.keyboardType = .numberPad
        customField.delegate = self
        customField.accessibilityLabel = L10n.string("playback.hold_custom_title")
        customField.addTarget(self, action: #selector(handleControlChanged), for: .editingChanged)
        configure(
            segmented: unitSegmented,
            items: [
                L10n.string("playback.unit_seconds"),
                L10n.string("playback.unit_minutes"),
            ],
            action: #selector(handleControlChanged)
        )
        let customRow = UIStackView(arrangedSubviews: [customField, unitSegmented])
        customRow.axis = .horizontal
        customRow.spacing = ThemeMetrics.space12
        customRow.distribution = .fillEqually
        formStack.addArrangedSubview(customRow)
        configureErrorLabel(holdErrorLabel)
        formStack.addArrangedSubview(holdErrorLabel)

        formStack.addArrangedSubview(makeSectionLabel(key: "playback.transition"))
        transitionMenuButton.contentHorizontalAlignment = .fill
        transitionMenuButton.showsMenuAsPrimaryAction = true
        transitionMenuButton.heightAnchor.constraint(
            greaterThanOrEqualToConstant: ThemeMetrics.touchTarget
        ).isActive = true
        applyTransitionIndex(transitionIndex)
        formStack.addArrangedSubview(transitionMenuButton)
        durationSlider.minimumValue = 0.2
        durationSlider.maximumValue = 3.0
        durationSlider.addTarget(self, action: #selector(handleDurationSlider), for: .valueChanged)
        durationSlider.accessibilityLabel = L10n.string("playback.transition_duration")
        let durationRow = UIStackView(arrangedSubviews: [durationSlider, durationValueLabel])
        durationRow.axis = .horizontal
        durationRow.spacing = ThemeMetrics.space12
        durationValueLabel.font = ThemeFont.meta()
        durationValueLabel.adjustsFontForContentSizeCategory = true
        durationValueLabel.textColor = ThemeColor.textSecondary
        durationValueLabel.setContentHuggingPriority(.required, for: .horizontal)
        formStack.addArrangedSubview(durationRow)
        durationDisabledLabel.text = L10n.string("playback.transition_duration_disabled")
        styleNoteLabel(durationDisabledLabel)
        formStack.addArrangedSubview(durationDisabledLabel)
        reduceMotionLabel.text = L10n.string("settings.reduce_motion_note")
        styleNoteLabel(reduceMotionLabel)
        formStack.addArrangedSubview(reduceMotionLabel)

        formStack.addArrangedSubview(makeSectionLabel(key: "playback.fit_mode"))
        for (index, button) in fitOptionButtons.enumerated() {
            button.tag = index
            button.addTarget(self, action: #selector(handleFitOption), for: .touchUpInside)
            formStack.addArrangedSubview(button)
        }
        configure(
            segmented: solidSegmented,
            items: [
                L10n.string("playback.solid_auto"),
                L10n.string("playback.solid_black"),
                L10n.string("playback.solid_warm_white"),
            ],
            action: #selector(handleFitChanged)
        )
        formStack.addArrangedSubview(solidSegmented)
        cropWarningLabel.text = L10n.string("playback.fit_crop_warning")
        styleNoteLabel(cropWarningLabel)
        cropWarningLabel.textColor = ThemeColor.statusWarning
        formStack.addArrangedSubview(cropWarningLabel)

        formStack.addArrangedSubview(makeSectionLabel(key: "playback.clock"))
        formStack.addArrangedSubview(makeSwitchRow(key: "playback.clock", toggle: clockSwitch))
        formStack.addArrangedSubview(makeSwitchRow(key: "playback.date", toggle: dateSwitch))
        formStack.addArrangedSubview(makeHelpLabel(key: "playback.overlay_position"))
        positionMenuButton.contentHorizontalAlignment = .fill
        positionMenuButton.heightAnchor.constraint(
            greaterThanOrEqualToConstant: ThemeMetrics.touchTarget
        ).isActive = true
        applyPositionIndex(positionIndex)
        formStack.addArrangedSubview(positionMenuButton)
        formStack.addArrangedSubview(makeHelpLabel(key: "playback.hour_format"))
        configure(
            segmented: hourSegmented,
            items: [
                L10n.string("settings.appearance_system"),
                L10n.string("playback.hour_12"),
                L10n.string("playback.hour_24"),
            ],
            action: #selector(handleControlChanged)
        )
        formStack.addArrangedSubview(hourSegmented)

        formStack.addArrangedSubview(makeSectionLabel(key: "playback.order"))
        configure(
            segmented: orderSegmented,
            items: [
                L10n.string("playback.order_captured"),
                L10n.string("playback.order_random"),
                L10n.string("playback.order_manual"),
            ],
            action: #selector(handleOrderChanged)
        )
        formStack.addArrangedSubview(orderSegmented)
        orderHintLabel.text = L10n.string("order.manual_hint")
        styleNoteLabel(orderHintLabel)
        formStack.addArrangedSubview(orderHintLabel)

        formStack.addArrangedSubview(makeSectionLabel(key: "playback.brightness"))
        configure(
            segmented: brightnessSegmented,
            items: [
                L10n.string("settings.appearance_system"),
                L10n.string("common.custom"),
            ],
            action: #selector(handleBrightnessModeChanged)
        )
        formStack.addArrangedSubview(brightnessSegmented)
        brightnessSlider.minimumValue = 0
        brightnessSlider.maximumValue = 1
        brightnessSlider.addTarget(self, action: #selector(handleBrightnessSliderChanged), for: .valueChanged)
        brightnessSlider.accessibilityLabel = L10n.string("playback.brightness")
        formStack.addArrangedSubview(brightnessSlider)
        let brightnessHelp = makeHelpLabel(key: "playback.brightness_restore_help")
        formStack.addArrangedSubview(brightnessHelp)
        formStack.addArrangedSubview(makeSwitchRow(
            key: "playback.keep_awake_paused",
            toggle: keepAwakeSwitch
        ))

        formStack.addArrangedSubview(makeSwitchRow(key: "settings.rest_window", toggle: restSwitch))
        formStack.addArrangedSubview(makeHelpLabel(key: "settings.rest_help"))
        restStartPicker.datePickerMode = .time
        restStartPicker.addTarget(self, action: #selector(handleControlChanged), for: .valueChanged)
        restStartPicker.accessibilityLabel = L10n.string("settings.rest_start")
        restEndPicker.datePickerMode = .time
        restEndPicker.addTarget(self, action: #selector(handleControlChanged), for: .valueChanged)
        restEndPicker.accessibilityLabel = L10n.string("settings.rest_end")
        restStartRow = makePickerRow(labelKey: "settings.rest_start", picker: restStartPicker)
        restEndRow = makePickerRow(labelKey: "settings.rest_end", picker: restEndPicker)
        formStack.addArrangedSubview(restStartRow)
        formStack.addArrangedSubview(restEndRow)
        restDisplayRow = makeRestDisplayRow()
        formStack.addArrangedSubview(restDisplayRow)
        configureErrorLabel(restErrorLabel)
        formStack.addArrangedSubview(restErrorLabel)

        formStack.addArrangedSubview(makeSectionLabel(key: "playback.quality"))
        configure(
            segmented: qualitySegmented,
            items: [
                L10n.string("playback.quality_auto"),
                L10n.string("playback.quality_balanced"),
                L10n.string("playback.quality_low"),
            ],
            action: #selector(handleControlChanged)
        )
        formStack.addArrangedSubview(qualitySegmented)

        formStack.addArrangedSubview(makeSectionLabel(key: "playback.music_title"))
        formStack.addArrangedSubview(makeHelpLabel(key: "playback.music_help"))
        musicButton.contentHorizontalAlignment = .fill
        musicButton.heightAnchor.constraint(
            greaterThanOrEqualToConstant: ThemeMetrics.touchTarget
        ).isActive = true
        musicButton.addTarget(self, action: #selector(handleMusic), for: .touchUpInside)
        applyMusicSelection()
        formStack.addArrangedSubview(musicButton)

    }


    private func load() {
        Task { [weak self] in
            guard let self,
                  let bundle = try? await environment.frameManager.framePlaybackBundle(frameID: frameID)
            else { return }
            let parsed = PlayerSettings.parse(json: bundle.settingsJSON)
            originalSettings = (try? JSONSerialization.jsonObject(
                with: Data(bundle.settingsJSON.utf8)
            )) as? [String: Any] ?? [:]
            originalOrderMode = bundle.orderMode

            if let preset = Self.holdPresets.firstIndex(of: parsed.holdSeconds) {
                holdSegmented.selectedSegmentIndex = preset
                customField.isHidden = true
                unitSegmented.isHidden = true
            } else {
                holdSegmented.selectedSegmentIndex = Self.holdPresets.count
                customField.text = "\(parsed.holdSeconds)"
                unitSegmented.selectedSegmentIndex = 0
            }
            applyTransitionIndex(Self.transitionWireValues.firstIndex(of: parsed.transition) ?? 1)
            durationSlider.value = Float(parsed.transitionSeconds)
            applyFitIndex(Self.fitWireValues.firstIndex(of: parsed.fitMode) ?? 0)
            solidSegmented.selectedSegmentIndex = Self.solidWireValues
                .firstIndex(of: parsed.solidColor ?? "") ?? 0
            clockSwitch.isOn = parsed.clockEnabled
            dateSwitch.isOn = parsed.dateEnabled
            applyPositionIndex(Self.positionWireValues.firstIndex(of: parsed.clockPosition) ?? 3)
            hourSegmented.selectedSegmentIndex = parsed.hour24.map { $0 ? 2 : 1 } ?? 0
            orderSegmented.selectedSegmentIndex = Self.orderWireValues
                .firstIndex(of: bundle.orderMode) ?? 0
            brightnessSegmented.selectedSegmentIndex = parsed.brightness == nil ? 0 : 1
            brightnessSlider.value = Float(parsed.brightness ?? 1)
            keepAwakeSwitch.isOn = parsed.keepAwakeWhenPaused
            restSwitch.isOn = parsed.restEnabled
            restStartPicker.date = Self.date(fromMinute: parsed.restStartMinute)
            restEndPicker.date = Self.date(fromMinute: parsed.restEndMinute)
            applyRestDisplayIndex(Self.restDisplayWireValues.firstIndex(of: parsed.restDisplay) ?? 1)
            qualitySegmented.selectedSegmentIndex = Self.qualityWireValues
                .firstIndex(of: parsed.qualityLevel) ?? 0
            musicSelection = parsed.music
            applyMusicSelection()

            dirty = false
            previewStorageMode = parsed.mediaStorageMode
            settingsLoaded = true
            refreshDependentUI()
            loadPreview()
        }
    }

    private func loadPreview() {
        previewTask?.cancel()
        clearPreview()
        previewTask = Task { [weak self] in
            guard let self, let bundle = try? await environment.frameManager.framePlaybackBundle(frameID: frameID), !Task.isCancelled else { return }
            previewStorageMode = FrameStorageMode.read(bundle.settingsJSON)
            let relPaths = (try? await environment.frameManager
                .queueAssetRelPaths(frameID: frameID, limit: 2)) ?? []
            guard !Task.isCancelled else { return }
            previewImage = nil
            previewImageNext = nil
            previewImageView.image = nil
            demoImageView.image = nil
            guard let first = relPaths.first else { return }
            let scale = max(view.traitCollection.displayScale, 1)
            let pointSize = min(ThemeMetrics.gridCellMax * 2, 512 / scale)
            let image = await loader.thumbnail(relPath: first, pointSize: pointSize, scale: scale, mode: previewStorageMode)
            guard !Task.isCancelled else { return }
            previewImage = image
            updatePreview()
            if relPaths.count > 1 {
                let next = await loader.thumbnail(relPath: relPaths[1], pointSize: pointSize, scale: scale, mode: previewStorageMode)
                guard !Task.isCancelled else { return }
                previewImageNext = next
                updatePreview()
            }
        }
    }

    private func updatePreview() {
        previewRenderTask?.cancel()
        previewRenderGeneration &+= 1
        let generation = previewRenderGeneration
        isDemoRunning = false
        guard let image = previewImage else { return }
        previewImageView.transform = .identity
        previewImageView.alpha = 1
        demoImageView.alpha = 0
        demoImageView.transform = .identity
        demoImageView.image = previewImageNext ?? previewImage
        let fitMode = Self.fitWireValues[safe: fitIndex] ?? "fit_blur"
        switch fitMode {
        case "fill_crop":
            previewImageView.contentMode = .scaleAspectFill
            previewImageView.image = image
            previewBackground.image = nil
            previewDim.isHidden = true
        case "fit_color":
            previewImageView.contentMode = .scaleAspectFit
            previewImageView.image = image
            previewDim.isHidden = true
            let solidValue = Self.solidWireValues[safe: solidSegmented.selectedSegmentIndex] ?? ""
            if !solidValue.isEmpty {
                previewBackground.image = nil
                previewBackground.backgroundColor = solidValue == "black"
                    ? ThemeColor.restSurface
                    : ThemeColor.panel
                return
            }
            previewRenderTask = Task { [weak self, playerLoader] in
                guard let hex = await playerLoader.edgeColorHex(of: image) else { return }
                guard !Task.isCancelled, let self, generation == previewRenderGeneration else { return }
                previewBackground.image = nil
                previewBackground.backgroundColor = Self.color(fromHex: hex) ?? ThemeColor.canvas
            }
        default:
            previewImageView.contentMode = .scaleAspectFit
            previewImageView.image = image
            previewDim.isHidden = false
            let cacheKey = "settings-preview:\(previewCacheID):\(generation)"
            previewRenderTask = Task { [weak self, playerLoader] in
                guard let blurred = await playerLoader.blurred(assetID: cacheKey, image: image),
                      !Task.isCancelled, let self, generation == previewRenderGeneration else { return }
                previewBackground.image = blurred
            }
        }
    }

    private func refreshDependentUI() {
        let reduced = UIAccessibility.isReduceMotionEnabled
        reduceMotionLabel.isHidden = !reduced
        if reduced {
            applyTransitionIndex(0)
        }
        transitionMenuButton.isEnabled = !reduced
        let transition = Self.transitionWireValues[safe: transitionIndex]
            ?? PlaybackTiming.transitionCrossfade
        let durationEnabled = transition != PlaybackTiming.transitionNone && !reduced
        durationSlider.isEnabled = durationEnabled
        durationDisabledLabel.isHidden = durationEnabled
        durationValueLabel.text = FormatStrings.string(
            "format.seconds_decimal",
            String(format: "%.1f", Double(Self.quantized(durationSlider.value)))
        )
        cropWarningLabel.isHidden = Self.fitWireValues[safe: fitIndex] != "fill_crop"
        solidSegmented.isHidden = Self.fitWireValues[safe: fitIndex] != "fit_color"
        orderHintLabel.isHidden = Self.orderWireValues[safe: orderSegmented.selectedSegmentIndex]
            != PlaybackQueue.orderManual
        brightnessSlider.isEnabled = brightnessSegmented.selectedSegmentIndex == 1
        holdErrorLabel.isHidden = true
        restErrorLabel.isHidden = true
        restStartRow.isHidden = !restSwitch.isOn
        restEndRow.isHidden = !restSwitch.isOn
        restDisplayRow.isHidden = !restSwitch.isOn
        updateWeatherNoticeVisibility()
    }

    private func applyPositionIndex(_ index: Int) {
        positionIndex = index
        positionMenuButton.configuration = menuFieldConfiguration(
            title: L10n.string(Self.positionTitleKeys[safe: index] ?? Self.positionTitleKeys[0])
        )
        positionMenuButton.menu = UIMenu(children: Self.positionTitleKeys.enumerated().map {
            (menuIndex, key) in
            UIAction(
                title: L10n.string(key),
                state: menuIndex == positionIndex ? .on : .off
            ) { [weak self] _ in
                self?.handlePositionSelection(menuIndex)
            }
        })
        positionMenuButton.accessibilityLabel = L10n.string("playback.overlay_position")
    }

    private func handlePositionSelection(_ index: Int) {
        guard index != positionIndex else { return }
        applyPositionIndex(index)
        dirty = true
    }

    @objc private func handleControlChanged() {
        dirty = true
        refreshDependentUI()
    }

    private func applyTransitionIndex(_ index: Int) {
        transitionIndex = index
        transitionMenuButton.configuration = menuFieldConfiguration(
            title: L10n.string(Self.transitionTitleKeys[safe: index]
                ?? Self.transitionTitleKeys[1])
        )
        transitionMenuButton.menu = UIMenu(children: Self.transitionTitleKeys.enumerated().map {
            (index, key) in
            UIAction(
                title: L10n.string(key),
                state: index == transitionIndex ? .on : .off
            ) { [weak self] _ in
                self?.handleTransitionSelection(index)
            }
        })
        transitionMenuButton.accessibilityLabel = L10n.string("playback.transition")
    }

    private func handleTransitionSelection(_ index: Int) {
        guard index != transitionIndex else { return }
        applyTransitionIndex(index)
        dirty = true
        refreshDependentUI()
        playTransitionDemoOnce()
    }

    private func applyRestDisplayIndex(_ index: Int) {
        restDisplayIndex = index
        restDisplayMenuButton.configuration = menuFieldConfiguration(
            title: L10n.string(Self.restDisplayTitleKeys[safe: index]
                ?? Self.restDisplayTitleKeys[1])
        )
        restDisplayMenuButton.menu = UIMenu(children: Self.restDisplayTitleKeys.enumerated().map {
            (index, key) in
            UIAction(
                title: L10n.string(key),
                state: index == restDisplayIndex ? .on : .off
            ) { [weak self] _ in
                self?.handleRestDisplaySelection(index)
            }
        })
        restDisplayMenuButton.accessibilityLabel = L10n.string("settings.rest_display")
        updateWeatherNoticeVisibility()
    }

    private func handleRestDisplaySelection(_ index: Int) {
        guard index != restDisplayIndex else { return }
        applyRestDisplayIndex(index)
        dirty = true
    }

    private func makeRestDisplayRow() -> UIView {
        let label = UILabel()
        label.text = L10n.string("settings.rest_display")
        label.font = ThemeFont.body()
        label.adjustsFontForContentSizeCategory = true
        label.textColor = ThemeColor.textPrimary
        label.numberOfLines = 0
        restDisplayMenuButton.contentHorizontalAlignment = .fill
        restDisplayMenuButton.showsMenuAsPrimaryAction = true
        restDisplayMenuButton.heightAnchor.constraint(
            greaterThanOrEqualToConstant: ThemeMetrics.touchTarget
        ).isActive = true
        applyRestDisplayIndex(restDisplayIndex)
        let row = UIStackView(arrangedSubviews: [label, restDisplayMenuButton])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = ThemeMetrics.space12
        row.heightAnchor.constraint(
            greaterThanOrEqualToConstant: ThemeMetrics.touchTarget
        ).isActive = true
        weatherNoticeLabel.text = L10n.string("weather.disabled_notice")
        weatherNoticeLabel.font = ThemeFont.meta()
        weatherNoticeLabel.adjustsFontForContentSizeCategory = true
        weatherNoticeLabel.textColor = ThemeColor.statusWarning
        weatherNoticeLabel.numberOfLines = 0
        weatherNoticeButton.addTarget(
            self,
            action: #selector(handleWeatherNoticeAction),
            for: .touchUpInside
        )
        let notice = UIStackView(arrangedSubviews: [weatherNoticeLabel, weatherNoticeButton])
        notice.axis = .vertical
        notice.spacing = ThemeMetrics.space8
        weatherNoticeRow = notice
        weatherNoticeRow.isHidden = true
        let container = UIStackView(arrangedSubviews: [row, weatherNoticeRow])
        container.axis = .vertical
        container.spacing = ThemeMetrics.space8
        return container
    }

    private func updateWeatherNoticeVisibility() {
        let weatherReady = weatherGloballyEnabled
            && (try? environment.weatherRepository.selectedPlace()) != nil
        weatherNoticeRow.isHidden = !restSwitch.isOn
            || restDisplayIndex != 2
            || weatherReady
    }

    private var weatherGloballyEnabled: Bool {
        (try? environment.settings.value(forKey: WeatherRepository.enabledKey)) == "true"
    }

    @objc private func handleWeatherNoticeAction() {
        try? environment.settings.setValue("true", forKey: WeatherRepository.enabledKey)
        updateWeatherNoticeVisibility()
        let picker = WeatherCityPickerViewController(environment: environment) { [weak self] _ in
            guard let self else { return }
            dismiss(animated: true)
            updateWeatherNoticeVisibility()
        }
        picker.modalPresentationStyle = .fullScreen
        present(picker, animated: true)
    }

    private func demoDuration() -> TimeInterval {
        let transition = Self.transitionWireValues[safe: transitionIndex]
            ?? PlaybackTiming.transitionCrossfade
        let milliseconds = transition == PlaybackTiming.transitionNone
            ? 250
            : max(Int(Self.quantized(durationSlider.value) * 1000), 250)
        return TimeInterval(milliseconds) / 1000
    }

    private func playTransitionDemoOnce() {
        guard !isDemoRunning, previewImageView.image != nil else { return }
        var transition = Self.transitionWireValues[safe: transitionIndex]
            ?? PlaybackTiming.transitionCrossfade
        if transition == PlaybackTiming.transitionRandom {
            transition = PlaybackTiming.randomTransitionPool.randomElement()
                ?? PlaybackTiming.transitionCrossfade
        }
        guard transition != PlaybackTiming.transitionNone else {
            previewImageView.alpha = 0
            UIView.animate(
                withDuration: 0.2,
                animations: { self.previewImageView.alpha = 1 }
            )
            return
        }
        let width = max(previewContainer.bounds.width, 1)
        let demoImage = previewImageNext ?? previewImage
        let previous = previewImage
        let generation = previewRenderGeneration
        guard let demoImage else { return }
        isDemoRunning = true
        previewContainer.bringSubviewToFront(demoImageView)
        demoImageView.transform = .identity
        demoImageView.image = demoImage
        switch transition {
        case PlaybackTiming.transitionCrossfade:
            demoImageView.alpha = 0
        case PlaybackTiming.transitionSlide:
            demoImageView.alpha = 1
            demoImageView.transform = CGAffineTransform(translationX: width, y: 0)
        case PlaybackTiming.transitionWipe:
            demoImageView.alpha = 1
            demoImageView.transform = CGAffineTransform(translationX: width, y: 0)
        case PlaybackTiming.transitionZoom:
            demoImageView.alpha = 0
            demoImageView.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
        case PlaybackTiming.transitionRipple:
            demoImageView.alpha = 0
            demoImageView.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        case PlaybackTiming.transitionDepth:
            demoImageView.alpha = 0
            demoImageView.transform = CGAffineTransform(scaleX: 1.06, y: 1.06)
        case PlaybackTiming.transitionDiagonal:
            demoImageView.alpha = 0
            demoImageView.transform = CGAffineTransform(
                translationX: width * 0.45,
                y: max(previewContainer.bounds.height, 1) * 0.06
            )
        default:
            demoImageView.alpha = 0
        }
        UIView.animate(
            withDuration: demoDuration(),
            delay: 0,
            options: [.curveEaseInOut, .beginFromCurrentState],
            animations: {
                self.demoImageView.alpha = 1
                self.demoImageView.transform = .identity
            },
            completion: { _ in
                guard generation == self.previewRenderGeneration else { return }
                UIView.animate(
                    withDuration: 0.2,
                    animations: { self.previewImageView.alpha = 0 },
                    completion: { _ in
                        guard generation == self.previewRenderGeneration else { return }
                        self.previewImageView.image = previous ?? demoImage
                        self.previewImageView.transform = .identity
                        self.demoImageView.alpha = 0
                        self.demoImageView.transform = .identity
                        self.previewImageView.alpha = 1
                        self.isDemoRunning = false
                    }
                )
            }
        )
    }

    @objc private func handleDurationSlider() {
        dirty = true
        durationSlider.value = Self.quantized(durationSlider.value)
        refreshDependentUI()
    }

    @objc private func handleFitChanged() {
        dirty = true
        refreshDependentUI()
        updatePreview()
    }

    private func applyFitIndex(_ index: Int) {
        fitIndex = index
        for (i, button) in fitOptionButtons.enumerated() {
            button.isOptionSelected = i == index
        }
    }

    @objc private func handleFitOption(_ sender: ActionButton) {
        guard sender.tag != fitIndex else { return }
        applyFitIndex(sender.tag)
        dirty = true
        refreshDependentUI()
        updatePreview()
    }

    @objc private func handleManagePhotos() {
        let editor = FrameEditViewController(environment: environment, frameID: frameID)
        editor.modalPresentationStyle = .fullScreen
        present(editor, animated: true)
    }

    private func applyMusicSelection() {
        musicButton.configuration = menuFieldConfiguration(
            title: MusicCatalog.displayName(for: musicSelection)
        )
        musicButton.accessibilityLabel = L10n.string("playback.music_title")
    }

    private func menuFieldConfiguration(title: String) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = UIImage(systemName: "chevron.right")
        configuration.imagePlacement = .trailing
        configuration.imagePadding = ThemeMetrics.space12
        configuration.contentInsets = NSDirectionalEdgeInsets(
            top: ThemeMetrics.space12, leading: ThemeMetrics.space16,
            bottom: ThemeMetrics.space12, trailing: ThemeMetrics.space16
        )
        configuration.titleAlignment = .leading
        configuration.baseForegroundColor = ThemeColor.textPrimary
        configuration.background.backgroundColor = ThemeColor.panel
        configuration.background.cornerRadius = ThemeMetrics.radiusGroup
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var attributes = $0
            attributes.font = ThemeFont.body()
            return attributes
        }
        return configuration
    }

    @objc private func handleMusic() {
        let picker = MusicPickerViewController(selection: musicSelection) { [weak self] updated in
            guard let self else { return }
            musicSelection = updated
            applyMusicSelection()
            dirty = true
        }
        picker.modalPresentationStyle = .fullScreen
        present(picker, animated: true)
    }

    @objc private func handleOrderChanged() {
        dirty = true
        refreshDependentUI()
    }

    @objc private func handleBrightnessModeChanged() {
        dirty = true
        refreshDependentUI()
        if brightnessSegmented.selectedSegmentIndex == 1 {
            applyBrightnessPreview(brightnessSlider.value)
        } else {
            restoreBrightnessPreview()
        }
    }

    @objc private func handleBrightnessSliderChanged() {
        handleControlChanged()
        if brightnessSegmented.selectedSegmentIndex == 1 {
            applyBrightnessPreview(brightnessSlider.value)
        }
    }

    private func applyBrightnessPreview(_ value: Float) {
        if originalScreenBrightness == nil {
            originalScreenBrightness = UIScreen.main.brightness
        }
        UIScreen.main.brightness = CGFloat(min(max(value, 0), 1))
        brightnessPreviewApplied = true
    }

    private func restoreBrightnessPreview() {
        guard brightnessPreviewApplied, let original = originalScreenBrightness else { return }
        UIScreen.main.brightness = original
        brightnessPreviewApplied = false
    }

    @objc private func handleBack() {
        guard dirty else {
            dismiss(animated: true)
            return
        }
        let alert = UIAlertController(
            title: L10n.string("playback.unsaved_title"),
            message: nil,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(
            title: L10n.string("common.discard"),
            style: .destructive,
            handler: { [weak self] _ in
                self?.restoreBrightnessPreview()
                self?.dismiss(animated: true)
            }
        ))
        alert.addAction(UIAlertAction(
            title: L10n.string("common.cancel"),
            style: .cancel
        ))
        present(alert, animated: true)
    }

    @objc private func handleSave() {
        guard let holdSeconds = validatedHoldSeconds() else { return }
        guard validatedRest() else { return }

        var settings = originalSettings
        settings["holdSeconds"] = holdSeconds
        let transition = Self.transitionWireValues[safe: transitionIndex]
            ?? PlaybackTiming.transitionCrossfade
        settings["transition"] = transition
        settings["transitionSeconds"] = (Double(durationSlider.value) * 10).rounded() / 10
        settings["fitMode"] = Self.fitWireValues[safe: fitIndex] ?? "fit_blur"
        let solidValue = Self.solidWireValues[safe: solidSegmented.selectedSegmentIndex] ?? ""
        settings["solidColor"] = solidValue.isEmpty ? NSNull() : solidValue
        var clock = settings["clock"] as? [String: Any] ?? [:]
        clock["enabled"] = clockSwitch.isOn
        clock["position"] = Self.positionWireValues[safe: positionIndex]
            ?? "bottom_leading"
        switch hourSegmented.selectedSegmentIndex {
        case 1: clock["hour24"] = false
        case 2: clock["hour24"] = true
        default: clock["hour24"] = NSNull()
        }
        settings["clock"] = clock
        var date = settings["date"] as? [String: Any] ?? [:]
        date["enabled"] = dateSwitch.isOn
        settings["date"] = date
        settings["keepAwakeWhenPaused"] = keepAwakeSwitch.isOn
        var rest = settings["rest"] as? [String: Any] ?? [:]
        rest["enabled"] = restSwitch.isOn
        rest["startMinute"] = Self.minute(from: restStartPicker.date)
        rest["endMinute"] = Self.minute(from: restEndPicker.date)
        rest["display"] = Self.restDisplayWireValues[safe: restDisplayIndex] ?? "clock"
        settings["rest"] = rest
        if brightnessSegmented.selectedSegmentIndex == 1 {
            settings["brightness"] = Double(brightnessSlider.value)
        } else {
            settings["brightness"] = NSNull()
        }
        settings["qualityLevel"] = Self.qualityWireValues[safe: qualitySegmented.selectedSegmentIndex]
            ?? "auto"
        var music = settings["music"] as? [String: Any] ?? [:]
        music["enabled"] = musicSelection.enabled
        music["source"] = musicSelection.source
        music["trackId"] = musicSelection.trackId ?? NSNull()
        music["localPath"] = musicSelection.localPath ?? NSNull()
        music["localTitle"] = musicSelection.localTitle ?? NSNull()
        settings["music"] = music

        guard let data = try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys]) else {
            return
        }
        let json = String(decoding: data, as: UTF8.self)
        let orderMode = Self.orderWireValues[safe: orderSegmented.selectedSegmentIndex]
            ?? PlaybackQueue.orderCapturedAsc
        Task { [weak self] in
            guard let self else { return }
            guard (try? await environment.frameManager.updateSettingsJSON(
                frameID: frameID,
                settingsJSON: json,
                preservingMediaSettings: true
            )) != nil else { return }
            if orderMode != originalOrderMode {
                try? await environment.frameManager.updateOrderMode(frameID: frameID, orderMode: orderMode)
            }
            dirty = false
            if let player = PlayerViewController.activePlayer {
                player.reloadPlaybackSettingsFromStore()
            } else {
                restoreBrightnessPreview()
            }
            dismiss(animated: true)
        }
    }

    private func validatedHoldSeconds() -> Int? {
        let presetIndex = holdSegmented.selectedSegmentIndex
        if presetIndex >= 0, presetIndex < Self.holdPresets.count {
            holdErrorLabel.isHidden = true
            return Self.holdPresets[presetIndex]
        }
        guard let text = customField.text, let raw = Int(text) else {
            holdErrorLabel.text = L10n.string("playback.invalid_number")
            holdErrorLabel.isHidden = false
            return nil
        }
        let seconds: Int
        if unitSegmented.selectedSegmentIndex == 1 {
            let scaled = raw.multipliedReportingOverflow(by: 60)
            guard !scaled.overflow else {
                holdErrorLabel.text = FormatStrings.string(
                    "playback.out_of_range",
                    PlaybackTiming.holdMinSeconds,
                    PlaybackTiming.holdMaxSeconds
                )
                holdErrorLabel.isHidden = false
                return nil
            }
            seconds = scaled.partialValue
        } else {
            seconds = raw
        }
        guard PlaybackTiming.isValidHoldSeconds(Double(seconds)) else {
            holdErrorLabel.text = FormatStrings.string(
                "playback.out_of_range",
                PlaybackTiming.holdMinSeconds,
                PlaybackTiming.holdMaxSeconds
            )
            holdErrorLabel.isHidden = false
            return nil
        }
        holdErrorLabel.isHidden = true
        return seconds
    }

    private func validatedRest() -> Bool {
        guard restSwitch.isOn else {
            restErrorLabel.isHidden = true
            return true
        }
        let start = Self.minute(from: restStartPicker.date)
        let end = Self.minute(from: restEndPicker.date)
        guard start != end else {
            restErrorLabel.text = L10n.string("settings.rest_invalid")
            restErrorLabel.isHidden = false
            return false
        }
        restErrorLabel.isHidden = true
        return true
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    private static func quantized(_ value: Float) -> Float {
        Float((Double(value) * 10).rounded() / 10)
    }

    private static func date(fromMinute minute: Int) -> Date {
        var components = DateComponents()
        components.hour = minute / 60
        components.minute = minute % 60
        return Calendar.current.date(from: components) ?? Date()
    }

    private static func minute(from date: Date) -> Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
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

    private func configure(segmented: UISegmentedControl, items: [String], action: Selector) {
        segmented.removeAllSegments()
        for (index, title) in items.enumerated() {
            segmented.insertSegment(withTitle: title, at: index, animated: false)
        }
        segmented.addTarget(self, action: action, for: .valueChanged)
        segmented.heightAnchor.constraint(
            greaterThanOrEqualToConstant: ThemeMetrics.touchTarget
        ).isActive = true
    }

    private func makeSectionLabel(key: String) -> UILabel {
        let label = UILabel()
        label.text = L10n.string(key)
        label.font = ThemeFont.body()
        label.adjustsFontForContentSizeCategory = true
        label.textColor = ThemeColor.textPrimary
        label.numberOfLines = 0
        label.accessibilityTraits.insert(.header)
        return label
    }

    private func makeHelpLabel(key: String) -> UILabel {
        let label = UILabel()
        label.text = L10n.string(key)
        styleNoteLabel(label)
        return label
    }

    private func styleNoteLabel(_ label: UILabel) {
        label.font = ThemeFont.meta()
        label.adjustsFontForContentSizeCategory = true
        label.textColor = ThemeColor.textSecondary
        label.numberOfLines = 0
    }

    private func configureErrorLabel(_ label: UILabel) {
        label.font = ThemeFont.meta()
        label.adjustsFontForContentSizeCategory = true
        label.textColor = ThemeColor.statusError
        label.numberOfLines = 0
        label.isHidden = true
    }

    private func makeSwitchRow(key: String, toggle: UISwitch) -> UIView {
        toggle.onTintColor = ThemeColor.accentAction
        toggle.addTarget(self, action: #selector(handleControlChanged), for: .valueChanged)
        toggle.accessibilityLabel = L10n.string(key)
        let label = UILabel()
        label.text = L10n.string(key)
        label.font = ThemeFont.body()
        label.adjustsFontForContentSizeCategory = true
        label.textColor = ThemeColor.textPrimary
        label.numberOfLines = 0
        let row = UIStackView(arrangedSubviews: [label, toggle])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = ThemeMetrics.space12
        row.heightAnchor.constraint(
            greaterThanOrEqualToConstant: ThemeMetrics.touchTarget
        ).isActive = true
        return row
    }

    private func makePickerRow(labelKey: String, picker: UIDatePicker) -> UIView {
        let label = UILabel()
        label.text = L10n.string(labelKey)
        label.font = ThemeFont.body()
        label.adjustsFontForContentSizeCategory = true
        label.textColor = ThemeColor.textPrimary
        let row = UIStackView(arrangedSubviews: [label, picker])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = ThemeMetrics.space12
        row.heightAnchor.constraint(
            greaterThanOrEqualToConstant: ThemeMetrics.touchTarget
        ).isActive = true
        return row
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private final class MenuFieldButton: UIButton {

    var togglesChevron = false
    private var chevronExpanded = false

    static func makeMenuButton() -> MenuFieldButton {
        let button = MenuFieldButton(type: .system)
        button.togglesChevron = true
        button.showsMenuAsPrimaryAction = true
        return button
    }

    override var isHighlighted: Bool {
        didSet {
            guard togglesChevron, isHighlighted != chevronExpanded else { return }
            chevronExpanded = isHighlighted
            guard var config = configuration else { return }
            config.image = UIImage(systemName: isHighlighted ? "chevron.down" : "chevron.right")
            configuration = config
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let imageView = imageView else { return }
        var frame = imageView.frame
        frame.origin.x = bounds.width - frame.width - ThemeMetrics.space16
        imageView.frame = frame
    }
}
