import SwiftUI

#if !LITE
// 和 Claude 打通：
// 1. 「发给 Claude」：把这周菜单 + 最近的餐后血糖（和当顿吃了什么）整理成一段话，分享到 Claude App
// 2. Claude 排好的菜单写进 GitHub 的 menu/menu.json，App 和小组件自己去拿（见 MealRemote）

enum MealExport {
    // DateFormatter 建一次就留着（每次新建很慢）
    private static func make(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "zh_CN")
        d.dateFormat = f
        return d
    }
    private static let fFull = make("yyyy-MM-dd EEE HH:mm")
    private static let fDay = make("M/d")
    private static let fRec = make("M/d EEE HH:mm")
    private static func fmt(_ f: String) -> DateFormatter {
        switch f {
        case "yyyy-MM-dd EEE HH:mm": return fFull
        case "M/d": return fDay
        default: return fRec
        }
    }

    /// 打开页面时整理一次：菜单 + 血糖（打字时不再重复算）
    static func context() -> String {
        let now = Date()
        let week = MealPlan.week
        let custom = MealStore.customDays(weekOf: now)
        var out: [String] = []
        out.append("【阿波 App · 菜谱数据】")
        out.append("现在：" + fmt("yyyy-MM-dd EEE HH:mm").string(from: now))
        out.append("这周菜单来源：" + MealPlan.source)
        if let note = MealRemote.menu(for: now)?.note { out.append("菜单说明：" + note) }
        out.append("")
        out.append("这周（" + fmt("M/d").string(from: MealPlan.weekStart(of: now)) + " 起）的菜单：")
        for (i, d) in week.enumerated() {
            let mark = custom[i] != nil ? "（我在 App 里改过）" : ""
            out.append("\(d.title) 午：\(d.lunch.dishes.map(\.name).joined(separator: "、"))｜晚：\(d.dinner.dishes.map(\.name).joined(separator: "、"))\(mark)")
        }

        // 最近 14 天自己的血糖
        let since = now.addingTimeInterval(-14 * 86400)
        let tags = GlucoseTags.all
        let recs = GlucoseLocal.load()
            .filter { $0.date >= since && GlucosePeople.owner(of: $0.id) == GlucosePeople.me }
            .sorted { $0.date < $1.date }
        out.append("")
        if recs.isEmpty {
            out.append("最近 14 天 App 里没有我的血糖记录。")
        } else {
            out.append("最近 14 天我的血糖（mmol/L）：")
            let thisWeek = MealPlan.weekStart(of: now)
            for r in recs {
                let tag = tags[r.id] ?? GlucoseTags.auto(r) ?? "未标记"
                var line = fmt("M/d EEE HH:mm").string(from: r.date) + " \(tag) " + String(format: "%.1f", r.mmol)
                let foods = GlucoseFoods.get(r.id)
                if !foods.isEmpty {
                    line += " · 记的食材：" + foods.joined(separator: "、")
                } else if r.date >= thisWeek, tag.contains("午餐后") || tag.contains("晚餐后") {
                    // 这周的餐后血糖，没记食材就按菜单推一下
                    let d = week[MealPlan.index(for: r.date)]
                    let meal = tag.contains("午餐后") ? d.lunch : d.dinner
                    line += " · 按菜单应该吃的：" + meal.dishes.map(\.name).joined(separator: "、")
                }
                if let n = r.note, !n.isEmpty { line += " · 备注：" + n }
                out.append(line)
            }
        }

        return out.joined(separator: "\n")
    }

    /// 拼上要求：只是接字符串，很快
    static func text(request: String, context: String) -> String {
        context + "\n\n我的要求：" + request.trimmingCharacters(in: .whitespacesAndNewlines)
            + "\n\n（给 Claude：菜单文件在 GitHub hmb269/NBAWidget 的 menu/menu.json，格式见 menu/README.md，改好推到 main，App 下拉刷新就能看到。）"
    }
}

struct ClaudeExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var request = "这周买了：\n\n帮我按买到的食材排下周的午餐和晚餐，排好更新到阿波 App。"
    @State private var copied = false
    @State private var context = ""

    private let quick = [
        ("排下周", "这周买了：\n\n帮我按买到的食材排下周的午餐和晚餐，排好更新到阿波 App。"),
        ("改这周剩下几天", "我这次买的是：\n\n帮我把这周剩下几天的菜按这些食材改一下，更新到阿波 App。"),
        ("看看吃得怎么样", "帮我看看这周吃得怎么样，结合餐后血糖说说哪些菜要少吃，需要的话直接调整菜单。"),
    ]

    private var text: String { MealExport.text(request: request, context: context) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quick.indices, id: \.self) { i in
                                Button(quick[i].0) { request = quick[i].1 }
                                    .font(.subheadline)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(Capsule().fill(Color.white.opacity(0.1)))
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    TextEditor(text: $request)
                        .frame(minHeight: 120)
                } header: {
                    Text("想让 Claude 做什么")
                } footer: {
                    Text("下面会自动带上这周菜单和最近 14 天的血糖。买了什么直接写在「这周买了」后面")
                }

                Section {
                    ShareLink(item: text) {
                        Label("分享到 Claude App", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        UIPasteboard.general.string = text
                        copied = true
                    } label: {
                        Label(copied ? "已复制，去 Claude 里粘贴" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                } footer: {
                    Text("分享面板里选 Claude；或者复制后打开 Claude 粘贴。Claude 改好菜单后，回到菜谱页往下拉一下就会更新")
                }

                Section("会一起发过去的数据") {
                    Text(context.isEmpty ? "整理中…" : context)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("发给 Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.bold()
                }
            }
            .onChange(of: request) { _, _ in if copied { copied = false } }
            .task { if context.isEmpty { context = MealExport.context() } }
        }
        .preferredColorScheme(.dark)
    }
}
#endif
