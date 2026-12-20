import SwiftUI
import WidgetKit

/// 设置页：Cloudflare 用量小组件（粘贴网页里复制的小组件地址）
struct CFUsageSettingsCard: View {
    @State private var url = CFUsageStore.savedURL
    @State private var message: String?
    @State private var testing = false
    @State private var result: CFUsageData?

    var body: some View {
        CardSection(footer: message ?? "在 Cloudflare 用量网页最下面点「复制小组件地址」，粘贴到这里保存。也可以长按小组件 → 编辑小组件，直接粘贴。地址里有你的访问密码，别发给别人。") {
            CardTitle("Cloudflare 用量小组件")
            RowDivider()
            HStack(spacing: 8) {
                TextField("https://…/api/usage?w=1&k=…", text: $url)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.subheadline)
                Button {
                    if let s = UIPasteboard.general.string { url = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                } label: {
                    Image(systemName: "doc.on.clipboard")
                }
            }
            .padding(.vertical, 10)
            RowDivider()
            HStack {
                Button(testing ? "正在读…" : "保存并试一下") {
                    Task { await saveAndTest() }
                }
                .disabled(testing)
                Spacer()
                if !url.isEmpty {
                    Button("清除", role: .destructive) {
                        url = ""
                        result = nil
                        Task {
                            message = await CFUsageStore.save("")
                            WidgetCenter.shared.reloadAllTimelines()
                        }
                    }
                }
            }
            .padding(.vertical, 10)
            if let d = result {
                RowDivider()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(d.ranked.prefix(6)) { r in
                        HStack {
                            Circle().fill(r.item.lv.color).frame(width: 7, height: 7)
                            Text(r.title).font(.subheadline)
                            Spacer()
                            Text("\(r.item.usedText) / \(r.item.limitText)").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                            Text(CFFormat.pct(r.item.pct)).font(.subheadline.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(r.item.lv == .ok ? Color.primary : r.item.lv.color)
                        }
                    }
                    ForEach(d.accounts.filter { !$0.ok }) { a in
                        Text("\(a.name)：\(a.err ?? "读不到")").font(.caption).foregroundStyle(CFLevel.over.color)
                    }
                }
                .padding(.vertical, 10)
            }
        }
    }

    private func saveAndTest() async {
        testing = true
        defer { testing = false }
        let s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let d = try await CFUsageStore.fetch(s)
            result = d
            let m = await CFUsageStore.save(s)
            message = "读到了 \(d.accounts.count) 个账号。" + m
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            result = nil
            message = "没读到：\(error.localizedDescription)。地址没保存"
        }
    }
}
