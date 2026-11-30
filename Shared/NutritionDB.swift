import SwiftUI

// 食材营养库：每 100 克生重的大约值（品种、产地、做法不同差别很大，只用来比高低）。
// 来源：
//   嘌呤 —— Kaneko 等 2014《Bio Pharm Bull》日本 270 多种食物嘌呤表
//   升糖指数 GI —— Atkinson 等 2008《国际 GI 表》（Diabetes Care）常见食物汇总
//   胆固醇、脂肪、蛋白质、维生素 D、维生素 C —— 美国农业部 FoodData Central（大约值）
//   草酸 —— 只分等级：哈佛草酸表为主，菠菜、苋菜、竹笋、空心菜参考国内外测定研究
// 没有可靠数据的格子留空，不编。

enum FoodGroup: String, CaseIterable {
    case seafood = "水产", meat = "肉蛋奶", soy = "豆制品", veg = "蔬菜", fungi = "菌菇海藻", staple = "主食", fruit = "水果坚果"
}

struct NutriFood: Identifiable {
    let name: String
    let group: FoodGroup
    var alias: [String] = []
    var purine: Double? = nil   // mg
    var chol: Double? = nil     // mg
    var fat: Double? = nil      // g
    var protein: Double? = nil  // g
    var vitD: Double? = nil     // µg
    var vitC: Double? = nil     // mg
    var gi: Double? = nil       // 葡萄糖 = 100
    var oxalate: Int? = nil     // 0 几乎没有 1 低 2 中 3 高 4 很高
    var note: String? = nil
    var id: String { name }

    /// 搜索 / 菜名匹配用的所有叫法
    var names: [String] { [name.components(separatedBy: "（").first ?? name] + alias }

    /// 好脂肪（ω-3 多的鱼）
    var goodFat: Bool { ["三文鱼", "青花鱼", "秋刀鱼", "沙丁鱼", "虹鳟", "鳗鱼"].contains(name) }
}

enum Nutrient: String, CaseIterable, Identifiable {
    case gi = "升糖指数", chol = "胆固醇", vitD = "维生素D", oxalate = "草酸", protein = "蛋白质", purine = "嘌呤", fat = "脂肪", vitC = "维生素C"
    var id: String { rawValue }

    var unit: String {
        switch self {
        case .purine, .chol, .vitC: return "mg"
        case .fat, .protein: return "g"
        case .vitD: return "µg"
        case .gi, .oxalate: return ""
        }
    }

    /// 越多越好
    var moreIsGood: Bool { self == .vitD || self == .vitC || self == .protein }

    func value(_ f: NutriFood) -> Double? {
        switch self {
        case .purine: return f.purine
        case .chol: return f.chol
        case .fat: return f.fat
        case .protein: return f.protein
        case .vitD: return f.vitD
        case .vitC: return f.vitC
        case .gi: return f.gi
        case .oxalate: return f.oxalate.map(Double.init)
        }
    }

    /// 0 低 1 中 2 高
    func level(_ v: Double) -> Int {
        switch self {
        case .purine: return v >= 150 ? 2 : v >= 50 ? 1 : 0
        case .chol: return v >= 200 ? 2 : v >= 70 ? 1 : 0
        case .fat: return v >= 15 ? 2 : v >= 5 ? 1 : 0
        case .protein: return v >= 15 ? 2 : v >= 8 ? 1 : 0
        case .vitD: return v >= 5 ? 2 : v >= 1 ? 1 : 0
        case .vitC: return v >= 40 ? 2 : v >= 15 ? 1 : 0
        case .gi: return v >= 70 ? 2 : v > 55 ? 1 : 0
        case .oxalate: return v >= 3 ? 2 : v >= 2 ? 1 : 0
        }
    }

    func text(_ v: Double) -> String {
        if self == .oxalate { return ["几乎没有", "低", "中", "高", "很高"][min(4, max(0, Int(v)))] }
        let n = v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
        return unit.isEmpty ? n : n + " " + unit
    }

    func levelText(_ v: Double) -> String {
        if self == .gi { return ["慢", "中", "快"][level(v)] }
        return moreIsGood ? ["少", "中", "多"][level(v)] : ["低", "中", "高"][level(v)]
    }

    /// 颜色：要少吃的高 = 红；越多越好的多 = 绿
    func color(_ v: Double) -> Color {
        let lv = level(v)
        let red = Color(red: 1.0, green: 0.32, blue: 0.32), green = Color(red: 0.25, green: 0.88, blue: 0.45)
        let orange = Color(red: 0.95, green: 0.62, blue: 0.25), gray = Color.secondary
        return moreIsGood ? [gray, orange, green][lv] : [green, orange, red][lv]
    }
}

enum NutritionData {
    private static func f(_ n: String, _ g: FoodGroup, _ a: [String] = [], pu: Double? = nil, ch: Double? = nil, fa: Double? = nil,
                          pr: Double? = nil, d: Double? = nil, c: Double? = nil, gi: Double? = nil, ox: Int? = nil, note: String? = nil) -> NutriFood {
        NutriFood(name: n, group: g, alias: a, purine: pu, chol: ch, fat: fa, protein: pr, vitD: d, vitC: c, gi: gi, oxalate: ox, note: note)
    }

    static let foods: [NutriFood] = [
        // 水产
        f("三文鱼", .seafood, ["鲑鱼"], pu: 119, ch: 55, fa: 13, pr: 20, d: 11, ox: 0, note: "养殖的维生素 D 约 3～11；脂肪多是 ω-3"),
        f("青花鱼", .seafood, ["鲭鱼", "鲐鱼"], pu: 122, ch: 70, fa: 14, pr: 19, d: 16, ox: 0, note: "脂肪多是 ω-3"),
        f("秋刀鱼", .seafood, [], pu: 155, ch: 68, fa: 24, pr: 18, d: 16, ox: 0, note: "脂肪多是 ω-3"),
        f("沙丁鱼", .seafood, [], pu: 210, ch: 61, fa: 10, pr: 21, d: 5, ox: 0),
        f("虹鳟", .seafood, ["鳟鱼"], pu: 181, ch: 59, fa: 6, pr: 20, d: 16, ox: 0),
        f("鲤鱼", .seafood, [], pu: 103, ch: 66, fa: 6, pr: 18, d: 25, ox: 0),
        f("鳗鱼", .seafood, ["鳗"], pu: 92, ch: 126, fa: 12, pr: 18, d: 23, ox: 0),
        f("金枪鱼", .seafood, ["吞拿鱼"], pu: 157, ch: 38, fa: 1, pr: 24, d: 2, ox: 0),
        f("鲣鱼", .seafood, [], pu: 211, ox: 0),
        f("竹荚鱼", .seafood, [], pu: 165, ox: 0),
        f("鲈鱼", .seafood, [], pu: 120, ch: 41, fa: 2, pr: 18, ox: 0),
        f("鲷鱼", .seafood, ["红鲷", "真鲷"], pu: 129, ch: 37, fa: 1, pr: 20, ox: 0),
        f("鳕鱼", .seafood, [], ch: 43, fa: 1, pr: 18, d: 1, ox: 0),
        f("鱼丸", .seafood, [], pu: 68),
        f("虾", .seafood, ["虾仁", "大虾", "基围虾", "白灼虾"], pu: 170, ch: 161, fa: 1, pr: 20, ox: 0, note: "嘌呤 144～195，看品种"),
        f("虾皮（干）", .seafood, ["虾米", "樱花虾"], pu: 749, note: "干货，一次吃得少"),
        f("生蚝", .seafood, ["牡蛎", "蚝"], pu: 185, ch: 50, fa: 2, pr: 9, d: 8, ox: 0),
        f("扇贝", .seafood, ["带子"], pu: 77, ch: 24, fa: 1, pr: 12, ox: 0),
        f("蛤蜊", .seafood, ["花甲", "蚬"], pu: 146, ch: 30, fa: 1, pr: 13, ox: 0),
        f("鲍鱼", .seafood, [], ch: 85, fa: 1, pr: 17, ox: 0, note: "嘌呤没有可靠数据"),
        f("鱿鱼", .seafood, [], pu: 187, ch: 233, fa: 1, pr: 16, ox: 0),
        f("章鱼", .seafood, ["八爪鱼"], pu: 137, ch: 48, fa: 1, pr: 15, ox: 0),
        f("螃蟹", .seafood, ["蟹"], pu: 136, ch: 55, fa: 1, pr: 18, ox: 0),
        f("海参", .seafood, [], pu: 6, fa: 0.3, pr: 5, ox: 0),
        f("海胆", .seafood, [], pu: 137, ox: 0),
        f("三文鱼籽", .seafood, ["鱼籽"], pu: 4, ch: 480, fa: 16, pr: 32, d: 44, ox: 0),
        // 肉蛋奶
        f("牛肉（瘦）", .meat, ["牛肉", "牛腱", "牛腿"], pu: 111, ch: 62, fa: 6, pr: 21, ox: 0),
        f("牛里脊", .meat, ["牛柳"], pu: 98, ch: 60, fa: 4, pr: 21, ox: 0),
        f("牛腩", .meat, [], pu: 79, ch: 70, fa: 20, pr: 17, ox: 0),
        f("猪瘦肉", .meat, ["瘦肉", "猪肉", "肉片", "肉丝", "炒肉"], pu: 91, ch: 62, fa: 6, pr: 21, ox: 0),
        f("猪里脊", .meat, [], pu: 120, ch: 60, fa: 3, pr: 21, ox: 0),
        f("五花肉", .meat, ["猪五花"], ch: 72, fa: 53, pr: 9, ox: 0),
        f("排骨", .meat, ["猪排骨"], pu: 76, ch: 80, fa: 23, pr: 15, ox: 0),
        f("猪肝", .meat, [], pu: 285, ch: 301, fa: 4, pr: 21, ox: 0),
        f("猪腰", .meat, ["腰花"], pu: 195, ch: 319, fa: 3, pr: 16, ox: 0),
        f("鸡胸肉", .meat, ["鸡胸"], pu: 141, ch: 73, fa: 2, pr: 23, ox: 0),
        f("鸡腿肉（去皮）", .meat, ["鸡腿", "鸡肉", "白切鸡"], pu: 123, ch: 90, fa: 5, pr: 19, ox: 0),
        f("鸡翅", .meat, ["鸡翼"], pu: 138, ch: 111, fa: 15, pr: 18, ox: 0),
        f("鸡皮", .meat, [], pu: 120, ch: 109, fa: 32, pr: 13, ox: 0),
        f("鸡肝", .meat, [], pu: 312, ch: 345, fa: 5, pr: 17, ox: 0),
        f("鸡胗", .meat, ["鸡肾"], pu: 143, ch: 370, fa: 3, pr: 18, ox: 0),
        f("羊肉", .meat, [], pu: 96, ch: 72, fa: 15, pr: 18, ox: 0),
        f("鸭肉（去皮）", .meat, ["鸭肉", "鸭"], ch: 76, fa: 6, pr: 18, ox: 0),
        f("火腿", .meat, [], pu: 74, ch: 53, fa: 9, pr: 18, ox: 0),
        f("培根", .meat, [], pu: 62, ch: 66, fa: 42, pr: 12, ox: 0),
        f("香肠", .meat, ["腊肠"], pu: 50, ch: 60, fa: 28, pr: 11, ox: 0),
        f("鸡蛋", .meat, ["蛋", "鸡蛋黄"], pu: 0, ch: 372, fa: 10, pr: 13, d: 2, ox: 0, note: "胆固醇几乎都在蛋黄里"),
        f("鹌鹑蛋", .meat, [], pu: 0, ch: 844, fa: 11, pr: 13, ox: 0),
        f("牛奶", .meat, ["全脂牛奶"], pu: 0, ch: 10, fa: 3.3, pr: 3.2, gi: 39, ox: 0),
        f("脱脂牛奶", .meat, [], pu: 0, ch: 2, fa: 0.1, pr: 3.4, gi: 37, ox: 0),
        f("酸奶", .meat, [], pu: 5, ch: 13, fa: 3.3, pr: 3.5, ox: 0),
        f("奶酪", .meat, ["芝士"], pu: 6, ch: 105, fa: 33, pr: 25, ox: 0),
        // 豆制品
        f("豆腐", .soy, ["老豆腐", "北豆腐"], pu: 31, ch: 0, fa: 5, pr: 8, ox: 2, note: "嫩豆腐嘌呤约 20"),
        f("千张", .soy, ["豆腐皮", "百叶"], ch: 0, fa: 16, pr: 25, ox: 2, note: "比豆腐浓缩"),
        f("腐竹（干）", .soy, ["腐竹"], ch: 0, fa: 22, pr: 45, ox: 2, note: "干货，泡发后按重量低很多"),
        f("豆腐干", .soy, ["豆干"], ch: 0, ox: 2),
        f("黄豆（干）", .soy, ["黄豆"], pu: 172, ch: 0, fa: 20, pr: 36, ox: 2),
        f("毛豆", .soy, [], pu: 48, ch: 0, fa: 5, pr: 12, ox: 2),
        f("纳豆", .soy, [], pu: 114, ch: 0),
        f("豆浆", .soy, [], pu: 22, ch: 0, fa: 2, pr: 3, ox: 1),
        f("豆芽", .soy, ["黄豆芽", "绿豆芽"], pu: 35, ch: 0, fa: 1, ox: 0),
        f("鹰嘴豆", .soy, ["鹰嘴豆米饭"], ch: 0, gi: 28, note: "米饭里掺鹰嘴豆，升糖会慢一些"),
        f("红腰豆", .soy, ["芸豆"], ch: 0, gi: 24, ox: 3),
        f("红豆（干）", .soy, ["红豆"], pu: 78, ch: 0),
        // 蔬菜
        f("菠菜", .veg, [], pu: 51, ch: 0, c: 28, ox: 4, note: "草酸最高的一类，先焯水"),
        f("苋菜", .veg, [], ch: 0, ox: 4),
        f("竹笋", .veg, ["笋"], pu: 63, ch: 0, c: 4, ox: 3),
        f("空心菜", .veg, ["通菜", "蕹菜"], ch: 0, c: 55, ox: 3),
        f("秋葵", .veg, [], pu: 40, ch: 0, c: 23, ox: 3),
        f("芦笋", .veg, [], pu: 55, ch: 0, c: 6, ox: 2),
        f("韭菜", .veg, [], pu: 19, ch: 0, ox: 2, note: "草酸数据少，国内资料按中等算"),
        f("芹菜", .veg, ["西芹"], ch: 0, c: 3, ox: 2),
        f("胡萝卜", .veg, [], pu: 2, ch: 0, c: 6, gi: 39, ox: 2, note: "GI 是煮熟的"),
        f("番茄", .veg, ["西红柿", "小番茄"], pu: 3, ch: 0, c: 14, ox: 2),
        f("茄子", .veg, [], pu: 51, ch: 0, c: 2, ox: 2),
        f("豆角", .veg, ["四季豆"], ch: 0, c: 12, ox: 2),
        f("青椒", .veg, ["辣椒", "青红椒"], pu: 69, ch: 0, c: 80, ox: 0),
        f("西兰花", .veg, [], pu: 70, ch: 0, c: 89, ox: 0),
        f("花菜", .veg, ["菜花"], pu: 57, ch: 0, c: 48, ox: 0),
        f("包菜", .veg, ["卷心菜", "椰菜", "甘蓝", "绿甘蓝", "紫甘蓝"], pu: 3, ch: 0, c: 37, ox: 0),
        f("莴笋", .veg, ["青笋", "莴苣"], ch: 0, c: 20),
        f("菜心", .veg, ["菜薹"], ch: 0),
        f("红菜苔", .veg, ["红菜薹", "菜苔"], ch: 0),
        f("黄心乌", .veg, ["乌塌菜", "塌菜"], ch: 0),
        f("茭白", .veg, [], ch: 0),
        f("豆苗", .veg, ["豌豆苗"], ch: 0),
        f("大白菜", .veg, ["白菜", "娃娃菜", "白菜心"], pu: 7, ch: 0, c: 27, ox: 0),
        f("上海青", .veg, ["小白菜", "青菜", "杭白菜"], ch: 0, c: 45, ox: 0),
        f("生菜", .veg, ["油麦菜"], ch: 0, c: 9, ox: 0),
        f("黄瓜", .veg, [], pu: 9, ch: 0, c: 3, ox: 0),
        f("苦瓜", .veg, [], pu: 10, ch: 0, c: 84),
        f("冬瓜", .veg, [], ch: 0, c: 13),
        f("丝瓜", .veg, [], ch: 0, c: 12),
        f("西葫芦", .veg, [], pu: 13, ch: 0, c: 18, ox: 0),
        f("南瓜", .veg, [], pu: 57, ch: 0, c: 9, gi: 64, ox: 0, note: "GI 是煮熟的"),
        f("洋葱", .veg, [], pu: 2, ch: 0, c: 7, ox: 0),
        f("大葱", .veg, ["葱"], pu: 41, ch: 0),
        f("大蒜", .veg, ["蒜"], pu: 17, ch: 0, c: 31),
        f("姜", .veg, ["生姜"], pu: 2, ch: 0),
        f("玉米", .veg, ["甜玉米", "玉米粒"], pu: 12, ch: 0, c: 7, gi: 52, ox: 0, note: "糯玉米升糖比甜玉米快很多"),
        f("土豆", .veg, ["马铃薯"], pu: 7, ch: 0, c: 20, gi: 78, ox: 3, note: "GI 是煮熟的；带皮烤的草酸更高"),
        f("红薯", .veg, ["番薯", "地瓜"], pu: 17, ch: 0, c: 2, gi: 63, ox: 3, note: "GI 是煮熟的，烤的更快"),
        f("芋头", .veg, [], ch: 0, c: 5, gi: 53, ox: 3, note: "GI 是煮熟的"),
        f("山药", .veg, ["淮山"], ch: 0, ox: 3),
        // 菌菇海藻
        f("鲜香菇", .fungi, ["香菇"], pu: 21, ch: 0, d: 0.4, ox: 0),
        f("干香菇", .fungi, ["冬菇"], pu: 380, ch: 0, note: "干重；泡发后倒掉泡发水能少很多"),
        f("姬菇", .fungi, ["蟹味菇", "白玉菇", "菌菇"], pu: 21, ch: 0, ox: 0),
        f("金针菇", .fungi, [], pu: 49, ch: 0, ox: 0),
        f("杏鲍菇", .fungi, [], pu: 13, ch: 0, ox: 0),
        f("平菇", .fungi, [], pu: 142, ch: 0, ox: 0),
        f("舞茸", .fungi, ["灰树花"], pu: 99, ch: 0, ox: 0),
        f("木耳（干）", .fungi, ["木耳", "黑木耳"], pu: 156, ch: 0, note: "干重；泡发后按重量低很多"),
        f("紫菜（干）", .fungi, ["紫菜"], pu: 592, ch: 0, note: "干货，一次只吃几克"),
        f("海带", .fungi, ["昆布"], pu: 46, ch: 0),
        f("裙带菜（干）", .fungi, ["裙带菜"], pu: 262, ch: 0),
        // 主食
        f("白米饭", .staple, ["米饭", "大米", "白饭"], pu: 26, ch: 0, fa: 0.3, pr: 3, gi: 73, ox: 1),
        f("糙米饭", .staple, ["糙米"], pu: 37, ch: 0, gi: 68, ox: 2),
        f("粉丝", .staple, ["绿豆粉丝"], ch: 0, gi: 39, note: "绿豆粉丝升糖不算快，但一把粉丝也顶小半碗饭"),
        f("白粥", .staple, ["粥", "米粥"], ch: 0, gi: 78, note: "同样的米，熬成粥比米饭升糖快"),
        f("燕麦粥（传统燕麦片）", .staple, ["燕麦", "燕麦饭"], ch: 0, gi: 55, ox: 0),
        f("即食燕麦片", .staple, [], ch: 0, gi: 79),
        f("小米粥", .staple, ["小米"], ch: 0, gi: 67),
        f("意大利面", .staple, ["面条", "意面"], ch: 0, gi: 49, ox: 2),
        f("乌冬面", .staple, [], ch: 0, gi: 55),
        f("米粉", .staple, ["河粉", "米线"], ch: 0, gi: 53),
        f("白面包", .staple, ["面包"], ch: 0, gi: 75, ox: 2),
        f("荞麦", .staple, [], pu: 76, ch: 0, ox: 4),
        // 水果坚果
        f("苹果", .fruit, [], pu: 0, ch: 0, c: 5, gi: 36, ox: 0),
        f("橙子", .fruit, ["橙"], ch: 0, c: 53, gi: 43, ox: 2),
        f("香蕉", .fruit, [], pu: 3, ch: 0, c: 9, gi: 51, ox: 1),
        f("菠萝", .fruit, [], ch: 0, c: 48, gi: 59, ox: 1),
        f("芒果", .fruit, [], ch: 0, c: 36, gi: 51, ox: 0),
        f("西瓜", .fruit, [], ch: 0, c: 8, gi: 76, ox: 0),
        f("柚子", .fruit, ["文旦", "沙田柚"], ch: 0, c: 61),
        f("猕猴桃", .fruit, ["奇异果"], ch: 0, c: 93, ox: 3),
        f("草莓", .fruit, [], pu: 2, ch: 0, c: 59, ox: 0),
        f("杏仁", .fruit, ["巴旦木"], pu: 31, ch: 0, fa: 50, pr: 21, ox: 4),
        f("花生", .fruit, [], pu: 49, ch: 0, fa: 49, pr: 26, ox: 4),
        f("核桃", .fruit, [], ch: 0, fa: 65, pr: 15, ox: 4),
        f("腰果", .fruit, [], ch: 0, fa: 44, pr: 18, ox: 4),
    ]

    /// 按名字或别名找
    static func search(_ q: String) -> [NutriFood] {
        let k = q.trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty else { return [] }
        let exact = foods.filter { $0.names.contains(k) }
        let fuzzy = foods.filter { f in !exact.contains { $0.id == f.id } && f.names.contains { $0.contains(k) || k.contains($0) } }
        return exact + fuzzy
    }

    /// 菜名里包含的食材（菜库里的菜 → 我常吃的食材）。
    /// 同一个位置有长名字匹配到就不算短的：「杭白菜」不算「大白菜」，「莴笋」不算「竹笋」。
    static func ingredients(in dishes: [String]) -> [NutriFood] {
        var ids = Set<String>()
        for d in dishes {
            var hits: [(NutriFood, Range<String.Index>)] = []
            for f in foods {
                for n in f.names {
                    var from = d.startIndex
                    while let r = d.range(of: n, range: from..<d.endIndex) {
                        hits.append((f, r)); from = r.upperBound
                    }
                }
            }
            for h in hits {
                let covered = hits.contains { o in
                    o.0.id != h.0.id && o.1.lowerBound <= h.1.lowerBound && o.1.upperBound >= h.1.upperBound
                        && d.distance(from: o.1.lowerBound, to: o.1.upperBound) > d.distance(from: h.1.lowerBound, to: h.1.upperBound)
                }
                if !covered { ids.insert(h.0.id) }
            }
        }
        return foods.filter { ids.contains($0.id) }
    }
}
