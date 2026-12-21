import UIKit
import UniformTypeIdentifiers

final class SourcesListViewController: UIViewController, UIDocumentPickerDelegate {
    var onConnected: (([String], Set<String>) -> Void)?
    private let environment: AppEnvironment
    private let onboarding: Bool
    private let rowsStack = UIStackView()
    private var statusRow: UIControl?
    private var managementConnection = false
    private var connecting = false

    init(environment: AppEnvironment, onboarding: Bool = false) {
        self.environment = environment
        self.onboarding = onboarding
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
        view.backgroundColor = ThemeColor.canvas

        let headerStack = UIStackView()
        headerStack.axis = .vertical
        headerStack.alignment = .fill
        headerStack.spacing = ThemeMetrics.space8
        headerStack.translatesAutoresizingMaskIntoConstraints = false

        if navigationController != nil {
            let backButton = ActionButton(titleKey: "common.back", style: .secondary)
            backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
            let backRow = UIStackView(arrangedSubviews: [backButton, UIView()])
            headerStack.addArrangedSubview(backRow)
        }

        let titleLabel = SourceTextLabel()
        titleLabel.text = L10n.string("sources.title")
        titleLabel.font = ThemeFont.title()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = ThemeColor.textPrimary
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        titleLabel.accessibilityTraits.insert(.header)
        headerStack.addArrangedSubview(titleLabel)

        let addLabel = SourceTextLabel()
        addLabel.text = L10n.string("sources.add")
        addLabel.font = ThemeFont.body()
        addLabel.adjustsFontForContentSizeCategory = true
        addLabel.textColor = ThemeColor.textSecondary
        addLabel.numberOfLines = 0
        headerStack.addArrangedSubview(addLabel)

        rowsStack.axis = .vertical
        rowsStack.alignment = .fill
        rowsStack.spacing = ThemeMetrics.space12
        headerStack.setCustomSpacing(ThemeMetrics.space24, after: addLabel)
        headerStack.addArrangedSubview(rowsStack)

        rowsStack.addArrangedSubview(makeRow(
            titleKey: "source.local.add",
            bodyKey: "source.local_reference.body",
            action: #selector(handleLocalSource)
        ))
        rowsStack.addArrangedSubview(makeRow(
            titleKey: "source.icloud.title",
            bodyKey: "source.local_reference.body",
            action: #selector(handleICloudPhotos)
        ))
        rowsStack.addArrangedSubview(makeRow(
            titleKey: "source.nas.title",
            bodyKey: "source.nas.body",
            action: #selector(handleNas)
        ))

        let footerLabel = SourceTextLabel()
        footerLabel.text = L10n.string("sources.import_vs_display")
        footerLabel.font = ThemeFont.meta()
        footerLabel.adjustsFontForContentSizeCategory = true
        footerLabel.textColor = ThemeColor.textSecondary
        footerLabel.textAlignment = .center
        footerLabel.numberOfLines = 0
        footerLabel.translatesAutoresizingMaskIntoConstraints = false

        let contentStack = UIStackView(arrangedSubviews: [headerStack, footerLabel])
        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = ThemeMetrics.space24
        contentStack.translatesAutoresizingMaskIntoConstraints = false

        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)
        view.addSubview(scrollView)

        let readable = contentStack.widthAnchor.constraint(
            lessThanOrEqualToConstant: ThemeMetrics.bodyMaxWidth
        )
        let fillWidth = contentStack.widthAnchor.constraint(
            equalTo: scrollView.frameLayoutGuide.widthAnchor,
            constant: -2 * ThemeMetrics.contentInsetCompact
        )
        fillWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            contentStack.topAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.topAnchor,
                constant: ThemeMetrics.space24
            ),
            contentStack.bottomAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.bottomAnchor,
                constant: -ThemeMetrics.space24
            ),
            contentStack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            contentStack.leadingAnchor.constraint(
                greaterThanOrEqualTo: scrollView.frameLayoutGuide.leadingAnchor,
                constant: ThemeMetrics.contentInsetCompact
            ),
            contentStack.trailingAnchor.constraint(
                lessThanOrEqualTo: scrollView.frameLayoutGuide.trailingAnchor,
                constant: -ThemeMetrics.contentInsetCompact
            ),
            readable,
            fillWidth
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshJobStatus()
        refreshNasSources()
    }

    private func refreshNasSources() {
        nasStatusViews.forEach { $0.removeFromSuperview() }
        nasStatusViews = []
        nasEndpointKeys = [:]
        let sources = ((try? environment.sources.webdavSources()) ?? []) + ((try? environment.sources.referenceSources()) ?? [])
        for source in sources {
            rowsStack.addArrangedSubview(makeNasStatusRow(source))
        }
        presentPendingDeleteConfirmIfNeeded(sources)
    }

    private var pendingAlertPresented = false

    private func presentPendingDeleteConfirmIfNeeded(_ sources: [SourceInfoDTO]) {
        guard !pendingAlertPresented else { return }
        for source in sources where source.status != "disconnected" {
            let flagged = (try? environment.settings.value(
                forKey: "nas.pending_delete:\(source.id)"
            )) == "true"
            guard flagged else { continue }
            pendingAlertPresented = true
            Task { [weak self] in
                guard let self else { return }
                let coordinator = ImportCoordinator(
                    controller: environment.persistence,
                    adapter: environment.photoLibraryAdapter
                )
                let count = (try? await coordinator.pendingDeleteCandidateCount(
                    sourceID: source.id
                )) ?? 0
                let alert = UIAlertController(
                    title: L10n.string("source.nas.mirror_delete"),
                    message: L10n.string("source.nas.mirror_delete_body")
                        + "\n"
                        + String(
                            format: L10n.string("source.nas.mirror_delete_confirm"),
                            count
                        ),
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(
                    title: L10n.string("delete.from_device_action"),
                    style: .destructive,
                    handler: { [weak self] _ in
                        guard let self else { return }
                        Task {
                            try? await coordinator.executePendingMirrorDelete(sourceID: source.id)
                            self.pendingAlertPresented = false
                            self.refreshNasSources()
                        }
                    }
                ))
                alert.addAction(UIAlertAction(
                    title: L10n.string("common.cancel"),
                    style: .cancel,
                    handler: { [weak self] _ in
                        guard let self else { return }
                        Task {
                            try? await coordinator.refusePendingMirrorDelete(sourceID: source.id)
                            self.pendingAlertPresented = false
                            self.refreshNasSources()
                        }
                    }
                ))
                present(alert, animated: true)
            }
            return
        }
    }

    @objc private func handleMirrorToggle(_ sender: UISwitch) {
        guard let sourceID = sender.accessibilityIdentifier else { return }
        if sender.isOn {
            let alert = UIAlertController(
                title: L10n.string("source.nas.mirror_delete"),
                message: L10n.string("source.nas.mirror_delete_body"),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(
                title: L10n.string("common.continue"),
                style: .destructive,
                handler: { [weak self] _ in
                    try? self?.environment.sources.setWebdavMirrorDelete(
                        sourceID: sourceID,
                        enabled: true
                    )
                    self?.refreshNasSources()
                }
            ))
            alert.addAction(UIAlertAction(
                title: L10n.string("common.cancel"),
                style: .cancel,
                handler: { [weak self] _ in
                    self?.refreshNasSources()
                }
            ))
            present(alert, animated: true)
        } else {
            try? environment.sources.setWebdavMirrorDelete(sourceID: sourceID, enabled: false)
            refreshNasSources()
        }
    }

    private var nasStatusViews: [UIView] = []
    private var nasEndpointKeys: [ObjectIdentifier: String] = [:]

    private func makeNasStatusRow(_ source: SourceInfoDTO) -> UIControl {
        let statusKey: String
        switch source.status {
        case "needs_auth":
            statusKey = "sources.status_needs_auth"
        case "unavailable":
            statusKey = "sources.status_unavailable"
        case "disconnected":
            statusKey = "sources.status_disconnected"
        default:
            statusKey = "sources.status_active"
        }

        let row = UIControl()
        row.backgroundColor = ThemeColor.panel
        row.layer.cornerRadius = ThemeMetrics.radiusGroup

        let titleLabel = SourceTextLabel()
        titleLabel.text = source.displayName
        titleLabel.font = ThemeFont.body()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = ThemeColor.textPrimary
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        let statusLabel = SourceTextLabel()
        statusLabel.text = source.referenceOnly
            ? (source.status == "unavailable" ? AIText.value("Choose the source again to restore access", "请重新选择来源以恢复访问") : L10n.string("source.local_reference.mode"))
            : L10n.string(statusKey)
        statusLabel.font = ThemeFont.meta()
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = ThemeColor.textSecondary
        statusLabel.numberOfLines = 0
        statusLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        let textStack = UIStackView(arrangedSubviews: [titleLabel, statusLabel])
        textStack.axis = .vertical
        textStack.spacing = ThemeMetrics.space4
        textStack.isUserInteractionEnabled = false

        let syncButton = ActionButton(titleKey: "sources.sync_now", style: .secondary)
        syncButton.addTarget(self, action: #selector(handleNasSync(_:)), for: .touchUpInside)
        syncButton.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let disconnectButton = ActionButton(titleKey: source.status == "disconnected" || source.referenceOnly ? "sources.remove_configuration" : "sources.disconnect", style: .destructive)
        disconnectButton.addTarget(
            self,
            action: #selector(handleNasDisconnect(_:)),
            for: .touchUpInside
        )
        disconnectButton.setContentHuggingPriority(.defaultLow, for: .horizontal)

        syncButton.accessibilityIdentifier = source.id
        disconnectButton.accessibilityIdentifier = source.id
        syncButton.isHidden = source.status == "disconnected"

        let reconfigureButton = ActionButton(
            titleKey: source.status == "needs_auth" ? "sources.reconfigure" : "common.edit",
            style: .secondary
        )
        if source.referenceOnly {
            reconfigureButton.setTitle(AIText.value("Choose again", "重新选择"))
        }
        reconfigureButton.addTarget(
            self,
            action: source.referenceOnly ? #selector(handleLocalSource(_:)) : #selector(handleNasReconfigure(_:)),
            for: .touchUpInside
        )
        reconfigureButton.accessibilityIdentifier = source.referenceOnly ? source.id + ".reselect" : nil
        reconfigureButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        reconfigureButton.isHidden = source.status == "disconnected"
        if let endpointKey = source.endpointKey {
            nasEndpointKeys[ObjectIdentifier(reconfigureButton)] = endpointKey
        }

        let mirrorSwitch = UISwitch()
        mirrorSwitch.isOn = source.mirrorDelete
        mirrorSwitch.onTintColor = ThemeColor.accentAction
        mirrorSwitch.accessibilityLabel = L10n.string("source.nas.mirror_delete")
        mirrorSwitch.accessibilityIdentifier = source.id
        mirrorSwitch.addTarget(self, action: #selector(handleMirrorToggle(_:)), for: .valueChanged)
        let mirrorLabel = SourceTextLabel()
        mirrorLabel.text = L10n.string("source.nas.mirror_delete")
        mirrorLabel.font = ThemeFont.meta()
        mirrorLabel.adjustsFontForContentSizeCategory = true
        mirrorLabel.textColor = ThemeColor.textSecondary
        mirrorLabel.numberOfLines = 0
        mirrorLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        mirrorLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        mirrorLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let mirrorRow = UIStackView(arrangedSubviews: [mirrorLabel, UIView(), mirrorSwitch])
        mirrorRow.axis = .horizontal
        mirrorRow.alignment = .center
        mirrorRow.spacing = ThemeMetrics.space8
        mirrorRow.isHidden = source.status == "disconnected" || source.referenceOnly
        mirrorRow.heightAnchor.constraint(
            greaterThanOrEqualToConstant: ThemeMetrics.touchTarget
        ).isActive = true

        let buttonsRow = UIStackView(arrangedSubviews: [syncButton, reconfigureButton, disconnectButton, UIView()])
        buttonsRow.axis = .vertical
        buttonsRow.alignment = .fill
        buttonsRow.spacing = ThemeMetrics.space8

        let chooseButton = ActionButton(titleKey: "frames.choose_content", style: .primary)
        chooseButton.accessibilityIdentifier = "source.choose." + source.id
        chooseButton.addTarget(self, action: #selector(chooseConnectedSource(_:)), for: .touchUpInside)
        chooseButton.isHidden = source.status != "active"
        let content = UIStackView(arrangedSubviews: [textStack, chooseButton, buttonsRow, mirrorRow])
        content.axis = .vertical
        content.alignment = .fill
        content.spacing = ThemeMetrics.space8
        content.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: row.topAnchor, constant: ThemeMetrics.space12),
            content.bottomAnchor.constraint(
                equalTo: row.bottomAnchor,
                constant: -ThemeMetrics.space12
            ),
            content.leadingAnchor.constraint(
                equalTo: row.leadingAnchor,
                constant: ThemeMetrics.space16
            ),
            content.trailingAnchor.constraint(
                equalTo: row.trailingAnchor,
                constant: -ThemeMetrics.space16
            ),
            row.heightAnchor.constraint(
                greaterThanOrEqualToConstant: ThemeMetrics.touchTarget
            ),
        ])
        nasStatusViews.append(row)
        return row
    }

    @objc private func chooseConnectedSource(_ sender: ActionButton) {
        guard let identifier = sender.accessibilityIdentifier else { return }
        let sourceID = String(identifier.dropFirst("source.choose.".count))
        chooseContent(sourceIDs: [sourceID])
    }

    func chooseContent(sourceIDs: [String], initialSelection: Set<String> = []) {
        if let onConnected {
            onConnected(sourceIDs, initialSelection)
            return
        }
        Self.chooseFrame(environment: environment, presenter: self) { [weak self] frameID in
            guard let self else { return }
            show(FrameEditViewController(environment: environment, frameID: frameID, sourceIDs: Set(sourceIDs), initialSelection: initialSelection))
        }
    }

    static func chooseFrame(environment: AppEnvironment, presenter: UIViewController, onSelect: @escaping (String?) -> Void) {
        Task { [weak presenter] in
            guard let presenter else { return }
            do {
                let cards = try await environment.frameManager.frameCards()
                let sheet = UIAlertController(title: L10n.string("import.pick_frame_title"), message: nil, preferredStyle: .actionSheet)
                for card in cards {
                    sheet.addAction(UIAlertAction(title: card.name, style: .default) { _ in onSelect(card.id) })
                }
                sheet.addAction(UIAlertAction(title: L10n.string("import.pick_frame_new"), style: .default) { _ in onSelect(nil) })
                sheet.addAction(UIAlertAction(title: L10n.string("common.cancel"), style: .cancel))
                sheet.popoverPresentationController?.sourceView = presenter.view
                sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
                presenter.present(sheet, animated: true)
            } catch {
                let alert = UIAlertController(title: AIText.value("Unable to load frames", "无法载入相框"), message: AIText.value("Please try again.", "请重试。"), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: L10n.string("common.done"), style: .default))
                presenter.present(alert, animated: true)
            }
        }
    }

    @objc private func handleNas() {
        let noticeSeen = (try? environment.settings.value(
            forKey: AppSettingsRepository.nasLanNoticeSeenKey
        )) == "true"
        let root: UIViewController
        let completion: (String) -> Void = { [weak self] sourceID in
            self?.dismiss(animated: true) { self?.completeConnection(sourceIDs: [sourceID]) }
        }
        if noticeSeen {
            let add = NasAddViewController(environment: environment)
            add.onCatalogReady = completion
            root = add
        } else {
            let notice = NasLanNoticeViewController(environment: environment)
            notice.onCatalogReady = completion
            root = notice
        }
        let navigation = UINavigationController(rootViewController: root)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }

    @objc private func handleNasReconfigure(_ sender: ActionButton) {
        guard let endpointKey = nasEndpointKeys[ObjectIdentifier(sender)],
              let endpoint = NasAddress.parseFingerprint(endpointKey) else { return }
        let source = (try? environment.sources.webdavSources())?
            .first(where: { $0.endpointKey == endpointKey })
        let credential = environment.credentialStore.load(fingerprint: endpointKey)
        let controller = NasAddViewController(
            environment: environment,
            prefillEndpoint: endpoint,
            prefillCredential: credential,
            prefillDirectories: source?.directories ?? [],
            prefillRecursive: source?.recursive ?? false,
            prefillCatalogOnly: source?.catalogOnly ?? true
        )
        controller.onCatalogReady = { [weak self] sourceID in
            self?.dismiss(animated: true) { self?.completeConnection(sourceIDs: [sourceID], managementOnly: true) }
        }
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }

    @objc private func handleNasSync(_ sender: ActionButton) {
        guard let sourceID = sender.accessibilityIdentifier,
              let source = try? (environment.sources.webdavSources() + environment.sources.referenceSources())
                .first(where: { $0.id == sourceID }) else { return }
        Task { [weak self] in
            guard let self else { return }
            if source.catalogOnly {
                _ = try? await environment.remoteMedia.index(sourceID: source.id)
                refreshNasSources()
                return
            }
            let runner: ImportRunner?
            if source.type == "smb" {
                runner = try? await environment.startSmbImport(sourceID: source.id)
            } else {
                runner = try? await environment.startWebDavImport(sourceID: source.id)
            }
            guard let runner else { return }
            show(ImportProgressViewController(runner: runner, environment: environment))
        }
    }

    @objc private func handleNasDisconnect(_ sender: ActionButton) {
        guard let sourceID = sender.accessibilityIdentifier,
              let source = try? (environment.sources.webdavSources() + environment.sources.referenceSources())
                .first(where: { $0.id == sourceID }) else { return }
        let sheet = UIAlertController(
            title: source.status == "disconnected" || source.referenceOnly ? L10n.string("sources.remove_configuration") : FormatStrings.string("sources.disconnect_confirm_title", source.displayName),
            message: L10n.string(source.status == "disconnected" || source.referenceOnly ? "sources.remove_configuration_body" : "sources.disconnect_body"),
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(
            title: source.status == "disconnected" ? AIText.value("Keep downloaded photos", "保留已下载照片") : L10n.string("sources.disconnect_keep_copies"),
            style: .default,
            handler: { [weak self] _ in
                self?.disconnect(source: source, keepCopies: true)
            }
        ))
        if !source.referenceOnly {
            sheet.addAction(UIAlertAction(
                title: L10n.string("delete.from_device_action"),
                style: .destructive,
                handler: { [weak self] _ in
                    self?.disconnect(source: source, keepCopies: false)
                }
            ))
        }
        sheet.addAction(UIAlertAction(
            title: L10n.string("common.cancel"),
            style: .cancel
        ))
        sheet.popoverPresentationController?.sourceView = sender
        present(sheet, animated: true)
    }

    private func disconnect(source: SourceInfoDTO, keepCopies: Bool) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await environment.disconnectSource(sourceID: source.id, keepCopies: keepCopies, removeConfiguration: source.status == "disconnected" || source.referenceOnly)
                refreshNasSources()
            } catch {
                let alert = UIAlertController(title: AIText.value("Unable to remove source", "无法移除来源"), message: L10n.string("sources.remove_failed"), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: L10n.string("common.done"), style: .default))
                present(alert, animated: true)
            }
        }
    }

    private func makeRow(titleKey: String, bodyKey: String, action: Selector) -> UIControl {
        let row = UIControl()
        row.backgroundColor = ThemeColor.panel
        row.layer.cornerRadius = ThemeMetrics.radiusGroup
        row.isAccessibilityElement = true
        row.accessibilityLabel = L10n.string(titleKey)
        row.accessibilityTraits = [.button]
        row.addTarget(self, action: action, for: .touchUpInside)

        let titleLabel = SourceTextLabel()
        titleLabel.text = L10n.string(titleKey)
        titleLabel.font = ThemeFont.body()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = ThemeColor.textPrimary
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        let bodyLabel = SourceTextLabel()
        bodyLabel.text = L10n.string(bodyKey)
        bodyLabel.font = ThemeFont.meta()
        bodyLabel.adjustsFontForContentSizeCategory = true
        bodyLabel.textColor = ThemeColor.textSecondary
        bodyLabel.numberOfLines = 0
        bodyLabel.lineBreakMode = .byWordWrapping
        bodyLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        let textStack = UIStackView(arrangedSubviews: [titleLabel, bodyLabel])
        textStack.axis = .vertical
        textStack.spacing = ThemeMetrics.space4
        textStack.isUserInteractionEnabled = false

        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.tintColor = ThemeColor.textSecondary
        chevron.contentMode = .scaleAspectFit
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.isUserInteractionEnabled = false

        let content = UIStackView(arrangedSubviews: [textStack, chevron])
        content.axis = .horizontal
        content.alignment = .center
        content.spacing = ThemeMetrics.space12
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(content)

        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: row.topAnchor, constant: ThemeMetrics.space12),
            content.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -ThemeMetrics.space12),
            content.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: ThemeMetrics.space16),
            content.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -ThemeMetrics.space16),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: ThemeMetrics.touchTarget)
        ])
        return row
    }

    private func refreshJobStatus() {
        Task { [weak self] in
            guard let self else { return }
            let job = try? await environment.latestLocalPhotosJob()
            updateStatusRow(job)
        }
    }

    private func updateStatusRow(_ job: ImportJobDTO?) {
        statusRow?.removeFromSuperview()
        statusRow = nil
        guard let job else { return }
        let row = makeRow(
            titleKey: "import.title",
            bodyKey: Self.statusKey(for: job.state),
            action: #selector(handleOpenJob)
        )
        row.accessibilityHint = nil
        statusRow = row
        rowsStack.addArrangedSubview(row)
    }

    private static func statusKey(for state: String) -> String {
        switch state {
        case ImportJobState.running.rawValue:
            return "import.enumerating"
        case ImportJobState.paused.rawValue, ImportJobState.pausedAuto.rawValue:
            return "import.pause"
        case ImportJobState.partialFailed.rawValue, ImportJobState.failed.rawValue:
            return "import.partial_failed"
        case ImportJobState.canceled.rawValue:
            return "common.cancel"
        default:
            return "import.done"
        }
    }

    @objc private func handleBack() {
        if let navigationController, navigationController.viewControllers.first != self {
            navigationController.popViewController(animated: true)
        } else { dismiss(animated: true) }
    }

    @objc private func handleLocalSource(_ sender: UIControl) {
        managementConnection = sender.accessibilityIdentifier?.hasSuffix(".reselect") == true
        let sheet = UIAlertController(
            title: L10n.string("sources.add"),
            message: nil,
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(
            title: L10n.string("source.local_photos.title"),
            style: .default,
            handler: { [weak self] _ in self?.handleLocalPhotos() }
        ))
        sheet.addAction(UIAlertAction(
            title: L10n.string("source.local_files.choose_files"),
            style: .default,
            handler: { [weak self] _ in self?.handleLocalFiles() }
        ))
        sheet.addAction(UIAlertAction(title: L10n.string("source.local_files.choose_folder"), style: .default) { [weak self] _ in
            guard let self else { return }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
            picker.delegate = self
            present(picker, animated: true)
        })
        sheet.addAction(UIAlertAction(
            title: L10n.string("common.cancel"),
            style: .cancel
        ))
        sheet.popoverPresentationController?.sourceView = sender
        sheet.popoverPresentationController?.sourceRect = sender.bounds
        present(sheet, animated: true)
    }

    private func handleLocalPhotos() {
        let permission = PhotoPermissionViewController(environment: environment)
        permission.onConnected = { [weak self] ids in self?.completeConnection(sourceIDs: ids) }
        show(permission)
    }

    @objc private func handleICloudPhotos() {
        managementConnection = false
        let permission = PhotoPermissionViewController(environment: environment)
        permission.onConnected = { [weak self] ids in self?.completeConnection(sourceIDs: ids) }
        show(permission)
    }

    private func handleLocalFiles() {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [UTType.image],
            asCopy: false
        )
        picker.allowsMultipleSelection = true
        picker.delegate = self
        present(picker, animated: true)
    }

    @objc private func handleOpenJob() {
        Task { [weak self] in
            guard let self, let job = try? await environment.latestLocalPhotosJob() else { return }
            let runner = environment.openRunner(jobID: job.id)
            show(ImportProgressViewController(runner: runner, environment: environment))
        }
    }

    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        guard !connecting, !urls.isEmpty else { return }
        connecting = true
        Task { [weak self] in
            guard let self else { return }
            defer { connecting = false }
            do {
                var sourceIDs: [String] = []
                var selectedAssetIDs: Set<String> = []
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let isDirectory = (try url.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true
                    let sourceID = try await environment.connectLocalFileReferences(root: url)
                    sourceIDs.append(sourceID)
                    if !isDirectory {
                        let items = try await environment.assets.libraryItems(includeRemote: true, remoteSourceID: sourceID)
                        selectedAssetIDs.formUnion(items.map(\.id))
                    }
                }
                completeConnection(sourceIDs: sourceIDs, initialSelection: selectedAssetIDs)
            } catch {
                let alert = UIAlertController(title: L10n.string("source.local_reference.reselect"), message: L10n.string("source.local_reference.unavailable"), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: L10n.string("common.done"), style: .default))
                present(alert, animated: true)
            }
        }
    }

    private func completeConnection(sourceIDs: [String], managementOnly: Bool = false, initialSelection: Set<String> = []) {
        let managementOnly = managementOnly || managementConnection
        managementConnection = false
        guard !sourceIDs.isEmpty else { return }
        if !managementOnly, let onConnected {
            onConnected(sourceIDs, initialSelection)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                if !managementOnly, onboarding {
                    let editor = FrameEditViewController(
                        environment: environment,
                        frameID: nil,
                        routeToMainAfterSave: true,
                        sourceIDs: Set(sourceIDs),
                        initialSelection: initialSelection
                    )
                    if let navigationController {
                        navigationController.popToViewController(self, animated: false)
                        show(editor)
                    } else if presentedViewController != nil {
                        dismiss(animated: true) { [weak self] in self?.show(editor) }
                    } else {
                        show(editor)
                    }
                    return
                }
                let showResult = { [weak self] in
                    guard let self else { return }
                    let alert = UIAlertController(title: AIText.value("Source connected", "来源已连接"), message: AIText.value("Choose photos in a frame to display them.", "请在相框中确认要展示的照片。"), preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: L10n.string("frames.choose_content"), style: .default) { [weak self] _ in self?.chooseContent(sourceIDs: sourceIDs, initialSelection: initialSelection) })
                    alert.addAction(UIAlertAction(title: L10n.string("common.done"), style: .cancel))
                    present(alert, animated: true)
                }
                if let navigationController {
                    navigationController.popToViewController(self, animated: false)
                    showResult()
                } else if presentedViewController != nil {
                    dismiss(animated: true, completion: showResult)
                } else { showResult() }
            } catch {
                let alert = UIAlertController(title: AIText.value("Unable to continue", "暂时无法继续"), message: AIText.value("Your source is connected. Please try again from Sources.", "来源已连接，请从来源页重试。"), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: L10n.string("common.done"), style: .default))
                present(alert, animated: true)
            }
        }
    }

    private func show(_ controller: UIViewController) {
        if let navigationController {
            navigationController.pushViewController(controller, animated: true)
        } else {
            controller.modalPresentationStyle = .fullScreen
            present(controller, animated: true)
        }
    }
}

private final class SourceTextLabel: UILabel {
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0 && abs(preferredMaxLayoutWidth - bounds.width) > 0.5 {
            preferredMaxLayoutWidth = bounds.width
        }
    }
}
