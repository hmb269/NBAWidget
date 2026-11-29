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

    /// 每天固定的部分
    static let daily: [(String, String)] = [
        ("早餐", "两个鸡蛋、一小节玉米、一小个红薯、200ml 牛奶"),
        ("上午加餐", "一袋鲜核桃（35g）+ 一杯无糖酸奶，先吃核桃"),
        ("午餐 / 晚餐", "一碗杂粮饭 + 两个肉菜 + 一个青菜"),
        ("下午加餐", "柚子 2～3 瓣（约 150～200g 果肉）"),
        ("喝水", "全天约 2 升，分次喝，尿色淡黄"),
    ]

    /// 每顿怎么吃
    static let mealRules: [String] = [
        "两个肉菜里你夹的肉，加起来约 1～1.5 个掌心（100～150g），青菜多吃",
        "先吃青菜，再吃肉，最后吃饭",
        "米饭用胚芽米或丝苗米，掺 1/3 糙米或杂粮",
        "用山茶油清蒸、炒、煎，不油炸，少放盐",
        "一顿里不会有两个海鲜，一天最多一顿海鲜",
    ]

    /// 常用食材怎么吃
    static let ingredients: [(String, String, String)] = [
        ("生蚝", "一周最多 1 次，5～6 只，必须蒸熟", "嘌呤高，生吃有病菌风险"),
        ("鲍鱼、虾仁、青花鱼", "各一周 1 次左右", "嘌呤中等，尿酸正常，不叠加就行"),
        ("三文鱼、青花鱼", "合计每周至少 2～3 次", "ω-3 和维生素 D 高，帮胆固醇和维 D"),
        ("韭菜", "一周 1 次", "草酸偏高，对肾结石不友好"),
        ("千张、腐竹", "各一周 2 次，每次一小盘", "比豆腐浓缩，嘌呤和草酸更高"),
        ("粉丝", "吃的那顿饭减半", "几乎全是淀粉，影响血糖"),
        ("香菇、姬菇", "用鲜菇，不用干香菇", "干香菇嘌呤高很多"),
    ]

    /// 采购清单（一个人一周的量，家里几口人就乘几）
    static let shopping: [(String, String)] = [
        ("主食", "胚芽米或丝苗米约 1.5kg、杂粮约 0.5kg、粉丝 1 小把"),
        ("油", "山茶油 500ml，可以用一阵子"),
        ("水产", "三文鱼约 200g、青花鱼半条、虾仁约 80g、鲍鱼 2 只、生蚝 3～4 只"),
        ("肉", "瘦牛肉约 400g、鸡胸肉约 450g、猪瘦肉约 500g"),
        ("蛋和豆制品", "鸡蛋 14 个（只早餐吃）、千张和腐竹各少量"),
        ("蔬菜", "上海青、杭白菜、白菜、西兰花、莴笋、红菜苔、芹菜、韭菜、番茄、大葱、小葱，每次买 3～4 天的量"),
        ("菌菇", "鲜香菇、姬菇各一盒"),
        ("加餐", "鲜核桃 7 袋、无糖酸奶 7 杯、柚子 1 个"),
        ("早餐", "玉米、红薯、牛奶各 7 份"),
    ]

    /// 注意事项
    static let tips: [(String, String)] = [
        ("血糖", "第一次吃新食物测餐后 2 小时血糖，8 以下就说明没问题"),
        ("结石", "韭菜、菠菜、竹笋这类草酸高的菜少吃，吃前先焯水；水喝够 2 升"),
        ("尿酸", "肉汤、火锅汤少喝，不吃内脏，不喝啤酒"),
        ("体重", "每周称一次，保持稳步增加，主食不要刻意减"),
        ("替换", "同类可以互换：牛肉换猪瘦肉、三文鱼换青花鱼、上海青换杭白菜；每周保留两次三文鱼"),
        ("复查", "1 月底复查时带上血糖记录和体重变化给医生看"),
    ]
}
