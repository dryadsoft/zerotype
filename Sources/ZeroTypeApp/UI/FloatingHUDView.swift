import SwiftUI
import ZeroTypeCore

struct HUDToast: Equatable {
    let icon: String
    let title: String
    let subtitle: String?
    let tint: Color
}

@MainActor
final class FloatingHUDState: ObservableObject {
    @Published var phase: DictationPhase = .idle
    @Published var levels: [CGFloat] = Array(repeating: 0.08, count: 14)
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var isWarning: Bool = false
    @Published var isEditMode: Bool = false
    @Published var processingLabelOverride: String?
    @Published var successSubtitle: String?
    @Published var toast: HUDToast?

    func resetLevels() {
        levels = Array(repeating: 0.08, count: 14)
        elapsedSeconds = 0
        isWarning = false
        isEditMode = false
        processingLabelOverride = nil
        successSubtitle = nil
        toast = nil
    }

    func pushLevel(_ value: Float, elapsed: TimeInterval) {
        let clamped = CGFloat(max(0.08, min(1.0, value)))
        levels.removeFirst()
        levels.append(clamped)
        elapsedSeconds = elapsed
    }
}

struct FloatingHUDView: View {
    @ObservedObject var state: FloatingHUDState
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            content
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minWidth: 210, maxWidth: 420, minHeight: 46)
        .background(
            Capsule()
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.88))
                .background(.ultraThinMaterial, in: Capsule())
        )
        .overlay(
            Capsule()
                .stroke(borderColor, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 18, x: 0, y: 8)
        .padding(16)
        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: state.phase)
        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: state.toast)
    }

    @ViewBuilder
    private var content: some View {
        if let toast = state.toast {
            Image(systemName: toast.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(toast.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle = toast.subtitle, !subtitle.isEmpty {
                    Text(truncated(subtitle, limit: 54))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } else {
        switch state.phase {
        case .idle:
            EmptyView()

        case .recording:
            Circle()
                .fill(state.isEditMode ? Color.purple : Color.red)
                .frame(width: 9, height: 9)
                .shadow(color: (state.isEditMode ? Color.purple : Color.red).opacity(0.75), radius: 4)

            if state.isEditMode {
                HStack(spacing: 3) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .semibold))
                    Text("편집")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Color.purple)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.purple.opacity(0.16), in: Capsule())
            }

            WaveformBarsView(levels: state.levels)

            Text(formattedDuration(state.elapsedSeconds))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.88))
                .frame(width: 36, alignment: .trailing)

            Button(action: onCancel) {
                Text("Esc")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("녹음 취소 (Esc)")

        case .transcribing, .cleaning, .editing, .switchingProvider:
            ProgressView()
                .controlSize(.small)
            Text(state.processingLabelOverride ?? state.phase.statusLabel)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)

        case .success(let preview):
            Image(systemName: state.isWarning ? "doc.on.clipboard.fill" : "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(state.isWarning ? Color.orange : Color.green)
            VStack(alignment: .leading, spacing: 1) {
                Text(truncated(preview, limit: 48))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle = state.successSubtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

        case .error(let message):
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.red)
            Text(truncated(message, limit: 58))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        }
    }

    private var borderColor: Color {
        if let toast = state.toast {
            return toast.tint.opacity(0.45)
        }
        switch state.phase {
        case .recording:
            return (state.isEditMode ? Color.purple : Color.red).opacity(0.45)
        case .editing:
            return Color.purple.opacity(0.45)
        case .switchingProvider:
            return Color.orange.opacity(0.45)
        case .error:
            return Color.red.opacity(0.45)
        case .success:
            return (state.isWarning ? Color.orange : Color.green).opacity(0.4)
        default:
            return Color.white.opacity(0.22)
        }
    }

    private func formattedDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    private func truncated(_ text: String, limit: Int) -> String {
        let singleLine = text.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard singleLine.count > limit else { return singleLine }
        return String(singleLine.prefix(limit)) + "…"
    }
}

private struct WaveformBarsView: View {
    let levels: [CGFloat]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                let centerWeight = 1.0 - abs(CGFloat(index) - CGFloat(levels.count - 1) / 2.0) / CGFloat(levels.count)
                let height = max(4, (level * 22) * (0.55 + 0.45 * centerWeight))
                Capsule()
                    .fill(Color.primary.opacity(0.85))
                    .frame(width: 3, height: height)
                    .animation(.easeOut(duration: 0.06), value: level)
            }
        }
        .frame(height: 24)
    }
}
