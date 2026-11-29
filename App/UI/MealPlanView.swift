import SwiftUI

#if !LITE
// 「菜谱」页：今天吃什么 + 一周菜单 + 每天固定 + 食材注意 + 采购清单

private let mealAccent = Color(red: 0.40, green: 0.88, blue: 0.88)

struct MealPlanView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var now = Date()

    private var todayIndex: Int { MealPlan.index(for: now) }
    private var today: DayMenu { MealPlan.week[todayIndex] }

    var body: some View {
        PageScroll(title: "菜谱", subtitle: "今天\(today.title) · 两个肉菜一个青菜") {
            todayCard

            CardSection(title: "一周菜单", footer: "蓝色是水产，橙色是肉，绿色是青菜") {
                ForEach(Array(MealPlan.week.enumerated()), id: \.offset) { i, day in
                    if i > 0 { RowDivider() }
                    dayRow(day, isToday: i == todayIndex)
                }
            }

            CardSection(title: "每天固定") {
                ForEach(Array(MealPlan.daily.enumerated()), id: \.offset) { i, item in
                    if i > 0 { RowDivider() }
                    labeledRow(item.0, item.1)
                }
            }

            CardSection(title: "每顿怎么吃") {
                ForEach(Array(MealPlan.mealRules.enumerated()), id: \.offset) { i, rule in
                    if i > 0 { RowDivider() }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1)").font(.subheadline.weight(.bold)).foregroundStyle(mealAccent)
                        Text(rule).font(.subheadline)
                    }
                    .padding(.vertical, 10)
                }
            }

            CardSection(title: "常用食材怎么吃") {
                ForEach(Array(MealPlan.ingredients.enumerated()), id: \.offset) { i, item in
                    if i > 0 { RowDivider() }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.0).font(.subheadline.weight(.semibold))
                        Text(item.1).font(.subheadline)
                        Text(item.2).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 10)
                }
            }

            CardSection(title: "采购清单", footer: "一个人一周的量，家里几口人就乘几") {
                ForEach(Array(MealPlan.shopping.enumerated()), id: \.offset) { i, item in
                    if i > 0 { RowDivider() }
                    labeledRow(item.0, item.1)
                }
            }

            CardSection(title: "注意事项") {
                ForEach(Array(MealPlan.tips.enumerated()), id: \.offset) { i, item in
                    if i > 0 { RowDivider() }
                    labeledRow(item.0, item.1)
                }
            }
        }
        .onAppear { now = Date() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
    }

    // MARK: - 今天

    private var todayCard: some View {
        let dinnerNow = MealPlan.isDinnerTime(now)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("今天 \(today.title)", systemImage: "fork.knife")
                    .font(.headline)
                Spacer()
                Text(dinnerNow ? "下一顿：晚餐" : "下一顿：午餐")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(mealAccent)
            }
            mealBlock("午餐", today.lunch, highlighted: !dinnerNow)
            mealBlock("晚餐", today.dinner, highlighted: dinnerNow)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(24)
    }

    private func mealBlock(_ title: String, _ meal: Meal, highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).font(.subheadline.weight(.bold))
                    .foregroundStyle(highlighted ? mealAccent : .secondary)
                if let note = meal.note {
                    Text(note).font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange.opacity(0.25)))
                        .foregroundStyle(.orange)
                }
            }
            ForEach(meal.dishes, id: \.self) { dish in
                HStack(spacing: 8) {
                    Image(systemName: dish.kind.symbol)
                        .font(.footnote)
                        .foregroundStyle(dish.kind.color)
                        .frame(width: 18)
                    Text(dish.name).font(.body.weight(highlighted ? .semibold : .regular))
                    if let note = dish.note {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(highlighted ? 0.10 : 0.04))
        )
        .opacity(highlighted ? 1 : 0.75)
    }

    // MARK: - 一周里的一天

    private func dayRow(_ day: DayMenu, isToday: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(day.title).font(.subheadline.weight(.bold))
                    .foregroundStyle(isToday ? mealAccent : .primary)
                if isToday {
                    Text("今天").font(.caption2.weight(.bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(mealAccent.opacity(0.25)))
                        .foregroundStyle(mealAccent)
                }
            }
            mealLine("午", day.lunch)
            mealLine("晚", day.dinner)
        }
        .padding(.vertical, 10)
    }

    private func mealLine(_ label: String, _ meal: Meal) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.caption.weight(.bold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                dishText(meal.dishes).font(.subheadline)
                if let note = meal.note {
                    Text(note).font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    /// 三个菜连成一行，按种类上色
    private func dishText(_ dishes: [Dish]) -> Text {
        var result = Text("")
        for (i, d) in dishes.enumerated() {
            if i > 0 { result = result + Text("、").foregroundColor(.secondary) }
            result = result + Text(d.name).foregroundColor(d.kind.color)
            if let note = d.note { result = result + Text("（\(note)）").foregroundColor(.secondary) }
        }
        return result
    }

    private func labeledRow(_ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold))
                .frame(width: 78, alignment: .leading)
            Text(text).font(.subheadline).foregroundStyle(Color.primary.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
    }
}
#endif
