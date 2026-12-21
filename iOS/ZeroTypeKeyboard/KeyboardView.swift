import SwiftUI
import ZeroTypeCore

@MainActor
final class KeyboardViewModel: ObservableObject {
    @Published var hasFullAccess: Bool = false
    @Published var selectedText: String?
    @Published var recentEntries: [DictationEntry] = []
    @Published var bridgeStatus: BridgeStatus = .idle
    @Published var toastMessage: String?
    @Published var toastIsError: Bool = false
    @Published var activeProviderLabel: String = "Gemini"

    var isEditMode: Bool {
        guard let selectedText else { return false }
        return !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct KeyboardView: View {
    @ObservedObject var model: KeyboardViewModel
    let needsInputModeSwitchKey: Bool
    let onStartVoice: () -> Void
    let onInsertEntry: (DictationEntry) -> Void
    let onAdvanceKeyboard: () -> Void
    let onInsertSpace: () -> Void
    let onInsertReturn: () -> Void
    let onBackspaceDown: () -> Void
    let onBackspaceUp: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            topBar

            if !model.hasFullAccess {
                fullAccessWarning
            } else {
                heroVoiceButton
                recentChipsRow
            }

            bottomUtilityRow
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Text("ZeroType")
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)

            Text(model.activeProviderLabel)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.14), in: Capsule())

            if model.isEditMode {
                HStack(spacing: 2) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9, weight: .bold))
                    Text("편집")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.purple)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.purple.opacity(0.14), in: Capsule())
            }

            Spacer()

            if let toast = model.toastMessage {
                Text(toast)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(model.toastIsError ? Color.red : Color.green)
                    .lineLimit(1)
            } else if model.bridgeStatus.isProcessing || model.bridgeStatus == .recording {
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(model.bridgeStatus.statusLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(height: 22)
    }

    private var fullAccessWarning: some View {
        VStack(spacing: 6) {
            Image(systemName: "lock.shield.fill")
                .font(.title3)
                .foregroundStyle(.orange)
            Text("iOS 설정 → 일반 → 키보드 → ZeroType에서\n\"전체 접근 허용\"을 켜주세요.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var heroVoiceButton: some View {
        Button(action: onStartVoice) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 44, height: 44)
                    Image(systemName: model.isEditMode ? "sparkles" : "mic.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(model.isEditMode ? "선택 텍스트 음성 편집" : "말해서 바로 입력하기")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                    Text(subtitleText)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(
                LinearGradient(
                    colors: model.isEditMode
                        ? [Color.purple, Color.indigo]
                        : [Color.accentColor, Color.blue],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: RoundedRectangle(cornerRadius: 16)
            )
            .shadow(color: (model.isEditMode ? Color.purple : Color.blue).opacity(0.25), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }

    private var subtitleText: String {
        if model.isEditMode, let selected = model.selectedText {
            let singleLine = selected.replacingOccurrences(of: "\n", with: " ")
            return "\"\(singleLine.prefix(24))\(singleLine.count > 24 ? "…" : "")\" 수정 지시"
        }
        return "탭하면 ZeroType이 열려 녹음 후 여기에 자동 입력됩니다"
    }

    private var recentChipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if model.recentEntries.isEmpty {
                    Text("최근 기록이 여기에 표시됩니다")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(model.recentEntries.prefix(5)) { entry in
                        Button {
                            onInsertEntry(entry)
                        } label: {
                            HStack(spacing: 4) {
                                if entry.mode == .edit {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.purple)
                                }
                                Text(entry.polishedText.replacingOccurrences(of: "\n", with: " "))
                                    .font(.caption)
                                    .lineLimit(1)
                                    .frame(maxWidth: 150)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(height: 34)
    }

    private var bottomUtilityRow: some View {
        HStack(spacing: 6) {
            if needsInputModeSwitchKey {
                Button(action: onAdvanceKeyboard) {
                    Image(systemName: "globe")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 44, height: 40)
                        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("다음 키보드")
            }

            Button(action: onInsertSpace) {
                Text("스페이스")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)

            BackspaceButton(onDown: onBackspaceDown, onUp: onBackspaceUp)

            Button(action: onInsertReturn) {
                Image(systemName: "return")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 60, height: 40)
                    .foregroundStyle(.white)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("엔터")
        }
    }
}

private struct BackspaceButton: View {
    let onDown: () -> Void
    let onUp: () -> Void
    @State private var isPressed = false

    var body: some View {
        Image(systemName: "delete.left")
            .font(.system(size: 16, weight: .medium))
            .frame(width: 46, height: 40)
            .background(
                Color(.tertiarySystemBackground).opacity(isPressed ? 0.6 : 1.0),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !isPressed {
                            isPressed = true
                            onDown()
                        }
                    }
                    .onEnded { _ in
                        isPressed = false
                        onUp()
                    }
            )
            .accessibilityLabel("삭제")
    }
}
