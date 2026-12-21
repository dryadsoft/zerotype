import SwiftUI
import ZeroTypeCore

struct DictateView: View {
    @ObservedObject var controller: IOSAppController
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if controller.isKeyboardSession {
                        keyboardSessionBanner
                    }

                    if !controller.hasAnyUsableAPIKey {
                        missingKeyCard
                    }

                    statusCard
                    recordControls

                    if !controller.lastResultText.isEmpty {
                        resultCard
                    }

                    if !controller.isKeyboardSession {
                        standaloneEditSection
                    }
                }
                .padding(16)
            }
            .navigationTitle("ZeroType")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 6) {
                        Text(controller.settings.cleanupStyle.shortName)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                        let extra = max(0, controller.configuredProviders.count - 1)
                        let label = (controller.settings.enableProviderFailover && extra > 0)
                            ? "\(controller.settings.provider.displayName) +\(extra)"
                            : controller.settings.provider.displayName
                        Text(label)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.14), in: Capsule())
                    }
                }
            }
        }
    }

    private var keyboardSessionBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: controller.activeMode == .edit ? "sparkles" : "keyboard")
                    .foregroundStyle(controller.activeMode == .edit ? Color.purple : Color.accentColor)
                Text(controller.activeMode == .edit ? "키보드 Speak-to-Edit 모드" : "키보드 받아쓰기 모드")
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }

            if let selected = controller.activeSelectedText, !selected.isEmpty {
                Text(selected)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            if controller.showReturnToKeyboardBanner {
                Label("완료되었습니다! 왼쪽 상단 뒤로가기로 이전 앱에 돌아가면 자동 입력됩니다.", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            } else {
                Text("말한 뒤 종료 버튼을 누르면 결과가 키보드에 자동 전달됩니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (controller.activeMode == .edit ? Color.purple : Color.accentColor).opacity(0.10),
            in: RoundedRectangle(cornerRadius: 14)
        )
    }

    private var missingKeyCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.fill")
                .foregroundStyle(.orange)
            Text("설정 탭에서 Gemini / Groq / OpenAI API 키를 등록해주세요.")
                .font(.caption)
            Spacer()
            Button("설정") {
                controller.selectedTab = .settings
            }
            .font(.caption.weight(.semibold))
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }

    private var statusCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 10, height: 10)
                Text(controller.phase.statusLabel)
                    .font(.headline)
                    .foregroundStyle(statusColor)
            }

            if controller.isRecording {
                HStack(spacing: 4) {
                    ForEach(Array(controller.levels.enumerated()), id: \.offset) { index, level in
                        let centerWeight = 1.0 - abs(CGFloat(index) - CGFloat(controller.levels.count - 1) / 2.0) / CGFloat(controller.levels.count)
                        let height = max(6, (level * 54) * (0.5 + 0.5 * centerWeight))
                        Capsule()
                            .fill(controller.activeMode == .edit ? Color.purple : Color.red)
                            .frame(width: 4, height: height)
                            .animation(.easeOut(duration: 0.06), value: level)
                    }
                }
                .frame(height: 58)

                Text(formatDuration(controller.elapsedSeconds))
                    .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else if controller.phase.isProcessing {
                ProgressView()
                    .controlSize(.large)
                    .padding(.vertical, 10)
            } else if case .error(let message) = controller.phase {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            } else {
                Text("버튼을 눌러 말하면 추임새 제거와 문장 정리를 마친 텍스트를 바로 생성합니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 150)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private var recordControls: some View {
        HStack(spacing: 20) {
            if controller.isRecording {
                Button {
                    controller.cancelRecording()
                } label: {
                    Image(systemName: "xmark")
                        .font(.title3.weight(.semibold))
                        .frame(width: 52, height: 52)
                        .background(Color.secondary.opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("녹음 취소")
            }

            Button {
                controller.toggleRecording()
            } label: {
                ZStack {
                    Circle()
                        .fill(buttonColor)
                        .frame(width: 82, height: 82)
                        .shadow(color: buttonColor.opacity(0.35), radius: 12, y: 6)

                    Image(systemName: controller.isRecording ? "stop.fill" : (controller.activeMode == .edit ? "sparkles" : "mic.fill"))
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .disabled(controller.phase.isProcessing)
            .accessibilityLabel(controller.isRecording ? "녹음 종료" : "녹음 시작")
        }
        .padding(.vertical, 4)
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("최근 결과")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if controller.lastResultMode == .edit {
                    Text("편집")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.purple)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.purple.opacity(0.14), in: Capsule())
                } else if let style = controller.lastResultStyle {
                    Text(style.shortName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }

                if let provider = controller.lastResultProvider {
                    let aiLabel = controller.lastResultModelName.map { "\(provider.displayName) · \($0)" } ?? provider.displayName
                    Text(aiLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    controller.copyText(controller.lastResultText)
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        copied = false
                    }
                } label: {
                    Label(copied ? "복사됨" : "복사", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                }

                ShareLink(item: controller.lastResultText) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                }
            }

            Text(controller.lastResultText)
                .font(.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var standaloneEditSection: some View {
        DisclosureGroup(isExpanded: $controller.useStandaloneEditSource) {
            VStack(alignment: .leading, spacing: 8) {
                Text("여기에 원문을 붙여넣고 녹음 버튼을 누르면 Speak-to-Edit으로 수정/번역/요약합니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $controller.standaloneEditSource)
                    .frame(minHeight: 90)
                    .padding(6)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(.top, 6)
        } label: {
            Label("앱 내에서 Speak-to-Edit 테스트", systemImage: "sparkles")
                .font(.subheadline.weight(.medium))
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var statusColor: Color {
        switch controller.phase {
        case .recording: return controller.activeMode == .edit ? .purple : .red
        case .editing: return .purple
        case .switchingProvider: return .orange
        case .transcribing, .cleaning: return .blue
        case .success: return .green
        case .error: return .red
        case .idle: return .secondary
        }
    }

    private var buttonColor: Color {
        if controller.phase.isProcessing { return .gray }
        if controller.isRecording { return .red }
        return controller.activeMode == .edit ? .purple : .accentColor
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
