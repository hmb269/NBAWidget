import SwiftUI
import WidgetKit

#if !LITE
// 菜谱编辑：改某一天的菜、一键把一周里的某样食材换成另一样

struct MealEditDay: Identifiable {
    let id: Int   // 0 = 周一
}

struct EditDish: Identifiable, Equatable {
    let id = UUID()
    var name: String
}

/// 常用食材（换食材时可以直接点）
private let ingredientChips = [
    "三文鱼", "青花鱼", "桂鱼", "鲈鱼", "虾仁", "鲍鱼", "生蚝",
    "牛肉", "瘦肉", "鸡胸肉", "鸡腿肉", "鸡片", "鸡丝",
    "上海青", "杭白菜", "白菜", "西兰花", "红菜苔", "芹菜", "莴笋", "韭菜", "菜心", "生菜",
    "千张", "腐竹", "豆腐", "香菇", "姬菇", "番茄",
]

// MARK: - 改一天

struct DayEditor: View {
    let day: Int
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var lunch: [EditDish]
    @State private var dinner: [EditDish]
    @State private var saving = false
    @State private var errorText: String?

    init(day: Int, menu: DayMenu, onSaved: @escaping () -> Void) {
        self.day = day
        self.onSaved = onSaved
        _lunch = State(initialValue: menu.lunch.dishes.map { EditDish(name: $0.name) })
        _dinner = State(initialValue: menu.dinner.dishes.map { EditDish(name: $0.name) })
    }

    private var dayName: String { MealPlan.dayNames[day] }
    private var def: DayMenu { MealPlan.base(for: Date())[day] }
    private var fromClaude: Bool { MealRemote.menu(for: Date()) != nil }

    var body: some View {
        NavigationStack {
            List {
                mealSection("午餐", $lunch)
                mealSection("晚餐", $dinner)

                if let warn = dayWarning {
                    Section {
                        Label(warn, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }
                }

                Section {
                    Button(fromClaude ? "恢复成 Claude 排的\(dayName)" : "恢复\(dayName)的默认菜单") {
                        lunch = def.lunch.dishes.map { EditDish(name: $0.name) }
                        dinner = def.dinner.dishes.map { EditDish(name: $0.name) }
                    }
                } footer: {
                    Text("原来 午：\(def.lunch.dishes.map(\.name).joined(separator: "、"))\n原来 晚：\(def.dinner.dishes.map(\.name).joined(separator: "、"))\n改的只管这一周，下周会回到 Claude 排的（或默认）菜单")
                }

                if let errorText {
                    Section { Text(errorText).font(.footnote).foregroundStyle(.red) }
                }
            }
            .navigationTitle("改\(dayName)的菜")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("保存") { save() }.bold()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func mealSection(_ title: String, _ items: Binding<[EditDish]>) -> some View {
        Section {
            ForEach(items) { $d in
                HStack(spacing: 10) {
                    let k = MealPlan.kind(of: d.name)
                    Image(systemName: k.symbol)
                        .foregroundStyle(d.name.isEmpty ? Color.secondary : k.color)
                        .frame(width: 22)
                    TextField("菜名，比如 清蒸桂鱼", text: $d.name)
                }
            }
            .onDelete { items.wrappedValue.remove(atOffsets: $0) }

            HStack {
                Button {
                    items.wrappedValue.append(EditDish(name: ""))
                } label: {
                    Label("加一个菜", systemImage: "plus.circle.fill")
                }
                Spacer()
                Menu {
                    pickSection("水产", .seafood, items)
                    pickSection("肉", .meat, items)
                    pickSection("青菜", .veg, items)
                } label: {
                    Label("从常用菜选", systemImage: "list.bullet")
                }
            }
            .buttonStyle(.borderless)
        } header: {
            Text(title)
        } footer: {
            Text(summary(items.wrappedValue))
        }
    }

    @ViewBuilder
    private func pickSection(_ title: String, _ kind: DishKind, _ items: Binding<[EditDish]>) -> some View {
        Section(title) {
            ForEach(MealPlan.commonDishes.filter { $0.kind == kind }, id: \.name) { d in
                Button(d.name) {
                    // 有空白的那一行就填进去，没有就加一行
                    if let i = items.wrappedValue.firstIndex(where: { $0.name.trimmingCharacters(in: .whitespaces).isEmpty }) {
                        items.wrappedValue[i].name = d.name
                    } else {
                        items.wrappedValue.append(EditDish(name: d.name))
                    }
                }
            }
        }
    }

    /// 一顿的构成和提醒
    private func summary(_ items: [EditDish]) -> String {
        let names = items.map(\.name).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let kinds = names.map(MealPlan.kind(of:))
        let sea = kinds.filter { $0 == .seafood }.count
        let meat = kinds.filter { $0 == .meat }.count
        let veg = kinds.filter { $0 == .veg }.count
        var s = "\(sea + meat) 个荤菜，\(veg) 个青菜"
        if sea >= 2 { s += "。一顿两个水产，嘌呤偏高，换一个成鸡肉或猪肉" }
        if veg == 0 && !names.isEmpty { s += "。没有青菜，加一个" }
        if let k = MealPlan.starchy.first(where: { w in names.contains { $0.contains(w) } }) { s += "。有\(k)，这顿饭减半" }
        return s
    }

    /// 一天的提醒
    private var dayWarning: String? {
        func hasSea(_ items: [EditDish]) -> Bool { items.contains { !$0.name.isEmpty && MealPlan.kind(of: $0.name) == .seafood } }
        if hasSea(lunch) && hasSea(dinner) { return "午餐和晚餐都有水产，一天最好只吃一顿海鲜" }
        let all = (lunch + dinner).map(\.name)
        if all.filter({ $0.contains("生蚝") }).count > 0 && all.contains(where: { $0.contains("虾") || $0.contains("鲍") }) {
            return "生蚝嘌呤高，同一天别再吃虾和鲍鱼"
        }
        return nil
    }

    private func save() {
        saving = true
        errorText = nil
        Task {
            do {
                try await MealStore.save(day: day, lunch: lunch.map(\.name), dinner: dinner.map(\.name))
                WidgetCenter.shared.reloadAllTimelines()
                onSaved()
                dismiss()
            } catch {
                onSaved()
                errorText = error.localizedDescription
            }
            saving = false
        }
    }
}

// MARK: - 一键换食材

struct ReplaceIngredientSheet: View {
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var from = ""
    @State private var to = ""
    @State private var saving = false
    @State private var errorText: String?

    private var fromKey: String { from.trimmingCharacters(in: .whitespaces) }
    private var toKey: String { to.trimmingCharacters(in: .whitespaces) }

    /// 这周里出现过的常用食材
    private var presentChips: [String] {
        let names = MealPlan.week.flatMap { $0.lunch.dishes + $0.dinner.dishes }.map(\.name)
        return ingredientChips.filter { c in names.contains { $0.contains(c) } }
    }

    /// 会被换掉的菜：(周几, 午/晚, 原来, 换成)
    private var changes: [(Int, String, String, String)] {
        guard !fromKey.isEmpty, !toKey.isEmpty, fromKey != toKey else { return [] }
        var out: [(Int, String, String, String)] = []
        for (i, d) in MealPlan.week.enumerated() {
            for (label, meal) in [("午", d.lunch), ("晚", d.dinner)] {
                for dish in meal.dishes where dish.name.contains(fromKey) {
                    out.append((i, label, dish.name, dish.name.replacingOccurrences(of: fromKey, with: toKey)))
                }
            }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("这周没买的，比如 三文鱼", text: $from)
                    chips(presentChips) { from = $0 }
                } header: {
                    Text("把")
                }
                Section {
                    TextField("买到的，比如 桂鱼", text: $to)
                    chips(ingredientChips.filter { $0 != fromKey }) { to = $0 }
                } header: {
                    Text("换成")
                }
                Section {
                    if changes.isEmpty {
                        Text(fromKey.isEmpty || toKey.isEmpty ? "填好上面两项，这里会列出要改的菜" : "这周菜单里没有「\(fromKey)」")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(changes.enumerated()), id: \.offset) { _, c in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(MealPlan.dayNames[c.0]) \(c.1)").font(.caption).foregroundStyle(.secondary)
                                Text("\(c.2) → \(c.3)")
                            }
                        }
                    }
                } header: {
                    Text("会改这些菜")
                } footer: {
                    Text("只改菜名里的这个词，比如「清蒸三文鱼」→「清蒸桂鱼」。改完还可以点那一天再细调")
                }
                if let errorText {
                    Section { Text(errorText).font(.footnote).foregroundStyle(.red) }
                }
            }
            .navigationTitle("换食材")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("换 \(changes.count) 个菜") { apply() }
                            .bold()
                            .disabled(changes.isEmpty)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func chips(_ items: [String], tap: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.self) { c in
                    Button(c) { tap(c) }
                        .font(.subheadline)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private func apply() {
        saving = true
        errorText = nil
        let f = fromKey, t = toKey
        Task {
            do {
                for (i, d) in MealPlan.week.enumerated() {
                    let all = d.lunch.dishes + d.dinner.dishes
                    guard all.contains(where: { $0.name.contains(f) }) else { continue }
                    try await MealStore.save(day: i,
                                             lunch: d.lunch.dishes.map { $0.name.replacingOccurrences(of: f, with: t) },
                                             dinner: d.dinner.dishes.map { $0.name.replacingOccurrences(of: f, with: t) })
                }
                WidgetCenter.shared.reloadAllTimelines()
                onSaved()
                dismiss()
            } catch {
                onSaved()
                errorText = error.localizedDescription
            }
            saving = false
        }
    }
}
#endif
