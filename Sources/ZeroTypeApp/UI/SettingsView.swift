import SwiftUI
import ZeroTypeCore

struct SettingsView: View {
    @ObservedObject var controller: AppController
    @ObservedObject var permissions: PermissionManager

    @State private var selectedTab: SettingsTab = .general
    @State private var apiKeyInput: String = ""
    @State private var keySaveFeedback: String?
    @State private var testStatus: ConnectionTestStatus = .idle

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
            loadAPIKeyInput(for: controller.settings.provider)
            permissions.refresh()
        }
        .onChange(of: controller.settings.provider) { _, newProvider in
            loadAPIKeyInput(for: newProvider)
            testStatus = .idle
            keySaveFeedback = nil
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
            Section("AI 제공자") {
                Picker("제공자", selection: $controller.settings.provider) {
                    ForEach(AIProvider.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .pickerStyle(.segmented)

                Text(controller.settings.provider.tagline)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("AI 문장 다듬기 (추임새 제거·말 정정·자동 목록화)", isOn: $controller.settings.enableAICleanup)
            }

            Section("자동 폴백 (Failover)") {
                Toggle("오류·한도 초과 시 다른 제공자로 자동 전환", isOn: $controller.settings.enableProviderFailover)

                if controller.settings.enableProviderFailover {
                    let order = [controller.settings.provider] + controller.settings.resolvedFallbackOrder()
                    HStack(spacing: 6) {
                        ForEach(Array(order.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Image(systemName: "arrow.right")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(controller.hasAPIKey(for: item) ? Color.green : Color.secondary.opacity(0.4))
                                    .frame(width: 6, height: 6)
                                Text("\(index + 1). \(item.displayName)")
                                    .font(.caption.weight(index == 0 ? .semibold : .regular))
                                    .foregroundStyle(controller.hasAPIKey(for: item) ? .primary : .secondary)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.1), in: Capsule())
                        }
                        Spacer()
                        Button("순서 바꾸기") {
                            controller.settings.swapFallbackOrder()
                        }
                        .font(.caption)
                    }

                    Text("2개 이상의 제공자 API 키를 저장하면 일시적 오류(429/5xx)나 네트워크 문제 시 자동으로 다음 제공자로 전환됩니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("API 키 (\(controller.settings.provider.displayName))") {
                HStack(spacing: 8) {
                    SecureField("\(controller.settings.provider.displayName) API 키 입력", text: $apiKeyInput)
                        .textFieldStyle(.roundedBorder)
                    Button("저장") {
                        saveCurrentAPIKey()
                    }
                    .buttonStyle(.borderedProminent)
                }

                if controller.isUsingEnvFallback(for: controller.settings.provider) {
                    Label(
                        "환경변수 \(controller.settings.provider.envVarName)에서 키를 불러와 사용 중입니다.",
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.blue)
                } else if let keySaveFeedback {
                    Text(keySaveFeedback)
                        .font(.caption)
                        .foregroundStyle(.green)
                } else if !controller.hasAPIKey(for: controller.settings.provider) {
                    Text("키가 설정되지 않았습니다. 환경변수 \(controller.settings.provider.envVarName) 또는 위 입력란에 저장하세요.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                HStack {
                    if let url = URL(string: controller.settings.provider.apiKeyURLString) {
                        Link("API 키 발급 페이지 열기 ↗", destination: url)
                            .font(.caption)
                    }
                    Spacer()
                    Text("저장 위치: ~/Library/Application Support/ZeroType/secrets.json (0600)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Section("모델 설정") {
                switch controller.settings.provider {
                case .gemini:
                    TextField("Gemini 모델", text: $controller.settings.geminiModel)
                case .openai:
                    TextField("음성 인식(STT) 모델", text: $controller.settings.openAISTTModel)
                    TextField("AI 다듬기 모델", text: $controller.settings.openAICleanupModel)
                        .disabled(!controller.settings.enableAICleanup)
                case .groq:
                    TextField("음성 인식(STT) 모델", text: $controller.settings.groqSTTModel)
                    TextField("AI 다듬기 모델", text: $controller.settings.groqCleanupModel)
                        .disabled(!controller.settings.enableAICleanup)
                }

                HStack {
                    Button("기본값 복원") {
                        controller.settings.resetModelsToDefaults(for: controller.settings.provider)
                    }
                    Spacer()
                    Button(action: runConnectionTest) {
                        if testStatus == .testing {
                            ProgressView()
                                .controlSize(.small)
                                .padding(.horizontal, 8)
                        } else {
                            Text("연결 테스트")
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
        let provider = controller.settings.provider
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
        let provider = controller.settings.provider
        let candidateKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        testStatus = .testing
        Task {
            do {
                let effectiveKey = candidateKey.isEmpty ? controller.effectiveAPIKey(for: provider) : candidateKey
                try await controller.testConnection(using: effectiveKey)
                testStatus = .success("\(provider.displayName) 연결에 성공했습니다!")
            } catch {
                testStatus = .failure(error.localizedDescription)
            }
        }
    }
}
