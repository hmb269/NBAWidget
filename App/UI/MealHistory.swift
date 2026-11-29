import SwiftUI

#if !LITE
// 从血糖记录里提取「平时真吃的菜」：每条血糖记录标过的「吃了什么」就是那一顿的菜。
// 在菜谱页列出来，复制给 Claude 时一起带上，Claude 就能照着你平时的做法排菜。

struct EatenMeal: Identifiable {
    let id: String
    let date: Date
    let label: String        // 早餐 / 午餐 / 晚餐 / 其他
    var foods: [String]
    var mmol: Double?        // 餐后血糖（这顿有测的话）
}

struct FoodStat: Identifiable {
    let name: String
    let count: Int
    let avg: Double?         // 吃这样东西那几顿的餐后血糖平均
    let high: Int            // 其中餐后 ≥ 8 的次数
    var id: String { name }
}

enum MealHistory {
    /// 不是食材的标签，不往食材库里加
    static let notIngredient: Set<String> = ["水果", "甜品", "油炸", "牛奶", "酸奶", "坚果", "豆浆", "粥", "米饭", "白饭", "青菜", "肉"]

    /// 最近 days 天自己的、标过吃了什么的那几顿（同一天同一顿合并）
    static func meals(days: Int = 60) -> [EatenMeal] {
        let since = Date().addingTimeInterval(-Double(days) * 86400)
        let foods = GlucoseFoods.all
        let tags = GlucoseTags.all
        var byKey: [String: EatenMeal] = [:]
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "yyyy-MM-dd"
        for r in GlucoseLocal.load() where r.date >= since && GlucosePeople.owner(of: r.id) == GlucosePeople.me {
            guard let f = foods[r.id], !f.isEmpty else { continue }
            let tag = tags[r.id] ?? GlucoseTags.auto(r) ?? ""
            let label = tag.contains("早餐") ? "早餐" : tag.contains("午餐") ? "午餐" : tag.contains("晚餐") ? "晚餐" : "其他"
            let post = tag.contains("餐后") ? r.mmol : nil
            let key = dayFmt.string(from: r.date) + label
            if var m = byKey[key] {
                for x in f where !m.foods.contains(x) { m.foods.append(x) }
                if let post { m.mmol = max(m.mmol ?? 0, post) }
                byKey[key] = m
            } else {
                byKey[key] = EatenMeal(id: key, date: r.date, label: label, foods: f, mmol: post)
            }
        }
        return byKey.values.sorted { $0.date > $1.date }
    }

    /// 每样东西吃了几次、餐后平均多少
    static func stats(_ meals: [EatenMeal]) -> [FoodStat] {
        var count: [String: Int] = [:]
        var sum: [String: (Double, Int, Int)] = [:]
        for m in meals {
            for f in m.foods {
                count[f, default: 0] += 1
                if let v = m.mmol {
                    let s = sum[f] ?? (0, 0, 0)
                    sum[f] = (s.0 + v, s.1 + 1, s.2 + (v >= 8 ? 1 : 0))
                }
            }
        }
        return count.map { name, c in
            let s = sum[name]
            return FoodStat(name: name, count: c, avg: s.map { $0.0 / Double($0.1) }, high: s?.2 ?? 0)
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    /// 食材库分类（猜的）
    static func category(of name: String) -> IngredientCategory {
        let soy = ["豆腐", "千张", "腐竹", "豆干", "豆皮", "黄豆", "豆芽"]
        if soy.contains(where: { name.contains($0) }) { return .soy }
        if ["菇", "木耳", "银耳", "菌"].contains(where: { name.contains($0) }) { return .mushroom }
        switch MealPlan.kind(of: name) {
        case .seafood: return .seafood
        case .meat: return .meat
        case .veg: break
        }
        let staple = ["饭", "粥", "面", "粉", "馒头", "包子", "饺子", "面包", "红薯", "紫薯", "玉米", "土豆", "南瓜", "芋头", "山药", "燕麦", "小米"]
        if staple.contains(where: { name.contains($0) }) { return .other }
        return .veg
    }

    /// 给 Claude 的一段：最近 30 顿 + 常吃的
    static func textForClaude() -> String? {
        let ms = meals()
        guard !ms.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M/d EEE"
        var out = ["我平时真做的（血糖记录里标的「吃了什么」，最近 \(min(ms.count, 30)) 顿，括号是餐后 2 小时血糖）："]
        for m in ms.prefix(30) {
            out.append("\(f.string(from: m.date)) \(m.label)：\(m.foods.joined(separator: "、"))" + (m.mmol.map { String(format: "（%.1f）", $0) } ?? ""))
        }
        let st = stats(ms).prefix(20).map { s in
            "\(s.name)×\(s.count)" + (s.avg.map { String(format: "（平均 %.1f）", $0) } ?? "")
        }
        out.append("常吃的：" + st.joined(separator: "、"))
        return out.joined(separator: "\n")
    }
}

// MARK: - 菜谱页卡片

struct MealHistoryCard: View {
    @State private var meals: [EatenMeal] = []
    @State private var stats: [FoodStat] = []
    @State private var showAll = false
    @State private var added: Int?
    @State private var library = IngredientStore.load()

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M/d EEE"
        return f
    }()

    private var missing: [String] {
        let have = Set(library.map(\.name))
        return stats.map(\.name).filter { !have.contains($0) && !MealHistory.notIngredient.contains($0) }
    }

    var body: some View {
        CardSection(title: "从血糖记录提取的菜",
                    footer: meals.isEmpty
                        ? "在血糖页给餐后记录标上「吃了什么」，这里就会自动整理出你平时真吃的菜"
                        : "最近 60 天标过的 \(meals.count) 顿。红色是吃了它那几顿餐后平均 ≥ 8。复制食材库给 Claude 时会一起带上") {
            if meals.isEmpty {
                Text("还没有标过吃了什么的血糖记录")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(.vertical, 10)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("常吃的").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    FlowLayout(spacing: 6) {
                        ForEach(stats.prefix(24)) { s in
                            statChip(s)
                        }
                    }
                }
                .padding(.vertical, 10)

                if !missing.isEmpty {
                    RowDivider()
                    HStack {
                        Text(added.map { "已加 \($0) 样到食材库" } ?? "有 \(missing.count) 样还没在食材库里")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        if added == nil {
                            Button("加进食材库") { addMissing() }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 10)
                }

                RowDivider()
                ForEach(Array(meals.prefix(showAll ? 30 : 5).enumerated()), id: \.offset) { i, m in
                    if i > 0 { RowDivider() }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.fmt.string(from: m.date) + " " + m.label)
                                .font(.caption).foregroundStyle(.secondary)
                            Text(m.foods.joined(separator: "、")).font(.subheadline)
                        }
                        Spacer(minLength: 4)
                        if let v = m.mmol {
                            Text(String(format: "%.1f", v))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(v >= 8 ? AppColor.down : AppColor.up)
                        }
                    }
                    .padding(.vertical, 8)
                }
                if meals.count > 5 {
                    RowDivider()
                    Button(showAll ? "收起" : "看最近 \(min(meals.count, 30)) 顿") { showAll.toggle() }
                        .font(.subheadline)
                        .buttonStyle(.borderless)
                        .padding(.vertical, 10)
                }
            }
        }
        .task {
            let m = MealHistory.meals()
            meals = m
            stats = MealHistory.stats(m)
            library = IngredientStore.load()
        }
    }

    private func statChip(_ s: FoodStat) -> some View {
        let bad = (s.avg ?? 0) >= 8
        return HStack(spacing: 3) {
            Text(s.name).font(.subheadline.weight(.medium))
            Text("×\(s.count)").font(.caption2).foregroundStyle(.secondary)
            if let a = s.avg {
                Text(String(format: "%.1f", a))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(bad ? AppColor.down : .secondary)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Capsule().fill(bad ? AppColor.down.opacity(0.15) : Color.white.opacity(0.08)))
    }

    private func addMissing() {
        var lib = IngredientStore.load()
        let have = Set(lib.map(\.name))
        var n = 0
        for name in missing where !have.contains(name) {
            lib.append(Ingredient(name: name, category: MealHistory.category(of: name)))
            n += 1
        }
        IngredientStore.save(lib)
        library = lib
        added = n
        NotificationCenter.default.post(name: .ingredientLibraryChanged, object: nil)
    }
}

extension Notification.Name {
    static let ingredientLibraryChanged = Notification.Name("ingredientLibraryChanged")
}
#endif
