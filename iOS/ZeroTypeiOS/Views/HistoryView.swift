import SwiftUI
import ZeroTypeCore

struct HistoryView: View {
    @ObservedObject var controller: IOSAppController
    @State private var copiedID: UUID?

    var body: some View {
        NavigationStack {
            Group {
                if controller.history.isEmpty {
                    ContentUnavailableView(
                        "기록 없음",
                        systemImage: "waveform",
                        description: Text("받아쓰기 또는 Speak-to-Edit 결과가 여기에 저장됩니다.")
                    )
                } else {
                    List {
                        ForEach(controller.history) { entry in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(entry.polishedText)
                                    .font(.body)
                                    .textSelection(.enabled)

                                HStack(spacing: 8) {
                                    Text(timeLabel(entry.createdAt))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(entry.aiDisplayLabel)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    if entry.mode == .edit {
                                        Text("편집")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.purple)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.purple.opacity(0.14), in: Capsule())
                                    } else if let style = entry.cleanupStyle {
                                        Text(style.shortName)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(Color.accentColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                                    }
                                    Spacer()
                                    Button {
                                        controller.copyText(entry.polishedText)
                                        copiedID = entry.id
                                        Task {
                                            try? await Task.sleep(nanoseconds: 1_000_000_000)
                                            if copiedID == entry.id { copiedID = nil }
                                        }
                                    } label: {
                                        Image(systemName: copiedID == entry.id ? "checkmark.circle.fill" : "doc.on.doc")
                                            .foregroundStyle(copiedID == entry.id ? Color.green : Color.accentColor)
                                    }
                                    .buttonStyle(.borderless)

                                    ShareLink(item: entry.polishedText) {
                                        Image(systemName: "square.and.arrow.up")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("히스토리")
            .onAppear {
                controller.reloadSharedData()
            }
            .toolbar {
                if !controller.history.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("비우기", role: .destructive) {
                            controller.clearHistory()
                        }
                    }
                }
            }
        }
    }

    private func timeLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter.string(from: date)
    }
}
