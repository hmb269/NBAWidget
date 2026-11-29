import SwiftUI

// 一周菜谱：每顿两个肉菜 + 一个青菜，鸡蛋只在早餐吃。
// 按阿波的健康情况排的：控血糖、胆固醇偏高、维生素 D 偏低、右肾结石、在增重。
// App「菜谱」页和「今日菜单」小组件共用这里的数据。

enum DishKind {
    case seafood, meat, veg

    var color: Color {
        switch self {
        case .seafood: return Color(red: 0.30, green: 0.70, blue: 1.0)
        case .meat: return Color(red: 1.0, green: 0.50, blue: 0.40)
        case .veg: return Color(red: 0.35, green: 0.85, blue: 0.45)
        }
    }

    var symbol: String {
        switch self {
        case .seafood: return "fish.fill"
        case .meat: return "flame.fill"
        case .veg: return "leaf.fill"
        }
    }
}

struct Dish: Hashable {
    let name: String
    let kind: DishKind

    /// 种类按菜名自动判断：有鱼虾蚝鲍这些是水产，有肉鸡牛猪这些是肉，其他算青菜
    init(_ name: String) {
        self.name = name
        self.kind = MealPlan.kind(of: name)
    }
}

struct Meal: Equatable {
    let dishes: [Dish]

    /// 有粉丝、芋头这类淀粉多的菜，提醒饭减半
    var note: String? {
        for d in dishes {
            if let k = MealPlan.starchy.first(where: { d.name.contains($0) }) { return "有\(k)，饭减半" }
        }
        return nil
    }
}

struct DayMenu {
    let title: String   // 周一 … 周日
    let lunch: Meal
    let dinner: Meal
}

enum MealPlan {
    static let dayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    static let seafoodWords = ["鱼", "虾", "蚝", "鲍", "蟹", "贝", "蛤", "鱿", "螺", "蛏", "海参", "带子", "墨斗"]
    static let meatWords = ["肉", "牛", "猪", "鸡", "鸭", "鹅", "羊", "排骨", "腩", "肝", "火腿", "腊", "蛋"]
    static let starchy = ["粉丝", "粉条", "芋头", "土豆", "红薯", "玉米", "南瓜", "莲藕", "山药", "年糕"]

    static func kind(of name: String) -> DishKind {
        if seafoodWords.contains(where: { name.contains($0) }) { return .seafood }
        if meatWords.contains(where: { name.contains($0) }) { return .meat }
        return .veg
    }

    private static func meal(_ names: String...) -> Meal { Meal(dishes: names.map(Dish.init)) }

    /// 默认菜单（周一到周日），自己改过的那天以 MealStore 里的为准
    static let defaultWeek: [DayMenu] = [
        DayMenu(title: "周一",
                lunch: meal("西兰花炒虾仁", "香菇炒鸡片", "清炒上海青"),
                dinner: meal("葱爆牛肉", "芹菜炒瘦肉", "清炒杭白菜")),
        DayMenu(title: "周二",
                lunch: meal("山茶油煎三文鱼", "莴笋炒瘦肉", "蒜蓉西兰花"),
                dinner: meal("番茄炖牛肉（汤少喝）", "姬菇炒鸡胸肉", "清炒红菜苔")),
        DayMenu(title: "周三",
                lunch: meal("香煎青花鱼", "红菜苔炒瘦肉", "清炒上海青"),
                dinner: meal("芹菜炒牛肉", "千张炒瘦肉丝", "清炒杭白菜")),
        DayMenu(title: "周四",
                lunch: meal("西兰花炒鸡胸肉", "腐竹焖瘦肉", "清炒红菜苔"),
                dinner: meal("莴笋炒瘦肉片", "香菇蒸鸡", "蒜蓉白菜")),
        DayMenu(title: "周五",
                lunch: meal("清蒸三文鱼", "韭菜炒瘦肉丝", "蒜蓉西兰花"),
                dinner: meal("姬菇炒牛肉", "千张炒鸡丝", "清炒上海青")),
        DayMenu(title: "周六",
                lunch: meal("蒜蓉蒸鲍鱼", "芹菜炒鸡胸肉", "清炒红菜苔"),
                dinner: meal("番茄炒牛肉", "粉丝白菜焖瘦肉", "清炒上海青")),
        DayMenu(title: "周日",
                lunch: meal("蒜蓉粉丝蒸生蚝", "香菇炒瘦肉", "清炒杭白菜"),
                dinner: meal("葱爆牛肉", "腐竹焖鸡胸肉", "蒜蓉西兰花")),
    ]

    /// 某一周的底子：有 Claude 排的菜单就用它，没有就用默认
    static func base(for date: Date = Date()) -> [DayMenu] {
        guard let r = MealRemote.menu(for: date), r.valid else { return defaultWeek }
        return r.days.enumerated().map { i, d in
            DayMenu(title: dayNames[i],
                    lunch: Meal(dishes: d.lunch.map(Dish.init)),
                    dinner: Meal(dishes: d.dinner.map(Dish.init)))
        }
    }

    /// 某一天所在那周的菜单：这周自己改过的那天用自己改的（改的只管这一周，下周回到底子）
    static func week(for date: Date) -> [DayMenu] {
        let custom = MealStore.customDays(weekOf: date)
        let b = base(for: date)
        return (0..<7).map { custom[$0] ?? b[$0] }
    }

    /// 这周的菜单
    static var week: [DayMenu] { week(for: Date()) }

    /// 已经排好的下周菜单（周一的日期 + 7 天）
    static var upcoming: (start: Date, days: [DayMenu], note: String?)? {
        guard let r = MealRemote.upcoming, let s = r.startDate else { return nil }
        return (s, base(for: s), r.note)
    }

    /// Claude 给某天的一句提醒
    static func tip(for date: Date = Date()) -> String? {
        MealRemote.menu(for: date)?.days[index(for: date)].tip
    }

    /// 这周菜单是谁排的
    static var source: String {
        guard let r = MealRemote.menu(for: Date()) else { return "默认菜单" }
        return (r.by ?? "Claude") + " 排的" + (r.updated.map { " · \($0) 更新" } ?? "")
    }

    /// 这周的周一 0 点
    static func weekStart(of date: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        cal.timeZone = .current
        return cal.dateInterval(of: .weekOfYear, for: date)?.start ?? cal.startOfDay(for: date)
    }

    /// 周一的日期，比如 20261130（记在相簿名里，表示改的是哪一周）
    static func weekKey(of date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyyMMdd"
        return f.string(from: weekStart(of: date))
    }

    /// 默认菜单里出现过的菜，编辑时可以直接挑
    static var commonDishes: [Dish] {
        var seen = Set<String>()
        var out: [Dish] = []
        for d in (defaultWeek + week) {
            for x in d.lunch.dishes + d.dinner.dishes where !seen.contains(x.name) {
                seen.insert(x.name); out.append(x)
            }
        }
        return out
    }

    /// 0 = 周一 … 6 = 周日
    static func index(for date: Date = Date()) -> Int {
        let wd = Calendar(identifier: .gregorian).component(.weekday, from: date) // 1 = 周日
        return (wd + 5) % 7
    }

    static func day(for date: Date = Date()) -> DayMenu { week(for: date)[index(for: date)] }

    /// 下午两点以后，重点显示晚餐
    static func isDinnerTime(_ date: Date = Date()) -> Bool {
        Calendar.current.component(.hour, from: date) >= 14
    }
}
