import WidgetKit
import SwiftUI
import AppIntents

// 今日菜单小组件：显示今天午餐和晚餐的三个菜（两肉一青菜）。
// 下午两点前重点显示午餐，之后重点显示晚餐；零点自动换到第二天。点一下打开 App 的「菜谱」页。

struct MealEntry: TimelineEntry {
    let date: Date
}

struct MealProvider: TimelineProvider {
    func placeholder(in context: Context) -> MealEntry { MealEntry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (MealEntry) -> Void) {
        completion(MealEntry(date: Date()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MealEntry>) -> Void) {
        RefreshSettings.refreshFromAlbum()   // 读外观设置
        MealStyle.refreshFromAlbum()
        MealStore.refreshFromAlbum()       // 读自己改过的菜单
        HealthFlags.refreshFromAlbum()     // 读哪项指标不正常（大号的「这顿对你」分析用）
        Task {
            // 看看 Claude 有没有排新菜单（拿不到就用上次存的）
            if (MealRemote.lastChecked.map { Date().timeIntervalSince($0) > 30 * 60 } ?? true) {
                await MealRemote.update()
            }
            let now = Date()
            let cal = Calendar.current
            let start = cal.startOfDay(for: now)
            let twoPM = cal.date(byAdding: .hour, value: 14, to: start) ?? now
            let midnight = cal.startOfDay(for: now.addingTimeInterval(86400)).addingTimeInterval(5)
            var entries = [MealEntry(date: now)]
            if now < twoPM { entries.append(MealEntry(date: twoPM)) }
            entries.append(MealEntry(date: midnight))
            // 最多 3 小时再看一次有没有新菜单
            let next = min(midnight, now.addingTimeInterval(3 * 3600))
            completion(Timeline(entries: entries, policy: .after(next)))
        }
    }
}

// MARK: - 点一下切换周几 / 点其他地方刷新

/// 小组件自己记住选的是周几（只在选的那天有效，第二天自动回到今天 / 明天）
enum MealDaySelection {
    private static let d = UserDefaults.standard
    private static func key(_ offset: Int) -> String { "mealSel\(offset)" }
    private static func dayKey(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func selected(offset: Int, now: Date) -> Int? {
        guard d.string(forKey: key(offset) + "_day") == dayKey(now) else { return nil }
        return d.object(forKey: key(offset)) as? Int
    }

    static func set(offset: Int, index: Int?) {
        if let index {
            d.set(index, forKey: key(offset))
            d.set(dayKey(Date()), forKey: key(offset) + "_day")
        } else {
            d.removeObject(forKey: key(offset))
        }
    }
}

struct SelectMealDayIntent: AppIntent {
    static var title: LocalizedStringResource = "看周几的菜单"
    static var isDiscoverable: Bool = false

    @Parameter(title: "今日0/明日1") var offset: Int
    @Parameter(title: "周几") var index: Int
    @Parameter(title: "是不是默认那天") var isDefault: Bool

    init() {}
    init(offset: Int, index: Int, isDefault: Bool) {
        self.offset = offset
        self.index = index
        self.isDefault = isDefault
    }

    func perform() async throws -> some IntentResult {
        MealDaySelection.set(offset: offset, index: isDefault ? nil : index)
        return .result()
    }
}

struct RefreshMealIntent: AppIntent {
    static var title: LocalizedStringResource = "刷新菜单"
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        MealStore.refreshFromAlbum()
        await MealRemote.update()
        return .result()
    }
}

struct MealWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MealPlan", provider: MealProvider()) { entry in
            MealWidgetView(now: entry.date).mealTheme()
        }
        .configurationDisplayName("今日菜单")
        .description("今天午餐和晚餐吃什么；大号下面还会分析这一顿对你身体的好坏。点一到日看那天的菜，点空白处刷新。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct MealTomorrowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MealPlanTomorrow", provider: MealProvider()) { entry in
            MealWidgetView(now: entry.date, offset: 1).mealTheme()
        }
        .configurationDisplayName("明日菜单")
        .description("明天午餐和晚餐吃什么，提前准备食材。点下面的一到日看那天的菜，点空白处刷新菜单。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

extension View {
    /// 菜谱小组件自己的配色：文字用深色还是浅色
    @ViewBuilder
    func mealTheme() -> some View {
        if let d = MealStyle.current.themeDef.dark {
            self.environment(\.colorScheme, d ? .dark : .light)
        } else {
            self
        }
    }
}

struct MealWidgetView: View {
    @Environment(\.widgetFamily) var family
    var now = Date()
    /// 0 = 今日菜单，1 = 明日菜单
    var offset = 0
    private let style = MealStyle.current

    private var accent: Color { style.accent.color }
    private func shifted(_ days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: now) ?? now.addingTimeInterval(Double(days) * 86400)
    }
    /// 默认显示哪天（今天 / 明天）
    private var baseDate: Date { shifted(offset) }
    private var defaultIndex: Int { MealPlan.index(for: baseDate) }
    /// 点了周几就显示那天（同一周里）
    private var selIndex: Int { MealDaySelection.selected(offset: offset, now: now) ?? defaultIndex }
    private var isDefaultDay: Bool { selIndex == defaultIndex }
    private var target: Date {
        Calendar.current.date(byAdding: .day, value: selIndex, to: MealPlan.weekStart(of: baseDate)) ?? baseDate
    }
    private var day: DayMenu { MealPlan.day(for: target) }
    private var isToday: Bool { Calendar.current.isDate(target, inSameDayAs: now) }
    /// 看的是今天就按时间重点显示下一顿；看别的天两顿都正常显示
    private var dinnerNow: Bool { isToday && MealPlan.isDinnerTime(now) }
    private var highlightLunch: Bool { !isToday || !dinnerNow }
    private var highlightDinner: Bool { !isToday || dinnerNow }
    private var tomorrow: DayMenu { MealPlan.day(for: Calendar.current.date(byAdding: .day, value: 1, to: target) ?? target) }
    private var isTomorrow: Bool { !isToday && Calendar.current.isDate(target, inSameDayAs: shifted(1)) }
    private var titleWord: String { isToday ? "今日菜单" : isTomorrow ? "明日菜单" : "菜单" }
    private var dateText: String {
        let f = DateFormatter(); f.dateFormat = "M/d"
        return f.string(from: target)
    }

    private var background: AnyShapeStyle {
        let t = style.themeDef
        return t.id == 0 ? AnyShapeStyle(systemWidgetBackground) : AnyShapeStyle(t.gradient)
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall: small
            case .systemLarge: large
            default: medium
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RefreshMealBackground())   // 点空白处刷新菜单
        .background(background)
        .containerBackground(background, for: .widget)
    }

    /// 一 二 三 四 五 六 日：点一下看那天
    private var dayPicker: some View {
        let names = ["一", "二", "三", "四", "五", "六", "日"]
        let todayIdx = Calendar.current.isDate(MealPlan.weekStart(of: baseDate), inSameDayAs: MealPlan.weekStart(of: now))
            ? MealPlan.index(for: now) : nil
        return HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { i in
                Button(intent: SelectMealDayIntent(offset: offset, index: i, isDefault: i == defaultIndex)) {
                    Text(names[i])
                        .font(.system(size: 11, weight: i == selIndex ? .bold : .medium))
                        .foregroundStyle(i == selIndex ? Color.white : (i == todayIdx ? accent : Color.secondary))
                        .frame(maxWidth: .infinity)
                        .frame(height: 20)
                        .background(Capsule().fill(i == selIndex ? accent : Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func header(_ text: String, charmSize: CGFloat = 22) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "fork.knife")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(accent)
            Text(text)
                .font(.system(size: 13, weight: .bold))
                .lineLimit(1)
            Spacer(minLength: 0)
            if style.charm != .none {
                Text(style.charm.emoji)
                    .font(.system(size: charmSize))
                    .rotationEffect(.degrees(12))
                    .frame(height: 16)   // 挂件稍微探出来一点，不把下面的内容往下挤
            }
        }
    }

    // MARK: 小：重点显示下一顿，另一顿一行带过

    private var small: some View {
        let main = dinnerNow ? day.dinner : day.lunch
        let other = dinnerNow ? day.lunch : day.dinner
        return VStack(alignment: .leading, spacing: 6) {
            header("\(isToday ? "" : isTomorrow ? "明天" : dateText + " ")\(day.title) \(dinnerNow ? "晚餐" : "午餐")", charmSize: 20)
            dishList(main, size: 13, spacing: 5)
            Spacer(minLength: 0)
            if let note = main.note {
                Text(note).font(.system(size: 10, weight: .semibold)).foregroundStyle(.orange).lineLimit(1)
            }
            Text("\(dinnerNow ? "午" : "晚")：\(other.dishes.map(\.name).joined(separator: "、"))")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    // MARK: 中：左边午餐，右边晚餐，中间一条细线

    private var medium: some View {
        VStack(alignment: .leading, spacing: 0) {
            header("\(titleWord) · \(day.title)\(isToday || isTomorrow ? "" : " · " + dateText)")
            Spacer(minLength: 6)
            twoSides(day, highlightDinner: highlightDinner, highlightLunch: highlightLunch, size: 14, spacing: 5)
            Spacer(minLength: 6)
            dayPicker
        }
    }

    // MARK: 大：上面今天两顿，下面「这一顿对你身体」的分析

    private var large: some View {
        // 今天：两点前分析午餐，之后分析晚餐；看别的日子默认午餐
        let mealName = dinnerNow ? "晚餐" : "午餐"
        let meal = dinnerNow ? day.dinner : day.lunch
        let insights = Array(MealAnalysis.analyze(meal).prefix(5))
        let verdict = MealAnalysis.verdict(insights)
        return VStack(alignment: .leading, spacing: 0) {
            header("\(titleWord) · \(day.title)\(isToday || isTomorrow ? "" : " · " + dateText)", charmSize: 26)
            Spacer(minLength: 8)
            twoSides(day, highlightDinner: highlightDinner, highlightLunch: highlightLunch, size: 15, spacing: 6)
            Spacer(minLength: 8)
            Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(accent)
                Text("这顿\(mealName)对你")
                    .font(.system(size: 12, weight: .bold))
                Spacer(minLength: 0)
                if !insights.isEmpty {
                    Text(verdict.0)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(verdict.1)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(verdict.1.opacity(0.16)))
                }
            }
            Spacer(minLength: 6)
            if insights.isEmpty {
                Text(MealPlan.tip(for: target) ?? "先吃青菜，再吃肉，最后吃饭")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(insights, id: \.self) { it in
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Image(systemName: it.symbol)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(it.color)
                            Text(it.text)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            dayPicker
        }
    }

    private func twoSides(_ d: DayMenu, highlightDinner: Bool, highlightLunch: Bool, size: CGFloat, spacing: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            mealSide("午餐", d.lunch, highlighted: highlightLunch, size: size, spacing: spacing)
                .padding(.trailing, 12)
            // 中间的细线跟右边内容一样高
            mealSide("晚餐", d.dinner, highlighted: highlightDinner, size: size, spacing: spacing)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1)
                }
        }
    }

    private func mealSide(_ title: String, _ meal: Meal, highlighted: Bool, size: CGFloat, spacing: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: size - 3, weight: .bold))
                    .foregroundStyle(highlighted ? accent : .secondary)
                if let note = meal.note {
                    Text(note)
                        .font(.system(size: size - 6, weight: .semibold))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            dishList(meal, size: size, spacing: spacing)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func dishList(_ meal: Meal, size: CGFloat, spacing: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(meal.dishes, id: \.self) { dish in
                HStack(spacing: 5) {
                    Image(systemName: dish.kind.symbol)
                        .font(.system(size: size - 3, weight: .semibold))
                        .foregroundStyle(dish.kind.color)
                        .frame(width: size)
                    Text(dish.name)
                        .font(.system(size: size, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
    }
}

/// 小组件空白处：点一下刷新菜单
struct RefreshMealBackground: View {
    var body: some View {
        Button(intent: RefreshMealIntent()) {
            Color.clear.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
