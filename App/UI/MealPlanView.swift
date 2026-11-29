import SwiftUI
import WidgetKit

#if !LITE
// 「菜谱」页：今天吃什么 + 一周菜单 + 每天固定 + 食材注意 + 采购清单

private let mealAccent = Color(red: 0.40, green: 0.88, blue: 0.88)

struct MealPlanView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var now = Date()
    @State private var week = MealPlan.week
    @State private var editing: MealEditDay?
    @State private var replacing = false
    @State private var exporting = false
    @State private var syncText: String?

    private var todayIndex: Int { MealPlan.index(for: now) }
    private var today: DayMenu { week[todayIndex] }

    var body: some View {
        PageScroll(title: "菜谱", subtitle: "今天\(today.title) · 两个肉菜一个青菜") {
            claudeCard
            todayCard

            CardSection(title: "一周菜单", footer: "点某一天就能改那天的菜。蓝色是水产，橙色是肉，绿色是青菜（按菜名自动认）") {
                HStack {
                    Text("买的食材不一样？").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        replacing = true
                    } label: {
                        Label("换食材", systemImage: "arrow.left.arrow.right")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 10)
                ForEach(Array(week.enumerated()), id: \.offset) { i, day in
                    RowDivider()
                    Button {
                        editing = MealEditDay(id: i)
                    } label: {
                        dayRow(day, isToday: i == todayIndex, custom: MealStore.isCustom(i))
                    }
                    .buttonStyle(.plain)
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

            MealWidgetStyleCard()
        }
        .onAppear { now = Date(); week = MealPlan.week }
        .task { await sync(manual: false) }
        .refreshable { await sync(manual: true) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
        .sheet(item: $editing) { e in
            DayEditor(day: e.id, menu: week[e.id]) { week = MealPlan.week }
        }
        .sheet(isPresented: $replacing) {
            ReplaceIngredientSheet { week = MealPlan.week }
        }
        .sheet(isPresented: $exporting) {
            ClaudeExportSheet()
        }
    }

    // MARK: - Claude

    /// 拿 Claude 排的新菜单
    private func sync(manual: Bool) async {
        let changed = await MealRemote.update()
        now = Date()
        week = MealPlan.week
        if changed { WidgetCenter.shared.reloadAllTimelines() }
        if manual {
            syncText = MealRemote.lastChecked.map { Date().timeIntervalSince($0) < 60 } == true
                ? (changed ? "已换成 Claude 排的新菜单" : "已经是最新的菜单")
                : "连不上 GitHub，用的是上次的菜单"
        }
    }

    private var claudeCard: some View {
        let remote = MealRemote.menu(for: now)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.headline)
                    .foregroundStyle(Color(red: 0.85, green: 0.55, blue: 0.40))
                VStack(alignment: .leading, spacing: 2) {
                    Text(remote == nil ? "让 Claude 帮你排菜" : MealPlan.source)
                        .font(.subheadline.weight(.semibold))
                    Text(syncText ?? remote?.note ?? "把这周菜单和餐后血糖发给 Claude，它排好会直接更新到这里和小组件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Button {
                exporting = true
            } label: {
                Label("发给 Claude", systemImage: "paperplane.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .glassButton()
            Text("Claude 改好后，在这页往下拉一下就能更新")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(24)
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
                Button {
                    editing = MealEditDay(id: todayIndex)
                } label: {
                    Image(systemName: "pencil.circle.fill").font(.title3)
                }
                .buttonStyle(.borderless)
            }
            mealBlock("午餐", today.lunch, highlighted: !dinnerNow)
            mealBlock("晚餐", today.dinner, highlighted: dinnerNow)
            if let tip = MealPlan.tip(for: now) {
                Label(tip, systemImage: "lightbulb.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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

    private func dayRow(_ day: DayMenu, isToday: Bool, custom: Bool) -> some View {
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
                if custom {
                    Text("改过").font(.caption2.weight(.bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange.opacity(0.22)))
                        .foregroundStyle(.orange)
                }
                Spacer()
                Image(systemName: "pencil").font(.caption).foregroundStyle(.secondary)
            }
            mealLine("午", day.lunch)
            mealLine("晚", day.dinner)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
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

// MARK: - 今日菜单小组件外观

struct MealWidgetStyleCard: View {
    @State private var s = MealStyle.current
    @State private var message: String?

    var body: some View {
        CardSection(title: "今日菜单小组件", footer: message ?? "改了几秒后小组件会自动变。「跟设置走」就是用设置页里所有小组件统一的配色") {
            VStack(alignment: .leading, spacing: 8) {
                Text("底色")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 10) {
                    followTile
                        .onTapGesture { s.theme = -1 }
                    ForEach(WidgetThemes.all) { t in
                        ThemeSwatch(t: t, selected: s.theme == t.id)
                            .onTapGesture { s.theme = t.id }
                    }
                }
            }
            .padding(.vertical, 10)
            RowDivider()
            VStack(alignment: .leading, spacing: 8) {
                Text("点缀色")
                Text("标题和当前这一顿的颜色").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    ForEach(MealAccent.allCases) { a in
                        Circle().fill(a.color)
                            .frame(width: 28, height: 28)
                            .overlay(Circle().stroke(Color.white, lineWidth: s.accent == a ? 2.5 : 0))
                            .overlay {
                                if s.accent == a {
                                    Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white)
                                }
                            }
                            .onTapGesture { s.accent = a }
                    }
                }
            }
            .padding(.vertical, 10)
            RowDivider()
            VStack(alignment: .leading, spacing: 8) {
                Text("挂件")
                Text("挂在小组件右上角").font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 10) {
                    ForEach(MealCharm.allCases) { c in
                        VStack(spacing: 3) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                                if c == .none {
                                    Image(systemName: "nosign").font(.system(size: 18)).foregroundStyle(.secondary)
                                } else {
                                    Text(c.emoji).font(.system(size: 24))
                                }
                            }
                            .frame(height: 44)
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(s.charm == c ? mealAccent : Color.white.opacity(0.15), lineWidth: s.charm == c ? 2.5 : 0.8))
                            Text(c.title).font(.system(size: 10))
                                .foregroundStyle(s.charm == c ? Color.primary : Color.secondary)
                                .lineLimit(1)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { s.charm = c }
                    }
                }
            }
            .padding(.vertical, 10)
        }
        .task(id: s) {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, s.albumTitle != (MealStyle.savedTitle ?? MealStyle().albumTitle) else { return }
            do {
                try await MealStyle.save(s)
                WidgetCenter.shared.reloadAllTimelines()
                message = nil
            } catch {
                message = "保存失败：\(error.localizedDescription)"
            }
        }
    }

    /// 「跟设置走」：用设置页统一的小组件配色
    private var followTile: some View {
        let selected = s.theme == -1
        return VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.06))
                Image(systemName: "gearshape.fill").font(.system(size: 16)).foregroundStyle(.secondary)
            }
            .frame(height: 44)
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(selected ? mealAccent : Color.white.opacity(0.15), lineWidth: selected ? 2.5 : 0.8))
            Text("跟设置走").font(.system(size: 10))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}
#endif
