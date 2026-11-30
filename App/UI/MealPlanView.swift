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
    @State private var syncText: String?
    @State private var upcoming = MealPlan.upcoming

    private static let md: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        return f
    }()

    private var todayIndex: Int { MealPlan.index(for: now) }
    private var today: DayMenu { week[todayIndex] }

    enum Tab: String, CaseIterable, Identifiable {
        case today = "今天", week = "一周", library = "菜库", nutrition = "营养"
        var id: String { rawValue }
    }
    @State private var tab: Tab = .today
    @State private var showNext = false

    var body: some View {
        PageScroll(title: "菜谱", subtitle: syncText ?? MealPlan.source) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            switch tab {
            case .today:
                dayCard(tomorrow: false)
                dayCard(tomorrow: true)
            case .week:
                weekSection
            case .library:
                DishLibraryCard()
                ClaudeCopyCard()
                MealHistoryCard()
                MealWidgetStyleCard()
            case .nutrition:
                MyNutritionView()
            }
        }
        .onAppear { now = Date(); week = MealPlan.week; upcoming = MealPlan.upcoming }
        .task { await sync(manual: false) }
        .refreshable { await sync(manual: true) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                now = Date()
                Task { await sync(manual: false) }
            }
        }
        .sheet(item: $editing) { e in
            DayEditor(day: e.index, date: e.date, menu: MealPlan.week(for: e.date)[e.index]) {
                week = MealPlan.week
                upcoming = MealPlan.upcoming
            }
        }
    }

    /// 一周：这周 / 下周切换，每天一行
    @ViewBuilder
    private var weekSection: some View {
        if let next = upcoming {
            Picker("", selection: $showNext) {
                Text("这周").tag(false)
                Text("下周（\(Self.md.string(from: next.start)) 起）").tag(true)
            }
            .pickerStyle(.segmented)
        }
        let showingNext = showNext && upcoming != nil
        let days = showingNext ? (upcoming?.days ?? week) : week
        let start = showingNext ? (upcoming?.start ?? now) : now
        CardSection(footer: showingNext ? upcoming?.note : "往下拉拿 Claude 排的新菜单。点某一天可以改") {
            ForEach(Array(days.enumerated()), id: \.offset) { i, day in
                if i > 0 { RowDivider() }
                Button {
                    editing = MealEditDay(index: i, date: start)
                } label: {
                    dayRow(day, isToday: !showingNext && i == todayIndex,
                           custom: MealStore.customDays(weekOf: start)[i] != nil)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 拿 Claude 排的新菜单
    private func sync(manual: Bool) async {
        // 把「哪项指标不正常」告诉小组件（大号小组件的「这顿对你」分析要用）
        let p = HealthProfile.saved
        if !p.isEmpty, HealthFlags.current != p.flags {
            await HealthFlags.save(p.flags)
            WidgetCenter.shared.reloadAllTimelines()
        }
        let changed = await MealRemote.update()
        now = Date()
        week = MealPlan.week
        upcoming = MealPlan.upcoming
        if changed { WidgetCenter.shared.reloadAllTimelines() }
        if manual {
            let ok = MealRemote.lastChecked.map { Date().timeIntervalSince($0) < 60 } == true
            if !ok {
                syncText = "连不上 GitHub，用的是上次的菜单"
            } else if let u = upcoming {
                syncText = "下周菜单已收到，\(Self.md.string(from: u.start)) 起换上"
            } else {
                syncText = changed ? "已换成 Claude 排的新菜单" : "已经是最新的菜单"
            }
            try? await Task.sleep(for: .seconds(3))
            syncText = nil
        }
    }

    // MARK: - 今天

    /// 今天 / 明天的卡片
    private func dayCard(tomorrow: Bool) -> some View {
        let date = tomorrow ? (Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now) : now
        let day = tomorrow ? MealPlan.day(for: date) : today
        let dinnerNow = !tomorrow && MealPlan.isDinnerTime(now)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("\(tomorrow ? "明天" : "今天") \(day.title)", systemImage: tomorrow ? "sunrise.fill" : "fork.knife")
                    .font(.headline)
                Spacer()
                if !tomorrow {
                    Text(dinnerNow ? "下一顿：晚餐" : "下一顿：午餐")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(mealAccent)
                }
                Button {
                    editing = MealEditDay(index: MealPlan.index(for: date), date: date)
                } label: {
                    Image(systemName: "pencil.circle.fill").font(.title3)
                }
                .buttonStyle(.borderless)
            }
            HStack(alignment: .top, spacing: 0) {
                mealColumn("午餐", day.lunch, highlighted: tomorrow || !dinnerNow)
                    .padding(.trailing, 10)
                mealColumn("晚餐", day.dinner, highlighted: tomorrow || dinnerNow)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1)
                    }
            }
            if let tip = MealPlan.tip(for: date) {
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

    /// 一顿：标题 + 三个菜（左右两栏用）
    private func mealColumn(_ title: String, _ meal: Meal, highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text(title).font(.subheadline.weight(.bold))
                    .foregroundStyle(highlighted ? mealAccent : .secondary)
                if let note = meal.note {
                    Text(note).font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            ForEach(meal.dishes, id: \.self) { dish in
                HStack(spacing: 6) {
                    Image(systemName: dish.kind.symbol)
                        .font(.caption)
                        .foregroundStyle(dish.kind.color)
                        .frame(width: 16)
                    Text(dish.name)
                        .font(.subheadline.weight(highlighted ? .semibold : .regular))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .opacity(highlighted ? 1 : 0.7)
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

    private func dayRow(_ day: DayMenu, isToday: Bool, custom: Bool, editable: Bool = true) -> some View {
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
                if editable {
                    Image(systemName: "pencil").font(.caption).foregroundStyle(.secondary)
                }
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
