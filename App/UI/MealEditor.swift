import SwiftUI
import WidgetKit

#if !LITE
// 菜谱编辑：改某一天的菜、一键把一周里的某样食材换成另一样

struct MealEditDay: Identifiable {
    let index: Int      // 0 = 周一
    var date = Date()   // 改的是哪一周（这周 / 下周）
    var id: String { MealPlan.weekKey(of: date) + "-\(index)" }
}

struct EditDish: Identifiable, Equatable {
    let id = UUID()
    var name: String
}

// MARK: - 改一天

struct DayEditor: View {
    let day: Int
    let date: Date
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var lunch: [EditDish]
    @State private var dinner: [EditDish]
    @State private var saving = false
    @State private var errorText: String?

    init(day: Int, date: Date = Date(), menu: DayMenu, onSaved: @escaping () -> Void) {
        self.day = day
        self.date = date
        self.onSaved = onSaved
        _lunch = State(initialValue: menu.lunch.dishes.map { EditDish(name: $0.name) })
        _dinner = State(initialValue: menu.dinner.dishes.map { EditDish(name: $0.name) })
    }

    private var dayName: String { MealPlan.dayNames[day] }
    private var def: DayMenu { MealPlan.base(for: date)[day] }
    private var fromClaude: Bool { MealRemote.menu(for: date) != nil }
    private var nextWeek: Bool { MealPlan.weekStart(of: date) > MealPlan.weekStart(of: Date()) }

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
                    Text("原来 午：\(def.lunch.dishes.map(\.name).joined(separator: "、"))\n原来 晚：\(def.dinner.dishes.map(\.name).joined(separator: "、"))\n改的只管\(nextWeek ? "下周" : "这一周")。新写的菜名会自动收进「我的菜库」")
                }

                if let errorText {
                    Section { Text(errorText).font(.footnote).foregroundStyle(.red) }
                }
            }
            .navigationTitle("改\(nextWeek ? "下周" : "")\(dayName)的菜")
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
                // 新写的菜名先收进菜库（就算后面相册没权限也不影响）
                let known = Set(DishLibrary.dishes(from: MealHistory.meals(days: 180)).map(\.name))
                for n in (lunch + dinner).map({ MealStore.clean($0.name) }) where !n.isEmpty && !known.contains(n) {
                    DishLibrary.add(n)
                }
                try await MealStore.save(day: day, weekOf: date, lunch: lunch.map(\.name), dinner: dinner.map(\.name))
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
