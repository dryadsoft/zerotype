import SwiftUI
import UIKit
import ZeroTypeCore

struct IOSSettingsView: View {
    @ObservedObject var controller: IOSAppController
    @State private var editingProvider: AIProvider = .gemini
    @State private var apiKeyInput: String = ""
    @State private var saveMessage: String?
    @State private var testStatus: TestStatus = .idle
    @State private var availableModels: [String] = []
    @State private var isLoadingModels = false
    @State private var modelsError: String?

    enum TestStatus: Equatable {
        case idle
        case testing
        case success(String)
        case failure(String)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("기본 사용 AI & 자동 폴백 (전체 공통)") {
                    Picker("1순위 (기본 사용)", selection: $controller.settings.provider) {
                        ForEach(AIProvider.allCases) { provider in
                            let status = controller.hasAPIKey(for: provider) ? "키 설정됨" : "키 미설정"
                            Text("\(provider.displayName) (\(status))").tag(provider)
                        }
                    }

                    Toggle("오류·한도 초과 시 자동 전환 (Failover)", isOn: $controller.settings.enableProviderFailover)

                    if controller.settings.enableProviderFailover {
                        let order = [controller.settings.provider] + controller.settings.resolvedFallbackOrder()
                        ScrollView(.horizontal, showsIndicators: false) {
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
                                        index == 0 ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
                                        in: Capsule()
                                    )
                                }
                            }
                        }

                        Button("2·3순위 바꾸기") {
                            controller.settings.swapFallbackOrder()
                        }
                        .font(.subheadline)
                    }

                    Text("항상 위 '1순위' AI부터 시도하며, 키가 없는 제공자는 건너뜁니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle("AI 문장 다듬기", isOn: Binding(
                        get: { controller.settings.isCleanupActive },
                        set: { enabled in
                            controller.settings.enableAICleanup = enabled
                            if enabled && controller.settings.cleanupStyle == .raw {
                                controller.settings.cleanupStyle = .polish
                            } else if !enabled {
                                controller.settings.cleanupStyle = .raw
                            }
                        }
                    ))

                    Picker("후처리 스타일", selection: Binding(
                        get: { controller.settings.cleanupStyle },
                        set: { style in
                            controller.settings.cleanupStyle = style
                            controller.settings.enableAICleanup = (style != .raw)
                        }
                    )) {
                        ForEach(CleanupStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }

                    Text(controller.settings.cleanupStyle.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Picker("기본 언어", selection: $controller.settings.languageHint) {
                        ForEach(LanguageHint.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                }

                Section("제공자별 API 키 & 모델 설정") {
                    Picker("설정할 제공자", selection: $editingProvider) {
                        ForEach(AIProvider.allCases) { provider in
                            let badge = controller.hasAPIKey(for: provider) ? " ✓" : ""
                            Text("\(provider.displayName)\(badge)").tag(provider)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text("여기서 탭을 바꿔도 위 '1순위 (기본 사용)' AI는 바뀌지 않습니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    SecureField("\(editingProvider.displayName) API 키 입력", text: $apiKeyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    HStack {
                        Button("저장") {
                            saveKey()
                        }
                        .buttonStyle(.borderedProminent)

                        Spacer()

                        Button {
                            runConnectionTest()
                        } label: {
                            if testStatus == .testing {
                                ProgressView()
                            } else {
                                Text("\(editingProvider.displayName) 연결 테스트")
                            }
                        }
                        .disabled(testStatus == .testing)
                    }

                    if let saveMessage {
                        Text(saveMessage)
                            .font(.caption)
                            .foregroundStyle(.green)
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

                    if let url = URL(string: editingProvider.apiKeyURLString) {
                        Link("\(editingProvider.displayName) API 키 발급 ↗", destination: url)
                            .font(.caption)
                    }

                    switch editingProvider {
                    case .gemini:
                        TextField("Gemini 모델", text: $controller.settings.geminiModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    case .openai:
                        TextField("STT 모델", text: $controller.settings.openAISTTModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("다듬기 모델", text: $controller.settings.openAICleanupModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    case .groq:
                        TextField("STT 모델", text: $controller.settings.groqSTTModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        ScrollView(.horizontal, showsIndicators: false) {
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
                                    .padding(.vertical, 5)
                                    .background(
                                        isSelected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
                                        in: Capsule()
                                    )
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        Text("한국어·한영 혼용 정확도는 whisper-large-v3 + '언어: 한국어' 조합을 추천합니다.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        TextField("다듬기 모델", text: $controller.settings.groqCleanupModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    Button(isLoadingModels ? "조회 중..." : "사용 가능한 모델 조회") {
                        fetchAvailableModels()
                    }
                    .disabled(isLoadingModels)
                    .font(.subheadline)
                    if let modelsError {
                        Text(modelsError)
                            .font(.caption)
                            .foregroundStyle(.red)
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
                                    .padding(.vertical, 5)
                                    .background(
                                        isSelected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
                                        in: Capsule()
                                    )
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    Button("모델 기본값 복원") {
                        controller.settings.resetModelsToDefaults(for: editingProvider)
                    }
                }

                Section("개인 사전 & 추가 지시사항") {
                    TextField("개인 사전 (쉼표로 구분)", text: $controller.settings.personalDictionary, axis: .vertical)
                        .lineLimit(2...5)
                    TextField("추가 스타일 지시사항", text: $controller.settings.customInstructions, axis: .vertical)
                        .lineLimit(2...5)
                }

                Section("iPhone 키보드 설정 가이드") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. 아래 버튼으로 iOS 설정 → ZeroType 열기")
                        Text("2. 키보드 → ZeroType 켜기")
                        Text("3. \"전체 접근 허용\" 켜기 (App Group 공유·키보드 자동 입력에 필요)")
                        Text("4. 카톡·슬랙·메모에서 지구본(🌐)으로 ZeroType 키보드 전환")
                        Text("5. 마이크 탭 → 말하기 → 이전 앱으로 돌아오면 자동 입력!")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    HStack {
                        Image(systemName: controller.isAppGroupActive ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(controller.isAppGroupActive ? .green : .orange)
                        Text(controller.isAppGroupActive ? "App Group 공유 저장소 연결됨" : "App Group 미연결 (Xcode Signing 확인)")
                            .font(.caption)
                    }

                    Button("iOS 앱 설정 열기") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
            }
            .navigationTitle("설정")
            .onAppear {
                editingProvider = controller.settings.provider
                apiKeyInput = controller.storedAPIKey(for: editingProvider)
            }
            .onChange(of: editingProvider) { _, newProvider in
                apiKeyInput = controller.storedAPIKey(for: newProvider)
                saveMessage = nil
                testStatus = .idle
                availableModels = []
                modelsError = nil
            }
        }
    }

    private func saveKey() {
        let target = editingProvider
        do {
            try controller.saveAPIKey(apiKeyInput, for: target)
            let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            saveMessage = trimmed.isEmpty ? "키가 삭제되었습니다." : "공유 저장소에 안전하게 저장되었습니다."
            testStatus = .idle
        } catch {
            saveMessage = "저장 실패: \(error.localizedDescription)"
        }
    }

    private func runConnectionTest() {
        let target = editingProvider
        let candidate = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = candidate.isEmpty ? controller.effectiveAPIKey(for: target) : candidate
        testStatus = .testing
        Task {
            do {
                try await controller.testConnection(for: target, using: key)
                testStatus = .success("\(target.displayName) 연결 성공!")
            } catch {
                testStatus = .failure(error.localizedDescription)
            }
        }
    }

    private func fetchAvailableModels() {
        let target = editingProvider
        let candidate = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = candidate.isEmpty ? controller.effectiveAPIKey(for: target) : candidate
        isLoadingModels = true
        modelsError = nil
        Task {
            defer { isLoadingModels = false }
            do {
                availableModels = try await controller.fetchAvailableModels(for: target, using: key)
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
