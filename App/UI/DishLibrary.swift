import SwiftUI

#if !LITE
// 菜库：只记「成品菜名」，自动从血糖记录里标的「吃了什么」提取（番茄牛肉就是番茄牛肉，不拆成番茄和牛肉）。
// 点一下标「这周不做」，长按删掉；也可以手动加。复制给 Claude，Claude 只从这些菜里挑着排。

enum DishLibrary {
    /// 不是菜的：主食、早餐、单样食材
    static let notDish: Set<String> = [
        "米饭", "白饭", "鹰嘴豆米饭", "燕麦饭", "糙米", "糙米饭", "芋头饭", "杂粮饭", "粥", "白粥",
        "面条", "米粉", "河粉", "馒头", "包子", "饺子", "面包",
        "鸡蛋", "牛奶", "脱脂牛奶", "酸奶", "豆浆", "坚果", "水果", "甜品", "油炸",
        "玉米", "玉米粒", "红薯", "紫薯", "芋头", "土豆", "山药", "醋", "火锅",
    ]

    /// 是不是成品菜名：三个字以上、不是主食早餐（两个字的多半是单样食材，比如 牛肉、生蚝）
    static func isDish(_ s: String) -> Bool { s.count >= 3 && !notDish.contains(s) }

    private static let d = UserDefaults.standard
    private static let manualKey = "dishManual", hiddenKey = "dishHidden", skipKey = "dishSkip"

    static var manual: [String] { d.stringArray(forKey: manualKey) ?? [] }
    static var hidden: Set<String> { Set(d.stringArray(forKey: hiddenKey) ?? []) }
    /// 这周不做
    static var skip: Set<String> { Set(d.stringArray(forKey: skipKey) ?? []) }

    static func add(_ name: String) {
        var m = manual
        if !m.contains(name) { m.append(name) }
        d.set(m, forKey: manualKey)
        var h = hidden; h.remove(name); d.set(Array(h), forKey: hiddenKey)
    }
    static func remove(_ name: String) {
        var h = hidden; h.insert(name); d.set(Array(h), forKey: hiddenKey)
        d.set(manual.filter { $0 != name }, forKey: manualKey)
    }
    static func toggleSkip(_ name: String) {
        var s = skip
        if s.contains(name) { s.remove(name) } else { s.insert(name) }
        d.set(Array(s), forKey: skipKey)
    }
    static func clearSkip() { d.set([String](), forKey: skipKey) }

    /// 菜库：血糖记录里做过的菜（最近半年）+ 手动加的，去掉删掉的
    static func dishes(from meals: [EatenMeal]) -> [FoodStat] {
        let h = hidden
        var list = MealHistory.stats(meals).filter { isDish($0.name) && !h.contains($0.name) }
        let have = Set(list.map(\.name))
        for m in manual where !have.contains(m) && !h.contains(m) {
            list.append(FoodStat(name: m, count: 0, avg: nil, high: 0))
        }
        return list
    }

    static let groups: [(String, DishKind)] = [("水产", .seafood), ("肉菜", .meat), ("青菜", .veg)]
}

// MARK: - 菜库卡片

struct DishLibraryCard: View {
    @State private var dishes: [FoodStat] = []
    @State private var skip = DishLibrary.skip
    @State private var adding = false
    @State private var newName = ""

    var body: some View {
        CardSection(title: "我的菜库", footer: dishes.isEmpty
                        ? "在血糖页给餐后记录标上吃了什么菜（写成品菜名，比如 番茄牛肉），这里会自动收进来"
                        : "从血糖记录里你标过的菜名自动收进来（最近半年）。点一下标「这周不做」，长按删掉。×几是做过几次，后面是那几顿的餐后平均血糖，≥8 标红") {
            HStack {
                Text("这周可以做 \(dishes.filter { !skip.contains($0.name) }.count) / \(dishes.count) 道")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if !skip.isEmpty {
                    Button("全都可以") {
                        DishLibrary.clearSkip()
                        skip = []
                    }
                    .font(.subheadline)
                }
                Button {
                    newName = ""
                    adding = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
            }
            .buttonStyle(.borderless)
            .padding(.vertical, 10)

            ForEach(0..<DishLibrary.groups.count, id: \.self) { gi in
                let title = DishLibrary.groups[gi].0
                let kind = DishLibrary.groups[gi].1
                let items = dishes.filter { MealPlan.kind(of: $0.name) == kind }
                if !items.isEmpty {
                    RowDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        Label("\(title) \(items.count)", systemImage: kind.symbol)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(kind.color)
                        FlowLayout(spacing: 6) {
                            ForEach(items) { s in chip(s, kind) }
                        }
                    }
                    .padding(.vertical, 10)
                }
            }
        }
        .task { reload() }
        .alert("加一道菜", isPresented: $adding) {
            TextField("成品菜名，比如 番茄牛肉", text: $newName)
            Button("加") {
                let names = newName.components(separatedBy: CharacterSet(charactersIn: ",，、;；\n"))
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                for n in names { DishLibrary.add(n) }
                reload()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("可以一次加好几道，用逗号隔开")
        }
    }

    private func reload() {
        dishes = DishLibrary.dishes(from: MealHistory.meals(days: 180))
        skip = DishLibrary.skip
    }

    private func chip(_ s: FoodStat, _ kind: DishKind) -> some View {
        let off = skip.contains(s.name)
        let bad = (s.avg ?? 0) >= 8
        return Button {
            DishLibrary.toggleSkip(s.name)
            skip = DishLibrary.skip
        } label: {
            HStack(spacing: 3) {
                Text(s.name)
                    .font(.subheadline.weight(off ? .regular : .semibold))
                    .strikethrough(off)
                if s.count > 0 {
                    Text("×\(s.count)").font(.caption2).foregroundStyle(.secondary)
                }
                if let a = s.avg {
                    Text(String(format: "%.1f", a))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(bad ? AppColor.down : .secondary)
                }
            }
            .foregroundStyle(off ? Color.secondary : Color.primary)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(off ? Color.white.opacity(0.04) : (bad ? AppColor.down.opacity(0.18) : kind.color.opacity(0.22))))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                DishLibrary.remove(s.name)
                reload()
            } label: {
                Label("从菜库删掉", systemImage: "trash")
            }
        }
    }
}

// MARK: - 复制给 Claude

struct ClaudeCopyCard: View {
    enum Range: String, CaseIterable, Identifiable {
        case next = "排下周", rest = "改这周剩下几天"
        var id: String { rawValue }
    }

    @State private var range: Range = MealPlan.index(for: Date()) >= 4 ? .next : .rest
    @State private var note = ""
    @State private var copied = false
    @State private var withHistory = true
    @State private var library = ""
    @State private var history: String?

    private var fullText: String {
        Self.text(range: range, note: note, library: library, history: withHistory ? history : nil)
    }

    var body: some View {
        CardSection(title: "让 Claude 排菜", footer: "复制后到 Claude 里粘贴（或直接分享到 Claude App）。Claude 只从菜库里挑菜，排好推到 App，回到这页往下拉就更新") {
            Picker("", selection: $range) {
                ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.vertical, 10)

            TextField("补充一句（可不填），比如 周三不在家吃", text: $note)
                .padding(.vertical, 10)

            if history != nil {
                RowDivider()
                Toggle("带上最近吃的（血糖记录）", isOn: $withHistory)
                    .font(.subheadline)
                    .padding(.vertical, 8)
            }

            RowDivider()
            HStack(spacing: 12) {
                Button {
                    library = Self.libraryText()   // 复制前再读一次菜库（刚标的「这周不做」也算上）
                    UIPasteboard.general.string = fullText
                    copied = true
                } label: {
                    Label(copied ? "已复制" : "复制菜库", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .glassButton()
                ShareLink(item: fullText) {
                    Label("分享", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .glassButton()
            }
            .padding(.vertical, 10)
        }
        .onChange(of: range) { _, _ in copied = false }
        .onChange(of: withHistory) { _, _ in copied = false }
        .onChange(of: note) { _, _ in if copied { copied = false } }
        // 只在打开页面时整理一次，打字时不重算
        .task {
            library = Self.libraryText()
            history = MealHistory.textForClaude()
        }
    }

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M/d EEE"
        return f
    }()
    private static let isoFmt: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// 菜库那一段
    static func libraryText() -> String {
        let all = DishLibrary.dishes(from: MealHistory.meals(days: 180))
        let skip = DishLibrary.skip
        var out = ["【阿波的菜库】（血糖记录里自己做过的成品菜名，×几是做过几次，括号是餐后平均血糖）"]
        for (title, kind) in DishLibrary.groups {
            let items = all.filter { MealPlan.kind(of: $0.name) == kind && !skip.contains($0.name) }
            guard !items.isEmpty else { continue }
            out.append("\(title)：" + items.map { s in
                s.name + (s.count > 1 ? "×\(s.count)" : "") + (s.avg.map { String(format: "（%.1f）", $0) } ?? "")
            }.joined(separator: "、"))
        }
        let off = all.filter { skip.contains($0.name) }.map(\.name)
        if !off.isEmpty { out.append("这周不做：" + off.joined(separator: "、")) }
        return out.joined(separator: "\n")
    }

    static func text(range: Range, note: String, library: String, history: String?) -> String {
        let now = Date()
        let monday = MealPlan.weekStart(of: now)
        var out: [String] = [library, ""]
        switch range {
        case .next:
            let start = monday.addingTimeInterval(7 * 86400)
            let end = start.addingTimeInterval(6 * 86400)
            out.append("帮我只用上面菜库里的菜（菜名照抄）排下周（\(dayFmt.string(from: start)) 到 \(dayFmt.string(from: end))）的午餐和晚餐，排好推到阿波 App（start 写 \(isoFmt.string(from: start))）。")
        case .rest:
            out.append("今天是 \(dayFmt.string(from: now))。帮我只用上面菜库里的菜（菜名照抄）把这周今天到周日的午餐和晚餐重新排一下，前面已经过去的几天不用动，排好推到阿波 App。")
        }
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { out.append("补充：" + n) }
        if let history {
            out.append("")
            out.append(history)
        }
        return out.joined(separator: "\n")
    }
}
#endif
