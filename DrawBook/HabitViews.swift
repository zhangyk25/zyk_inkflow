import SwiftUI

// MARK: - Library card

/// Shows the current habit suggestions inside the library. It only appears when the
/// engine has something actionable and the user has not turned learning off.
struct HabitSuggestionCard: View {
    @ObservedObject var engine: HabitEngine

    var body: some View {
        if !engine.insights.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                    Text("依你的习惯调整")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Theme.accent)

                ForEach(Array(engine.insights.prefix(2))) { insight in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(insight.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                        Text(insight.detail)
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            Button(insight.actionTitle) { engine.apply(insight) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            Button("先不用") { engine.dismiss(insight) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Spacer()
                            Text("把握 \(Int((insight.confidence * 100).rounded()))%")
                                .font(.caption2)
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                    .padding(12)
                    .background(Theme.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(16)
            .background(Theme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

// MARK: - Habit panel

/// Full habit dashboard. Everything here is derived from local events only.
struct HabitCenterView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var engine: HabitEngine

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("学习我的使用习惯", isOn: Binding(
                        get: { engine.isAdaptiveEnabled },
                        set: { engine.isAdaptiveEnabled = $0 }
                    ))
                    Text("学习只发生在这台 iPad 上：记录你选了什么笔、什么纸张、从哪导入文件，并据此给出可一键采纳的小调整。不会上传任何数据。")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                } header: {
                    Text("个性化")
                }

                Section {
                    if engine.eventCount == 0 {
                        Text("还没有足够的数据。写几分钟笔记之后再回来看看。")
                            .foregroundStyle(Theme.secondary)
                    } else {
                        StatRow(title: "最常用的笔",
                                value: topToolText.value,
                                share: topToolText.share)
                        StatRow(title: "最常用的纸张",
                                value: topPaperText.value,
                                share: topPaperText.share)
                        StatRow(title: "最常用的导入方式",
                                value: topImportText.value,
                                share: topImportText.share)
                        StatRow(title: "夜间（22:00–6:00）书写占比",
                                value: "\(Int((engine.profile.nightShare * 100).rounded()))%",
                                share: engine.profile.nightShare)
                    }
                } header: {
                    Text("我观察到的")
                } footer: {
                    Text("共 \(engine.eventCount) 条本地事件，越近的行为权重越高（半衰期 21 天）。")
                }

                if !engine.insights.isEmpty {
                    Section("可以做的调整") {
                        ForEach(engine.insights) { insight in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(insight.title).font(.subheadline.weight(.semibold))
                                Text(insight.detail).font(.caption).foregroundStyle(Theme.secondary)
                                HStack {
                                    Button(insight.actionTitle) { engine.apply(insight) }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    Button("先不用") { engine.dismiss(insight) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    Spacer()
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section {
                    Button("清空学习记录", role: .destructive) { engine.resetLearning() }
                        .disabled(engine.eventCount == 0)
                } footer: {
                    Text("清空后，所有学到的偏好和待确认建议都会被删除，笔和纸张设置本身不受影响。")
                }
            }
            .navigationTitle("习惯学习")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }

    private var topToolText: (value: String, share: Double) {
        guard let top = engine.profile.topInkBrush, let brush = Brush(rawValue: top.brush) else {
            return ("—", 0)
        }
        return ("\(brush.chineseTitle) · \(Int((top.share * 100).rounded()))%", top.share)
    }

    private var topPaperText: (value: String, share: Double) {
        guard let top = engine.profile.topPaper, let paper = PaperStyle(rawValue: top.paper) else {
            return ("—", 0)
        }
        return ("\(paper.chineseTitle) · \(Int((top.share * 100).rounded()))%", top.share)
    }

    private var topImportText: (value: String, share: Double) {
        guard let top = engine.profile.topImport, let origin = ImportOrigin(rawValue: top.origin) else {
            return ("—", 0)
        }
        return ("\(origin.title) · \(Int((top.share * 100).rounded()))%", top.share)
    }
}

private struct StatRow: View {
    let title: String
    let value: String
    let share: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(value).font(.subheadline).foregroundStyle(Theme.secondary)
            }
            ProgressView(value: min(max(share, 0), 1))
        }
    }
}

// MARK: - Import hub

/// The import sheet: choose a file, see how to get files out of WeChat, paste, and
/// review recent imports.
struct ImportHubView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: NotebookStore
    @ObservedObject var center: ImportCenter
    var onOpenNotebook: (UUID) -> Void

    @State private var picking = false
    @State private var showWechatSteps = false
    /// Errors stay inside the sheet; an alert on the library behind a sheet would be hidden.
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        picking = true
                    } label: {
                        HubRow(symbol: "folder", title: "从「文件」选择",
                               subtitle: "PDF、图片、WPS / Office 文档、可编辑备份")
                    }

                    Button {
                        showWechatSteps.toggle()
                    } label: {
                        HubRow(symbol: "message", title: "从微信导入",
                               subtitle: "在微信里点「用其他应用打开」，选 InkFlow")
                    }

                    Button {
                        Task {
                            let id = await center.importFromPasteboard(store: store)
                            if let id {
                                dismiss()
                                onOpenNotebook(id)
                            } else if let message = store.errorMessage {
                                errorText = message
                                store.errorMessage = nil
                            }
                        }
                    } label: {
                        HubRow(symbol: "doc.on.clipboard", title: "粘贴剪贴板里的图片或文件",
                               subtitle: "截图、照片、复制的文件")
                    }
                } header: {
                    Text("导入文档")
                }

                if showWechatSteps {
                    Section {
                        ForEach(Array(wechatSteps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .top, spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.caption.weight(.bold))
                                    .frame(width: 20, height: 20)
                                    .background(Theme.accent.opacity(0.15), in: Circle())
                                Text(step).font(.callout).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    } header: {
                        Text("微信里的三种方式")
                    } footer: {
                        Text("微信的「用其他应用打开」会直接出现 InkFlow。WPS、GoodNotes 等任何 App 分享出来的文件也一样。")
                    }
                }

                if center.isWorking {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(center.statusText ?? "正在导入…").foregroundStyle(Theme.secondary)
                        }
                    }
                }

                if !center.history.isEmpty {
                    Section("最近导入") {
                        ForEach(center.history.prefix(8)) { record in
                            HStack(spacing: 10) {
                                Image(systemName: record.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(record.succeeded ? Theme.accent : .orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(record.fileName).font(.subheadline).lineLimit(1)
                                    Text(record.succeeded ? "\(record.origin.title) · \(Self.timeText(record.date))"
                                                          : (record.detail ?? "导入失败"))
                                        .font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
                                }
                                Spacer()
                                if record.succeeded, let raw = record.notebookID, let id = UUID(uuidString: raw) {
                                    Button("打开") {
                                        dismiss()
                                        onOpenNotebook(id)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }

                Section {
                    Text("支持：PDF、图片（PNG/JPG/HEIC）、DOCX、XLSX、PPTX、WPS 文档、TXT/Markdown、InkFlow 备份。旧版 .doc/.xls/.ppt 请先另存为 PDF。")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
            }
            .navigationTitle("导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .fileImporter(isPresented: $picking,
                          allowedContentTypes: ImportCenter.pickerContentTypes) { result in
                switch result {
                case .success(let url):
                    Task {
                        let id = await center.importFiles([url], origin: .files, store: store)
                        if let id {
                            dismiss()
                            onOpenNotebook(id)
                        } else if let message = store.errorMessage {
                            errorText = message
                            store.errorMessage = nil
                        }
                    }
                case .failure(let error):
                    errorText = error.localizedDescription
                }
            }
        }
        .interactiveDismissDisabled(center.isWorking)
        .alert("导入失败", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("好", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
    }

    private var wechatSteps: [String] {
        [
            "在微信里打开文件，点右上角「…」→「用其他应用打开」→ 选择「InkFlow」，文件会直接出现在笔记本库里。",
            "也可以在微信里长按文件 →「存储到“文件”」→ 回到这里点「从『文件』选择」。",
            "图片或截图：在微信里复制/截图后，回到这里点「粘贴剪贴板」。"
        ]
    }

    private static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }
}

private struct HubRow: View {
    let symbol: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                Text(subtitle).font(.caption).foregroundStyle(Theme.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
