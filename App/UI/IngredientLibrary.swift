import SwiftUI

#if !LITE
// 食材库：把能买到的食材都登记进来，点一下标记「这周有」。
// 复制给 Claude，Claude 按这些食材排一周菜单，推到 menu/menu.json，App 下拉就更新。

enum IngredientCategory: String, CaseIterable, Codable, Identifiable {
    case seafood = "水产", meat = "肉", soy = "豆制品", veg = "青菜", mushroom = "菌菇", other = "其他"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .seafood: return "fish.fill"
        case .meat: return "flame.fill"
        case .soy: return "square.grid.3x3.fill"
        case .veg: return "leaf.fill"
        case .mushroom: return "tree.fill"
        case .other: return "basket.fill"
        }
    }

    var color: Color {
        switch self {
        case .seafood: return Color(red: 0.30, green: 0.70, blue: 1.0)
        case .meat: return Color(red: 1.0, green: 0.50, blue: 0.40)
        case .soy: return Color(red: 0.95, green: 0.80, blue: 0.45)
        case .veg: return Color(red: 0.35, green: 0.85, blue: 0.45)
        case .mushroom: return Color(red: 0.80, green: 0.62, blue: 0.48)
        case .other: return Color(red: 0.70, green: 0.70, blue: 0.80)
        }
    }
}

struct Ingredient: Codable, Equatable, Identifiable {
    var name: String
    var category: IngredientCategory
    var available: Bool = true   // 这周有
    var id: String { name }
}

enum IngredientStore {
    private static let key = "ingredientLibrary"

    /// 第一次打开时的食材（阿波平时买的）
    static let starter: [Ingredient] = {
        let s: [(IngredientCategory, [String])] = [
            (.seafood, ["三文鱼", "青花鱼", "虾仁", "鲍鱼", "生蚝", "桂鱼"]),
            (.meat, ["牛肉", "猪瘦肉", "鸡胸肉"]),
            (.soy, ["豆腐", "千张", "腐竹"]),
            (.veg, ["上海青", "杭白菜", "白菜", "西兰花", "莴笋", "红菜苔", "芹菜", "韭菜", "番茄", "大葱", "小葱"]),
            (.mushroom, ["香菇", "姬菇"]),
            (.other, ["粉丝"]),
        ]
        return s.flatMap { c, names in names.map { Ingredient(name: $0, category: c, available: $0 != "桂鱼") } }
    }()

    static func load() -> [Ingredient] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([Ingredient].self, from: d) else { return starter }
        return list
    }

    static func save(_ list: [Ingredient]) {
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: key) }
    }
}

// MARK: - 食材库卡片

struct IngredientLibraryCard: View {
    @State private var items = IngredientStore.load()
    @State private var adding: IngredientCategory?
    @State private var newName = ""

    var body: some View {
        CardSection(title: "食材库", footer: "点一下切换这周有没有（亮的是有），长按可以删除。这周有的会发给 Claude 排菜") {
            HStack {
                Text("这周有 \(items.filter(\.available).count) / \(items.count) 样")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("全有") { setAll(true) }.font(.subheadline)
                Button("全没有") { setAll(false) }.font(.subheadline)
            }
            .buttonStyle(.borderless)
            .padding(.vertical, 10)

            ForEach(IngredientCategory.allCases) { cat in
                RowDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Label(cat.rawValue, systemImage: cat.symbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(cat.color)
                    FlowLayout(spacing: 8) {
                        ForEach(items.filter { $0.category == cat }) { ing in
                            chip(ing, cat)
                        }
                        Button {
                            newName = ""
                            adding = cat
                        } label: {
                            Image(systemName: "plus")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Capsule().stroke(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 10)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ingredientLibraryChanged)) { _ in
            items = IngredientStore.load()
        }
        .alert("加\(adding?.rawValue ?? "")", isPresented: Binding(get: { adding != nil }, set: { if !$0 { adding = nil } })) {
            TextField("食材名，比如 排骨", text: $newName)
            Button("加") { add() }
            Button("取消", role: .cancel) { adding = nil }
        } message: {
            Text("可以一次加好几样，用空格或逗号隔开")
        }
    }

    private func chip(_ ing: Ingredient, _ cat: IngredientCategory) -> some View {
        Button {
            if let i = items.firstIndex(of: ing) {
                items[i].available.toggle()
                IngredientStore.save(items)
            }
        } label: {
            Text(ing.name)
                .font(.subheadline.weight(ing.available ? .semibold : .regular))
                .foregroundStyle(ing.available ? Color.black.opacity(0.85) : Color.secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(ing.available ? cat.color : Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                items.removeAll { $0.name == ing.name }
                IngredientStore.save(items)
            } label: {
                Label("从食材库删除", systemImage: "trash")
            }
        }
    }

    private func setAll(_ on: Bool) {
        for i in items.indices { items[i].available = on }
        IngredientStore.save(items)
    }

    private func add() {
        guard let cat = adding else { return }
        let names = newName.components(separatedBy: CharacterSet(charactersIn: " ,，、;；\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for n in names where !items.contains(where: { $0.name == n }) {
            items.append(Ingredient(name: n, category: cat))
        }
        IngredientStore.save(items)
        adding = nil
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
    @State private var history: String?

    private var fullText: String {
        Self.text(range: range, note: note, history: withHistory ? history : nil)
    }

    var body: some View {
        CardSection(title: "让 Claude 排菜", footer: "复制后到 Claude 里粘贴（或直接分享到 Claude App）。Claude 排好会推到 App，回到这页往下拉就更新，不用重装") {
            Picker("", selection: $range) {
                ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.vertical, 10)

            TextField("补充一句（可不填），比如 周三不在家吃", text: $note)
                .padding(.vertical, 10)

            if history != nil {
                RowDivider()
                Toggle("带上血糖记录里我平时吃的菜", isOn: $withHistory)
                    .font(.subheadline)
                    .padding(.vertical, 8)
            }

            RowDivider()
            HStack(spacing: 12) {
                Button {
                    UIPasteboard.general.string = fullText
                    copied = true
                } label: {
                    Label(copied ? "已复制" : "复制食材库", systemImage: copied ? "checkmark" : "doc.on.doc")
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
        // 血糖记录只在打开页面时整理一次，打字时不重算
        .task { history = MealHistory.textForClaude() }
        .onChange(of: note) { _, _ in if copied { copied = false } }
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

    static func text(range: Range, note: String, history: String?) -> String {
        let items = IngredientStore.load()
        let have = items.filter(\.available)
        let now = Date()
        let monday = MealPlan.weekStart(of: now)
        var out: [String] = ["【阿波的食材库】"]
        for c in IngredientCategory.allCases {
            let names = have.filter { $0.category == c }.map(\.name)
            if !names.isEmpty { out.append("\(c.rawValue)：" + names.joined(separator: "、")) }
        }
        let missing = items.filter { !$0.available }.map(\.name)
        if !missing.isEmpty { out.append("这周没有：" + missing.joined(separator: "、")) }
        out.append("")
        switch range {
        case .next:
            let start = monday.addingTimeInterval(7 * 86400)
            let end = start.addingTimeInterval(6 * 86400)
            out.append("帮我用上面这些食材排下周（\(dayFmt.string(from: start)) 到 \(dayFmt.string(from: end))）的午餐和晚餐，排好推到阿波 App（start 写 \(isoFmt.string(from: start))）。")
        case .rest:
            out.append("今天是 \(dayFmt.string(from: now))。帮我用上面这些食材把这周今天到周日的午餐和晚餐重新排一下，前面已经过去的几天不用动，排好推到阿波 App。")
        }
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { out.append("补充：" + n) }
        if let history {
            out.append("")
            out.append(history)
            out.append("请参考我平时真做的这些菜和搭配来排，餐后偏高的少排。")
        }
        return out.joined(separator: "\n")
    }
}

#endif
