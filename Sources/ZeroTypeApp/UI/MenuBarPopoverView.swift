import AppKit
import SwiftUI
import ZeroTypeCore

struct MenuBarPopoverView: View {
    @ObservedObject var controller: AppController
    @State private var copiedEntryID: UUID?
    @State private var copiedLatest = false
    @State private var showLatestRaw = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            controlButton
            stylePickerRow

            if !controller.hasAnyUsableAPIKey {
                missingKeyBanner
            }

            if let latest = controller.history.first {
                latestResultCard(latest)
            }

            historySection

            Divider()

            footerSection
        }
        .padding(14)
        .frame(width: 320)
    }

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("ZeroType")
                    .font(.system(size: 15, weight: .bold))
                Text("\(controller.phase.statusLabel) · \(controller.activeInputDeviceName)")
                    .font(.caption)
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 6) {
                let extraCount = max(0, controller.configuredProviders.count - 1)
                let providerBadgeText = (controller.settings.enableProviderFailover && extraCount > 0)
                    ? "\(controller.settings.provider.displayName) +\(extraCount)"
                    : controller.settings.provider.displayName
                let providerHint = controller.settings.cycleProviderShortcut.isEnabled
                    ? "클릭 또는 \(controller.settings.cycleProviderShortcut.keyComboString)로 AI 제공자 전환"
                    : "클릭하여 AI 제공자 전환"
                Button {
                    controller.cycleProvider()
                } label: {
                    badge(providerBadgeText)
                }
                .buttonStyle(.plain)
                .help(providerHint)
                badge(controller.settings.hotkey.shortBadge)
            }
        }
    }

    private var controlButton: some View {
        Button {
            controller.toggleRecordingFromMenu()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isRecording ? "stop.circle.fill" : "mic.fill")
                Text(isRecording ? "녹음 종료 및 입력" : "받아쓰기 시작")
                    .fontWeight(.semibold)
                Spacer()
                Text(controller.settings.hotkey.shortBadge)
                    .font(.caption2.monospaced())
                    .opacity(0.8)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(isRecording ? .red : .accentColor)
        .disabled(controller.phase.isProcessing)
    }

    private var stylePickerRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                ForEach(CleanupStyle.allCases) { style in
                    let isSelected = controller.settings.cleanupStyle == style
                    Button {
                        controller.setCleanupStyle(style)
                    } label: {
                        Text(style.shortName)
                            .font(.system(size: 10.5, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.8))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                isSelected ? Color.accentColor : Color.secondary.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(style.description)
                }
            }
            if controller.settings.cycleStyleShortcut.isEnabled {
                HStack {
                    Spacer()
                    Text("변환 모드 순환: \(controller.settings.cycleStyleShortcut.keyComboString)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var missingKeyBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "key.fill")
                .foregroundStyle(.orange)
            Text("\(controller.settings.provider.displayName) API 키를 설정해주세요.")
                .font(.caption)
            Spacer()
            Button("설정") {
                controller.openSettings()
            }
            .buttonStyle(.link)
            .font(.caption)
        }
        .padding(8)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private func latestResultCard(_ entry: DictationEntry) -> some View {
        let hasDifferentRaw: Bool = {
            guard let raw = entry.rawTranscript?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else { return false }
            return raw != entry.polishedText.trimmingCharacters(in: .whitespacesAndNewlines)
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text("최근 결과")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if entry.mode == .edit {
                    modeBadge("편집", color: .purple)
                } else if let style = entry.cleanupStyle {
                    modeBadge(style.shortName, color: .accentColor)
                }
                Spacer()
                if hasDifferentRaw {
                    Button(showLatestRaw ? "정제 보기" : "원문 비교") {
                        showLatestRaw.toggle()
                    }
                    .font(.caption2)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
                Button {
                    controller.copyEntry(entry)
                    copiedLatest = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        copiedLatest = false
                    }
                } label: {
                    Label(copiedLatest ? "복사됨" : "복사", systemImage: copiedLatest ? "checkmark" : "doc.on.doc")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
            }

            Text(entry.polishedText)
                .font(.system(size: 12.5))
                .lineLimit(4)
                .textSelection(.enabled)

            Text("\(timeString(entry.createdAt)) · \(entry.aiDisplayLabel)")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if showLatestRaw, let raw = entry.rawTranscript {
                Divider()
                Text("원문: \(raw)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
    }

    private var historySection: some View {
        let historyHeight = min(220, max(58, CGFloat(controller.history.count) * 58))

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(controller.history.isEmpty ? "히스토리" : "히스토리 (\(controller.history.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !controller.history.isEmpty {
                    Button("비우기") {
                        controller.clearHistory()
                    }
                    .font(.caption2)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
            }

            if controller.history.isEmpty {
                Text("아직 받아쓰기 기록이 없습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(controller.history) { entry in
                            Button {
                                controller.copyEntry(entry)
                                copiedEntryID = entry.id
                                Task {
                                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                                    if copiedEntryID == entry.id {
                                        copiedEntryID = nil
                                    }
                                }
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.polishedText)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        HStack(spacing: 4) {
                                            Text("\(timeString(entry.createdAt)) · \(entry.aiDisplayLabel)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                            if entry.mode == .edit {
                                                modeBadge("편집", color: .purple)
                                            } else if let style = entry.cleanupStyle {
                                                modeBadge(style.shortName, color: .accentColor)
                                            }
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: copiedEntryID == entry.id ? "checkmark.circle.fill" : "doc.on.doc")
                                        .font(.caption)
                                        .foregroundStyle(copiedEntryID == entry.id ? Color.green : Color.secondary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: historyHeight)
            }
        }
    }

    private var footerSection: some View {
        HStack {
            Button {
                controller.openSettings()
            } label: {
                Label("설정...", systemImage: "gearshape")
            }
            .buttonStyle(.borderless)

            Spacer()

            Button("종료") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .font(.system(size: 12.5))
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.secondary.opacity(0.14), in: Capsule())
    }

    private func modeBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
    }

    private var isRecording: Bool {
        if case .recording = controller.phase { return true }
        return false
    }

    private var statusColor: Color {
        switch controller.phase {
        case .recording: return .red
        case .transcribing, .cleaning: return .blue
        case .editing: return .purple
        case .switchingProvider: return .orange
        case .success: return .green
        case .error: return .red
        case .idle: return .secondary
        }
    }

    private func timeString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
