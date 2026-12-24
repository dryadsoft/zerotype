import AppKit
import SwiftUI
import ZeroTypeCore

private enum ShortcutRecorderTarget: Hashable {
    case cycleProvider
    case cycleStyle
}

struct SettingsView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var audioDeviceManager: AudioInputDeviceManager

    @State private var selectedTab: SettingsTab = .general
    @State private var editingProvider: AIProvider = .gemini
    @State private var apiKeyInput: String = ""
    @State private var keySaveFeedback: String?
    @State private var testStatus: ConnectionTestStatus = .idle
    @State private var availableModels: [String] = []
    @State private var isLoadingModels = false
    @State private var modelsError: String?
    @State private var activeRecorder: ShortcutRecorderTarget?
    @State private var shortcutHint: String?
    @State private var shortcutMonitor: Any?

    enum SettingsTab: Hashable {
        case general
        case engine
        case prompt
        case permissions
    }

    enum ConnectionTestStatus: Equatable {
        case idle
        case testing
        case success(String)
        case failure(String)
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            generalTab
                .tabItem { Label("일반", systemImage: "slider.horizontal.3") }
                .tag(SettingsTab.general)

            engineTab
                .tabItem { Label("AI 엔진", systemImage: "sparkles") }
                .tag(SettingsTab.engine)

            promptTab
                .tabItem { Label("다듬기 & 사전", systemImage: "text.quote") }
                .tag(SettingsTab.prompt)

            permissionsTab
                .tabItem { Label("권한", systemImage: "lock.shield") }
                .tag(SettingsTab.permissions)
        }
        .frame(width: 560, height: 500)
        .onAppear {
            editingProvider = controller.settings.provider
            loadAPIKeyInput(for: editingProvider)
            permissions.refresh()
            audioDeviceManager.refreshDevices()
        }
        .onDisappear {
            stopShortcutRecording()
            controller.stopMicTest()
        }
        .onChange(of: selectedTab) { _, newTab in
            stopShortcutRecording()
            if newTab != .general {
                controller.stopMicTest()
            }
        }
        .onChange(of: controller.settings.selectedInputDeviceUID) { _, _ in
            if controller.isMicTesting {
                controller.stopMicTest()
            }
            controller.keepSettingsWindowInFront()
        }
        .onChange(of: controller.settings.hotkey) { _, _ in
            controller.keepSettingsWindowInFront()
        }
        .onChange(of: controller.settings.triggerMode) { _, _ in
            controller.keepSettingsWindowInFront()
        }
        .onChange(of: controller.settings.languageHint) { _, _ in
            controller.keepSettingsWindowInFront()
        }
        .onChange(of: controller.settings.cleanupStyle) { _, _ in
            controller.keepSettingsWindowInFront()
        }
        .onChange(of: controller.settings.provider) { _, _ in
            controller.keepSettingsWindowInFront()
        }
        .onChange(of: editingProvider) { _, newProvider in
            loadAPIKeyInput(for: newProvider)
            testStatus = .idle
            keySaveFeedback = nil
            availableModels = []
            modelsError = nil
        }
    }

    private var generalTab: some View {
        Form {
            Section("단축키") {
                Picker("녹음 단축키", selection: $controller.settings.hotkey) {
                    ForEach(HotkeyOption.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Picker("작동 방식", selection: $controller.settings.triggerMode) {
                    ForEach(TriggerMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Text(controller.settings.triggerMode.shortDescription + " 녹음 중 Esc를 누르면 취소됩니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("빠른 전환 단축키") {
                shortcutRow(
                    title: "AI 제공자 전환",
                    subtitle: "API 키가 등록된 제공자 순환",
                    target: .cycleProvider,
                    shortcut: $controller.settings.cycleProviderShortcut,
                    defaultShortcut: .defaultCycleProvider
                )

                shortcutRow(
                    title: "변환 모드 전환",
                    subtitle: "정제 → 요약 → 프롬프트 → 정중 → 최소 → 원문",
                    target: .cycleStyle,
                    shortcut: $controller.settings.cycleStyleShortcut,
                    defaultShortcut: .defaultCycleStyle
                )

                if let shortcutHint {
                    Text(shortcutHint)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if controller.settings.cycleProviderShortcut.isEnabled
                    && controller.settings.cycleStyleShortcut.isEnabled
                    && controller.settings.cycleProviderShortcut.matchesKeyCombo(controller.settings.cycleStyleShortcut) {
                    Label("두 전환 단축키가 같습니다. 서로 다른 조합으로 설정해주세요.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Text("키 버튼을 누른 뒤 원하는 조합(예: ⌘/⌥/⌃/⇧ + 키)을 누르세요. Esc는 취소, Delete는 끄기입니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("마이크 입력") {
                let defaultName = audioDeviceManager.systemDefaultDevice?.name ?? "감지 안 됨"
                Picker("입력 마이크", selection: $controller.settings.selectedInputDeviceUID) {
                    Text("시스템 기본값 (\(defaultName))").tag(String?.none)
                    ForEach(audioDeviceManager.devices) { device in
                        Text(device.displayLabel).tag(Optional(device.id))
                    }
                }

                if audioDeviceManager.currentInputDevice(preferredUID: controller.settings.selectedInputDeviceUID)?.isBluetooth == true {
                    Label(
                        "블루투스 헤드셋 마이크는 macOS HFP 전환 시 무음·끊김이 발생할 수 있습니다. 'MacBook Pro 마이크' 선택을 권장합니다.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }

                HStack(spacing: 10) {
                    Button("목록 새로고침") {
                        audioDeviceManager.refreshDevices()
                    }
                    Button(controller.isMicTesting ? "테스트 중지" : "마이크 테스트") {
                        controller.toggleMicTest()
                    }
                    if controller.isMicTesting {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.secondary.opacity(0.18))
                                Capsule()
                                    .fill(controller.micTestLevel > 0.12 ? Color.green : Color.orange)
                                    .frame(width: max(4, geo.size.width * CGFloat(controller.micTestLevel)))
                                    .animation(.easeOut(duration: 0.06), value: controller.micTestLevel)
                            }
                        }
                        .frame(height: 8)
                    }
                }
            }

            Section("언어 및 입력") {
                Picker("기본 언어", selection: $controller.settings.languageHint) {
                    ForEach(LanguageHint.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }

                Toggle("선택 텍스트 음성 편집 (Speak-to-Edit)", isOn: $controller.settings.enableSpeakToEdit)
                Text("텍스트를 드래그한 상태에서 단축키를 눌러 말하면 수정·번역·요약 후 선택 영역에 덮어씁니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("현재 커서 위치에 자동 붙여넣기 (Cmd+V)", isOn: $controller.settings.autoPaste)
                Toggle("붙여넣기 후 기존 클립보드 복원", isOn: $controller.settings.restoreClipboard)
                    .disabled(!controller.settings.autoPaste)
                Toggle("시작/완료 효과음 재생", isOn: $controller.settings.soundFeedback)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 4)
    }

    private var engineTab: some View {
        Form {
            Section("기본 사용 AI & 자동 폴백 (전체 공통)") {
                Picker("1순위 (기본 사용)", selection: $controller.settings.provider) {
                    ForEach(AIProvider.allCases) { provider in
                        let status = controller.hasAPIKey(for: provider) ? "키 설정됨" : "키 미설정"
                        Text("\(provider.displayName) (\(status))").tag(provider)
                    }
                }

                Toggle("오류·한도 초과 시 다음 AI로 자동 전환 (Failover)", isOn: $controller.settings.enableProviderFailover)

                if controller.settings.enableProviderFailover {
                    let order = [controller.settings.provider] + controller.settings.resolvedFallbackOrder()
                    HStack(spacing: 6) {
                        ForEach(Array(order.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Image(systemName: "arrow.right")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            let hasKey = controller.hasAPIKey(for: item)
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(hasKey ? Color.green : Color.secondary.opacity(0.4))
                                    .frame(width: 6, height: 6)
                                Text("\(index + 1)순위 \(item.displayName)")
                                    .font(.caption.weight(index == 0 ? .bold : .regular))
                                    .foregroundStyle(hasKey ? .primary : .secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                index == 0 ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1),
                                in: Capsule()
                            )
                        }
                        Spacer()
                        Button("2·3순위 바꾸기") {
                            controller.settings.swapFallbackOrder()
                        }
                        .font(.caption)
                    }
                }

                Text("항상 위 '1순위' AI부터 시도하며, 키가 없는 제공자는 건너뜁니다. 오류(401/403/404/429/5xx)·네트워크 문제 시 다음 순위로 자동 전환됩니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("AI 문장 다듬기 / 정제 (Typeless · Handy 스타일)", isOn: Binding(
                    get: { controller.settings.isCleanupActive },
                    set: { enabled in
                        controller.setCleanupStyle(enabled ? (controller.settings.cleanupStyle == .raw ? .polish : controller.settings.cleanupStyle) : .raw)
                    }
                ))
            }

            Section("제공자별 API 키 & 모델 설정") {
                Picker("설정할 제공자", selection: $editingProvider) {
                    ForEach(AIProvider.allCases) { provider in
                        let badge = controller.hasAPIKey(for: provider) ? " ✓" : ""
                        Text("\(provider.displayName)\(badge)").tag(provider)
                    }
                }
                .pickerStyle(.segmented)

                Text("여기서 탭을 바꿔도 위 '1순위 (기본 사용)' AI는 바뀌지 않습니다. · \(editingProvider.tagline)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    SecureField("\(editingProvider.displayName) API 키 입력", text: $apiKeyInput)
                        .textFieldStyle(.roundedBorder)
                    Button("저장") {
                        saveCurrentAPIKey()
                    }
                    .buttonStyle(.borderedProminent)
                }

                if controller.isUsingEnvFallback(for: editingProvider) {
                    Label(
                        "환경변수 \(editingProvider.envVarName)에서 키를 불러와 사용 중입니다.",
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.blue)
                } else if let keySaveFeedback {
                    Text(keySaveFeedback)
                        .font(.caption)
                        .foregroundStyle(.green)
                } else if !controller.hasAPIKey(for: editingProvider) {
                    Text("키가 설정되지 않았습니다. 환경변수 \(editingProvider.envVarName) 또는 위 입력란에 저장하세요.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                HStack {
                    if let url = URL(string: editingProvider.apiKeyURLString) {
                        Link("\(editingProvider.displayName) API 키 발급 ↗", destination: url)
                            .font(.caption)
                    }
                    Spacer()
                    Text("~/Library/Application Support/ZeroType/secrets.json (0600)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Divider()

                switch editingProvider {
                case .gemini:
                    TextField("Gemini 모델", text: $controller.settings.geminiModel)
                case .openai:
                    TextField("음성 인식(STT) 모델", text: $controller.settings.openAISTTModel)
                    TextField("AI 다듬기 모델", text: $controller.settings.openAICleanupModel)
                        .disabled(!controller.settings.isCleanupActive)
                case .groq:
                    TextField("음성 인식(STT) 모델", text: $controller.settings.groqSTTModel)
                    HStack(spacing: 6) {
                        let sttPresets: [(id: String, label: String)] = [
                            ("whisper-large-v3", "whisper-large-v3 (정확도 추천)"),
                            ("whisper-large-v3-turbo", "whisper-large-v3-turbo (초고속)")
                        ]
                        ForEach(sttPresets, id: \.id) { preset in
                            let isSelected = controller.settings.groqSTTModel == preset.id
                            Button(preset.label) {
                                controller.settings.groqSTTModel = preset.id
                            }
                            .font(.caption2.monospaced())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
                                in: Capsule()
                            )
                            .buttonStyle(.plain)
                        }
                    }
                    Text("한국어·한영 혼용 정확도는 whisper-large-v3 + 일반 탭 '언어: 한국어' 조합을 추천합니다.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("AI 다듬기 모델", text: $controller.settings.groqCleanupModel)
                        .disabled(!controller.settings.isCleanupActive)
                }

                HStack(spacing: 8) {
                    Button(isLoadingModels ? "조회 중..." : "사용 가능한 모델 조회") {
                        fetchAvailableModels()
                    }
                    .disabled(isLoadingModels)
                    if let modelsError {
                        Text(modelsError)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    }
                }
                if !availableModels.isEmpty {
                    let currentModel = currentEditableModel(for: editingProvider)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(availableModels.prefix(6), id: \.self) { model in
                                let isSelected = currentModel == model
                                Button(model) {
                                    applySelectedModel(model, for: editingProvider)
                                }
                                .font(.caption2.monospaced())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    isSelected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
                                    in: Capsule()
                                )
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                HStack {
                    Button("기본값 복원") {
                        controller.settings.resetModelsToDefaults(for: editingProvider)
                    }
                    Spacer()
                    Button(action: runConnectionTest) {
                        if testStatus == .testing {
                            ProgressView()
                                .controlSize(.small)
                                .padding(.horizontal, 8)
                        } else {
                            Text("\(editingProvider.displayName) 연결 테스트")
                        }
                    }
                    .disabled(testStatus == .testing)
                }

                switch testStatus {
                case .idle, .testing:
                    EmptyView()
                case .success(let msg):
                    Label(msg, systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                case .failure(let msg):
                    Label(msg, systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.top, 4)
    }

    private var promptTab: some View {
        Form {
            Section("후처리 스타일 (Typeless / Handy 모드)") {
                Picker("정제 스타일", selection: Binding(
                    get: { controller.settings.cleanupStyle },
                    set: { controller.setCleanupStyle($0) }
                )) {
                    ForEach(CleanupStyle.allCases) { style in
                        Label(style.displayName, systemImage: style.iconName).tag(style)
                    }
                }

                Text(controller.settings.cleanupStyle.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("개인 사전 (고유명사·전문용어)") {
                Text("쉼표(,) 또는 줄바꿈으로 구분해서 적어두면 음성 인식과 다듬기 정확도가 높아집니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextEditor(text: $controller.settings.personalDictionary)
                    .font(.system(size: 13))
                    .frame(minHeight: 110)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                Text("예: ZeroType, SwiftUI, Supabase, React Native, 쿠버네티스")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("추가 스타일 지시사항 (선택)") {
                Text("원하는 말투나 포맷 규칙을 자유롭게 적을 수 있습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextEditor(text: $controller.settings.customInstructions)
                    .font(.system(size: 13))
                    .frame(minHeight: 110)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                Text("예: 가능하면 간결한 존댓말로 다듬고, 영문 기술 용어는 번역하지 말고 그대로 유지해줘.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 4)
    }

    private var permissionsTab: some View {
        Form {
            Section("필수 권한 상태") {
                permissionRow(
                    title: "마이크 접근",
                    subtitle: "음성을 녹음해 텍스트로 변환하기 위해 필요합니다.",
                    granted: permissions.microphoneGranted,
                    requestTitle: "권한 요청",
                    onRequest: {
                        Task {
                            _ = await permissions.requestMicrophoneAccess()
                        }
                    },
                    onOpenSettings: {
                        permissions.openMicrophoneSettings()
                    }
                )

                permissionRow(
                    title: "손쉬운 사용 (Accessibility)",
                    subtitle: "글로벌 단축키 감지와 현재 커서 위치 자동 붙여넣기(Cmd+V)에 필요합니다.",
                    granted: permissions.accessibilityGranted,
                    requestTitle: "허용 창 열기",
                    onRequest: {
                        permissions.requestAccessibilityAccess()
                    },
                    onOpenSettings: {
                        permissions.openAccessibilitySettings()
                    }
                )

                HStack {
                    Text("권한을 변경한 뒤 상태가 갱신되지 않으면 새로고침하세요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("상태 새로고침") {
                        permissions.refresh()
                    }
                }
            }

            Section("빠른 사용 안내") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. AI 엔진 탭에서 Gemini / OpenAI / Groq 중 하나의 API 키를 저장하세요.")
                    Text("2. 위 두 권한(마이크, 손쉬운 사용)을 모두 허용하세요.")
                    Text("3. 아무 앱의 입력창에 커서를 두고 \(controller.settings.hotkey.displayName)를 눌러 말해보세요.")
                    Text("4. 말하다가 정정하거나 추임새가 들어가도 AI가 깔끔하게 정리해서 입력합니다.")
                    Text("5. 텍스트를 드래그한 뒤 단축키를 누르고 \"더 공손하게 바꿔줘\", \"영어로 번역해줘\"처럼 말하면 Speak-to-Edit 모드로 바로 덮어씁니다.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 4)
    }

    private func shortcutRow(
        title: String,
        subtitle: String,
        target: ShortcutRecorderTarget,
        shortcut: Binding<KeyShortcut>,
        defaultShortcut: KeyShortcut
    ) -> some View {
        let isRecording = (activeRecorder == target)
        return HStack(spacing: 10) {
            Toggle(isOn: shortcut.isEnabled) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)

            Spacer()

            Button {
                if isRecording {
                    stopShortcutRecording()
                } else {
                    startShortcutRecording(for: target)
                }
            } label: {
                Text(isRecording ? "키 입력 중... (Esc)" : shortcut.wrappedValue.displayString)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(isRecording ? Color.accentColor : (shortcut.wrappedValue.isEnabled ? .primary : .secondary))
                    .frame(minWidth: 112)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        isRecording ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(isRecording ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)

            Button {
                stopShortcutRecording()
                shortcut.wrappedValue = defaultShortcut
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .help("기본값(\(defaultShortcut.keyComboString))으로 복원")
        }
    }

    private func startShortcutRecording(for target: ShortcutRecorderTarget) {
        stopShortcutRecording()
        activeRecorder = target
        shortcutHint = nil
        controller.setShortcutRecording(true)

        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let keyCode = event.keyCode
            let hasModifier = !flags.isEmpty

            if !hasModifier && keyCode == 53 {
                stopShortcutRecording()
                return nil
            }
            if !hasModifier && (keyCode == 51 || keyCode == 117) {
                if target == .cycleProvider {
                    controller.settings.cycleProviderShortcut.isEnabled = false
                } else {
                    controller.settings.cycleStyleShortcut.isEnabled = false
                }
                stopShortcutRecording()
                return nil
            }
            if !hasModifier {
                shortcutHint = "⌘, ⌥, ⌃, ⇧ 중 하나 이상을 함께 눌러주세요."
                return nil
            }

            let newShortcut = KeyShortcut(
                keyCode: keyCode,
                command: flags.contains(.command),
                option: flags.contains(.option),
                control: flags.contains(.control),
                shift: flags.contains(.shift),
                isEnabled: true
            )
            if target == .cycleProvider {
                controller.settings.cycleProviderShortcut = newShortcut
            } else {
                controller.settings.cycleStyleShortcut = newShortcut
            }
            stopShortcutRecording()
            return nil
        }
    }

    private func stopShortcutRecording() {
        if let monitor = shortcutMonitor {
            NSEvent.removeMonitor(monitor)
            shortcutMonitor = nil
        }
        activeRecorder = nil
        shortcutHint = nil
        controller.setShortcutRecording(false)
    }

    private func permissionRow(
        title: String,
        subtitle: String,
        granted: Bool,
        requestTitle: String,
        onRequest: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.title3)
                .foregroundStyle(granted ? Color.green : Color.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if granted {
                Text("허용됨")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                HStack(spacing: 6) {
                    Button(requestTitle, action: onRequest)
                    Button("설정 열기", action: onOpenSettings)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func loadAPIKeyInput(for provider: AIProvider) {
        apiKeyInput = controller.storedAPIKey(for: provider)
    }

    private func saveCurrentAPIKey() {
        let provider = editingProvider
        do {
            try controller.saveAPIKey(apiKeyInput, for: provider)
            let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            keySaveFeedback = trimmed.isEmpty ? "저장된 키를 삭제했습니다." : "안전하게 저장되었습니다 (파일 권한 0600)."
            testStatus = .idle
        } catch {
            keySaveFeedback = "저장 실패: \(error.localizedDescription)"
        }
    }

    private func runConnectionTest() {
        let provider = editingProvider
        let candidateKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        testStatus = .testing
        Task {
            do {
                let effectiveKey = candidateKey.isEmpty ? controller.effectiveAPIKey(for: provider) : candidateKey
                try await controller.testConnection(for: provider, using: effectiveKey)
                testStatus = .success("\(provider.displayName) 연결에 성공했습니다!")
            } catch {
                testStatus = .failure(error.localizedDescription)
            }
        }
    }

    private func fetchAvailableModels() {
        let provider = editingProvider
        let candidateKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveKey = candidateKey.isEmpty ? controller.effectiveAPIKey(for: provider) : candidateKey
        isLoadingModels = true
        modelsError = nil
        Task {
            defer { isLoadingModels = false }
            do {
                availableModels = try await controller.fetchAvailableModels(for: provider, using: effectiveKey)
            } catch {
                modelsError = error.localizedDescription
            }
        }
    }

    private func currentEditableModel(for provider: AIProvider) -> String {
        switch provider {
        case .gemini: return controller.settings.geminiModel
        case .openai: return controller.settings.openAICleanupModel
        case .groq: return controller.settings.groqCleanupModel
        }
    }

    private func applySelectedModel(_ model: String, for provider: AIProvider) {
        switch provider {
        case .gemini: controller.settings.geminiModel = model
        case .openai: controller.settings.openAICleanupModel = model
        case .groq: controller.settings.groqCleanupModel = model
        }
    }
}
