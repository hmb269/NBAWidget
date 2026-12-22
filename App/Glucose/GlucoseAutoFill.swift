import Foundation

/// 血糖仪同步完、或者给记录标了餐点之后，自动补上：
/// - 吃了什么：按「菜谱」里那天那顿的菜（只补还没填的）
/// - 备注：饭后的运动量（步数 / 消耗 / 锻炼分钟，从健康 App 读）
enum GlucoseAutoFill {
    /// 这条记录对应菜谱里哪一顿的菜（只有午餐后、晚餐后有菜谱）
    static func dishes(for r: GlucoseRecord, label: String?) -> [String]? {
        guard let l = label, GlucoseKind.of(l) == .after1 || GlucoseKind.of(l) == .after2 else { return nil }
        let day = MealPlan.day(for: r.date)
        let meal: Meal
        if l.hasPrefix("午餐") { meal = day.lunch }
        else if l.hasPrefix("晚餐") { meal = day.dinner }
        else { return nil }
        let names = meal.dishes.map(\.name).filter { !$0.isEmpty }
        return names.isEmpty ? nil : names
    }

    /// 补指定的记录；返回补了几条
    @MainActor @discardableResult
    static func fill(ids: Set<String>) async -> Int {
        guard !ids.isEmpty else { return 0 }
        var list = GlucoseLocal.load()
        let tags = GlucoseTags.all
        let foods = GlucoseFoods.all
        var changed = 0
        for i in list.indices where ids.contains(list[i].id) {
            let r = list[i]
            let label = tags[r.id] ?? GlucoseTags.auto(r)
            guard let kind = GlucoseKind.of(label), kind != .fasting else { continue }
            var did = false
            // 菜谱功能去掉了：不再按菜谱自动填菜，只补饭后运动量
            if false, (foods[r.id] ?? []).isEmpty, let d = dishes(for: r, label: label) {
                GlucoseFoods.set(d, for: r.id)
                did = true
            }
            let note = r.note ?? ""
            if !note.contains("饭后") {
                let a = await PostMeal.activity(before: r.date)
                if a.steps != nil || a.kcal != nil || a.exercise != nil {
                    list[i].note = note.isEmpty ? a.text : note + "；" + a.text
                    did = true
                }
            }
            if did { changed += 1 }
        }
        if changed > 0 {
            GlucoseLocal.save(list)
            NotificationCenter.default.post(name: .glucoseDataChanged, object: nil)
        }
        return changed
    }
}
