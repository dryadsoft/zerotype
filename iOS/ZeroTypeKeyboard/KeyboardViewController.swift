import SwiftUI
import UIKit
import ZeroTypeCore

@MainActor
final class KeyboardViewController: UIInputViewController {
    private let viewModel = KeyboardViewModel()
    private let settingsStore = SharedAppConfig.makeSettingsStore()
    private let historyStore = SharedAppConfig.makeHistoryStore()
    private let bridgeStore = SharedAppConfig.makeBridgeStore()

    private var hostingController: UIHostingController<KeyboardView>?
    nonisolated(unsafe) private var darwinToken: DarwinNotificationHelper.ObserverToken?
    private var backspaceTimer: Timer?
    private var pollTimer: Timer?
    private var toastTask: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        setupKeyboardView()
        setupHeightConstraint()
        darwinToken = DarwinNotificationHelper.observeBridgeUpdated { [weak self] in
            self?.syncSharedStateAndConsumeResult()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshContext()
        syncSharedStateAndConsumeResult()
        startLightweightPolling()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopTimers()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshSelection()
    }

    deinit {
        darwinToken?.invalidate()
    }

    private func setupKeyboardView() {
        let rootView = KeyboardView(
            model: viewModel,
            needsInputModeSwitchKey: needsInputModeSwitchKey,
            onStartVoice: { [weak self] in
                self?.launchMainAppForVoice()
            },
            onInsertEntry: { [weak self] entry in
                self?.insertText(entry.polishedText, toast: "입력됨")
            },
            onAdvanceKeyboard: { [weak self] in
                self?.advanceToNextInputMode()
            },
            onInsertSpace: { [weak self] in
                self?.textDocumentProxy.insertText(" ")
            },
            onInsertReturn: { [weak self] in
                self?.textDocumentProxy.insertText("\n")
            },
            onBackspaceDown: { [weak self] in
                self?.startBackspaceRepeat()
            },
            onBackspaceUp: { [weak self] in
                self?.stopBackspaceRepeat()
            }
        )

        let hosting = UIHostingController(rootView: rootView)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        hosting.view.backgroundColor = .clear

        addChild(hosting)
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        hosting.didMove(toParent: self)
        hostingController = hosting
    }

    private func setupHeightConstraint() {
        let heightConstraint = view.heightAnchor.constraint(equalToConstant: 212)
        heightConstraint.priority = .init(999)
        heightConstraint.isActive = true
    }

    private func refreshContext() {
        viewModel.hasFullAccess = hasFullAccess
        refreshSelection()
        guard hasFullAccess else { return }

        let settings = settingsStore.load()
        viewModel.activeProviderLabel = settings.provider.displayName
        viewModel.recentEntries = Array(historyStore.load().prefix(5))
    }

    private func refreshSelection() {
        let selected = textDocumentProxy.selectedText
        if let selected, !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            viewModel.selectedText = selected
        } else {
            viewModel.selectedText = nil
        }
    }

    private func syncSharedStateAndConsumeResult() {
        guard hasFullAccess else { return }

        if let ready = bridgeStore.consumeReadyResult(),
           let text = ready.resultText {
            insertText(text, toast: ready.mode == .edit ? "편집 완료" : "입력 완료")
            viewModel.bridgeStatus = .idle
            viewModel.recentEntries = Array(historyStore.load().prefix(5))
            return
        }

        let payload = bridgeStore.load()
        viewModel.bridgeStatus = payload.status
        viewModel.recentEntries = Array(historyStore.load().prefix(5))

        if payload.status == .error, let message = payload.statusMessage, !message.isEmpty {
            showToast(message, isError: true)
            bridgeStore.reset()
        }
    }

    private func insertText(_ text: String, toast: String) {
        textDocumentProxy.insertText(text)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast(toast, isError: false)
    }

    private func showToast(_ message: String, isError: Bool) {
        toastTask?.cancel()
        viewModel.toastMessage = message
        viewModel.toastIsError = isError
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            self?.viewModel.toastMessage = nil
        }
    }

    private func launchMainAppForVoice() {
        guard hasFullAccess else {
            showToast("전체 접근 허용 필요", isError: true)
            return
        }

        refreshSelection()
        let selected = viewModel.selectedText
        let mode: DictationMode = (selected?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? .edit : .dictation
        let requestID = UUID()

        bridgeStore.beginKeyboardRequest(requestID: requestID, mode: mode, selectedText: selected)
        viewModel.bridgeStatus = .recording
        DarwinNotificationHelper.postBridgeUpdated()

        guard let url = SharedAppConfig.makeDictateURL(requestID: requestID, mode: mode) else {
            showToast("URL 생성 실패", isError: true)
            return
        }

        openContainerURL(url)
    }

    private func openContainerURL(_ url: URL) {
        // Walk the responder chain without referencing UIApplication.shared (extension-safe)
        let selector = NSSelectorFromString("openURL:")
        var responder: UIResponder? = self
        while let current = responder {
            if current.responds(to: selector) {
                current.perform(selector, with: url)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }

    private func startBackspaceRepeat() {
        textDocumentProxy.deleteBackward()
        stopBackspaceRepeat()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.textDocumentProxy.deleteBackward()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        backspaceTimer = timer
    }

    private func stopBackspaceRepeat() {
        backspaceTimer?.invalidate()
        backspaceTimer = nil
    }

    private func startLightweightPolling() {
        pollTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncSharedStateAndConsumeResult()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopTimers() {
        stopBackspaceRepeat()
        pollTimer?.invalidate()
        pollTimer = nil
    }
}
