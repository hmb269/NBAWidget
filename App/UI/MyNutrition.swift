import SwiftUI

#if !LITE
// 「营养」分页：按我自己的体检指标排食材。
// 指标只存在手机里（仓库是公开的，不把体检数值写进代码）：可以手动填，也可以粘贴 Claude 给的一行字。

struct HealthProfile: Codable, Equatable {
    var chol: Double?      // 总胆固醇 mmol/L
    var ldl: Double?       // 低密度脂蛋白 mmol/L
    var uric: Double?      // 尿酸 µmol/L
    var vitD: Double?      // 25-羟维生素D ng/ml
    var ogtt2h: Double?    // 糖耐量 2 小时 mmol/L
    var stone = false      // 有没有肾结石
    var height: Double?    // cm
    var weight: Double?    // kg

    var bmi: Double? {
        guard let h = height, let w = weight, h > 0 else { return nil }
        return w / ((h / 100) * (h / 100))
    }
    var isEmpty: Bool { self == HealthProfile() }

    private static let key = "myHealthProfile"
    static var saved: HealthProfile {
        guard let d = UserDefaults.standard.data(forKey: key),
              let p = try? JSONDecoder().decode(HealthProfile.self, from: d) else { return HealthProfile() }
        return p
    }
    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    /// 解析「总胆固醇X LDL X 尿酸X 维生素D X 糖耐量2小时X 结石有 身高X 体重X」这样的一行（X 是数字）
    static func parse(_ text: String, into base: HealthProfile) -> HealthProfile {
        var p = base
        func num(_ keys: [String]) -> Double? {
            for k in keys {
                let pattern = NSRegularExpression.escapedPattern(for: k) + "[^0-9]{0,4}([0-9]+(?:\\.[0-9]+)?)"
                guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                      let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                      let r = Range(m.range(at: 1), in: text) else { continue }
                return Double(text[r])
            }
            return nil
        }
        if let v = num(["总胆固醇", "胆固醇", "TC"]) { p.chol = v }
        if let v = num(["LDL", "低密度"]) { p.ldl = v }
        if let v = num(["尿酸"]) { p.uric = v }
        if let v = num(["维生素D", "维D", "25-羟维生素D"]) { p.vitD = v }
        if let v = num(["糖耐量2小时", "2小时", "OGTT"]) { p.ogtt2h = v }
        if let v = num(["身高"]) { p.height = v }
        if let v = num(["体重"]) { p.weight = v }
        if text.contains("结石有") || text.contains("有结石") { p.stone = true }
        if text.contains("结石无") || text.contains("无结石") || text.contains("没有结石") { p.stone = false }
        return p
    }
}

// MARK: - 营养数据里加蛋白质（增重用）

private let protein: [String: Double] = [
    "鸡胸肉": 23, "牛肉（瘦）": 21, "猪瘦肉": 21, "三文鱼": 20, "虾 / 虾仁": 20, "青花鱼": 19,
    "鸡腿肉（去皮）": 19, "鲈鱼": 18, "鲍鱼": 17, "排骨": 15, "鸡蛋": 13, "扇贝": 12,
    "生蚝": 9, "豆腐": 8, "千张": 25,
]

// MARK: - 升糖指数 GI（葡萄糖 = 100）
// 来源：Atkinson 等 2008《国际 GI 表》（Diabetes Care）常见食物汇总；燕麦饭用国内数据。
// 鱼、肉、蛋、青菜几乎不含碳水，不算 GI。

private let giFoods: [(String, Double)] = [
    ("白粥", 78), ("土豆（煮）", 78), ("即食燕麦粥", 79), ("西瓜", 76), ("白面包", 75),
    ("白米饭", 73), ("糙米饭", 68), ("小米粥", 67), ("南瓜（煮）", 64), ("红薯（煮）", 63),
    ("燕麦粥（传统燕麦片）", 55), ("芋头（煮）", 53), ("米粉", 53), ("甜玉米", 52), ("香蕉", 51),
    ("意大利面", 49), ("橙子", 43), ("燕麦饭", 42), ("牛奶", 39), ("胡萝卜（煮）", 39),
    ("脱脂牛奶", 37), ("苹果", 36), ("鹰嘴豆", 28),
]

/// 一项要注意的指标
private struct Concern: Identifiable {
    let id: String
    let title: String
    let status: String
    let bad: Bool            // 指标不正常（排前面）
    let advice: String
    let leftTitle: String
    let left: [(String, String)]     // 名字, 数值
    let rightTitle: String?
    let right: [(String, String)]
    let goodLeft: Bool       // 左边是「多吃」
}

struct MyNutritionView: View {
    @State private var profile = HealthProfile.saved
    @State private var editing = false
    @State private var dishStats: [FoodStat] = []
    @State private var expanded: String?

    var body: some View {
        VStack(spacing: 14) {
            profileCard
            ForEach(concerns) { c in concernCard(c) }
            Text("数值是每 100 克生重的大约值，只用来比高低。来源：GI—Atkinson 2008 国际 GI 表；嘌呤—Kaneko 2014 日本食物嘌呤表；胆固醇、脂肪、蛋白质、维生素—美国农业部 FoodData Central；草酸只分等级。指标只存在这台手机里。")
                .font(.caption2).foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
        .task {
            dishStats = DishLibrary.dishes(from: MealHistory.meals(days: 180)).filter { $0.avg != nil }
        }
        .sheet(isPresented: $editing) {
            ProfileEditor(profile: profile) { p in
                profile = p
                p.save()
            }
        }
    }

    // MARK: 我的指标

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("我的指标", systemImage: "person.text.rectangle").font(.headline)
                Spacer()
                Button(profile.isEmpty ? "填写" : "修改") { editing = true }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
            }
            if profile.isEmpty {
                Text("填上体检的几项指标，下面就按你的情况排：哪些要少吃、哪些多吃。可以直接粘贴 Claude 给你的那一行")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6) {
                    let cs = chips
                    ForEach(cs.indices, id: \.self) { i in
                        let c = cs[i]
                        Text(c.0)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(c.1.opacity(0.18)))
                            .foregroundStyle(c.1)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(22)
    }

    private var chips: [(String, Color)] {
        var out: [(String, Color)] = []
        let p = profile
        func f(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.2g", v) }
        if let v = p.ogtt2h { out.append(("糖耐量2小时 \(String(format: "%.1f", v))" + (v >= 7.8 ? " 偏高" : " 正常"), v >= 7.8 ? AppColor.down : AppColor.up)) }
        if let v = p.chol { out.append(("总胆固醇 \(String(format: "%.2f", v))" + (v >= 5.2 ? " 偏高" : " 正常"), v >= 5.2 ? AppColor.down : AppColor.up)) }
        if let v = p.ldl { out.append(("LDL \(String(format: "%.2f", v))" + (v >= 3.4 ? " 偏高" : v >= 3.0 ? " 接近上限" : " 正常"), v >= 3.4 ? AppColor.down : v >= 3.0 ? .orange : AppColor.up)) }
        if let v = p.vitD { out.append(("维生素D \(String(format: "%.1f", v))" + (v < 20 ? " 缺乏" : v < 30 ? " 偏低" : " 正常"), v < 30 ? AppColor.down : AppColor.up)) }
        if let v = p.uric { out.append(("尿酸 \(f(v))" + (v > 420 ? " 偏高" : " 正常"), v > 420 ? AppColor.down : AppColor.up)) }
        if p.stone { out.append(("肾结石 有", AppColor.down)) }
        if let b = p.bmi { out.append(("BMI \(String(format: "%.1f", b))" + (b < 18.5 ? " 偏瘦" : b >= 24 ? " 偏胖" : " 正常"), b < 18.5 || b >= 24 ? .orange : AppColor.up)) }
        return out
    }

    // MARK: 按指标排

    private func top(_ list: [NutriFood], _ value: (NutriFood) -> Double?, asc: Bool = false, n: Int = 6,
                     fmt: (Double) -> String) -> [(String, String)] {
        list.compactMap { f in value(f).map { (f, $0) } }
            .sorted { asc ? $0.1 < $1.1 : $0.1 > $1.1 }
            .prefix(n).map { ($0.0.name, fmt($0.1)) }
    }

    private var concerns: [Concern] {
        let foods = NutritionData.foods
        let animal = foods.filter { ($0.chol ?? 0) > 0 }
        let p = profile
        var list: [Concern] = []
        func mg(_ v: Double) -> String { "\(Int(v))" }

        // 餐后血糖：用自己的记录
        if !dishStats.isEmpty {
            let high = dishStats.sorted { ($0.avg ?? 0) > ($1.avg ?? 0) }.prefix(6)
                .map { ($0.name, String(format: "%.1f", $0.avg ?? 0)) }
            let low = dishStats.sorted { ($0.avg ?? 0) < ($1.avg ?? 0) }.prefix(6)
                .map { ($0.name, String(format: "%.1f", $0.avg ?? 0)) }
            let bad = (p.ogtt2h ?? 0) >= 7.8
            list.append(Concern(id: "glu", title: "餐后血糖", status: bad ? "糖耐量偏高，最要紧" : "看自己吃过的菜",
                                bad: true,
                                advice: "这是你自己记录里吃了那道菜那几顿的餐后 2 小时平均值。偏高的那几顿常常是菜少、米饭多，先吃菜和肉、饭最后吃",
                                leftTitle: "餐后偏高的菜", left: Array(high),
                                rightTitle: "餐后稳的菜", right: Array(low), goodLeft: false))
        }

        // 升糖指数
        let gBad = (p.ogtt2h ?? 0) >= 7.8
        let byGI = giFoods.sorted { $0.1 > $1.1 }
        list.append(Concern(id: "gi", title: "升糖指数 GI", status: gBad ? "糖耐量偏高，主食要挑" : "主食参考",
                            bad: gBad,
                            advice: "GI 越高升糖越快（≥70 快，≤55 慢）。同样是米，熬成粥比米饭快；米饭里掺鹰嘴豆、燕麦能慢下来。鱼肉蛋青菜几乎没有碳水，不算 GI。GI 低也要看吃多少，先吃菜和肉、饭最后吃",
                            leftTitle: "升糖快", left: byGI.prefix(8).map { ($0.0, "\(Int($0.1))") },
                            rightTitle: "升糖慢", right: byGI.reversed().prefix(8).map { ($0.0, "\(Int($0.1))") },
                            goodLeft: false))

        // 胆固醇
        let cholBad = (p.chol ?? 0) >= 5.2 || (p.ldl ?? 0) >= 3.4
        list.append(Concern(id: "chol", title: "胆固醇", status: cholBad ? "偏高，要注意" : (p.chol == nil ? "没填" : "正常"),
                            bad: cholBad,
                            advice: "蛋黄和虾的胆固醇最高；三文鱼、青花鱼的油是好油，照吃。青菜、豆腐没有胆固醇。排骨、腐竹脂肪多，也少吃",
                            leftTitle: "少吃（mg）", left: top(animal, { $0.chol }, fmt: mg),
                            rightTitle: "放心吃（mg）", right: top(animal, { $0.chol }, asc: true, fmt: mg), goodLeft: false))

        // 维生素 D
        let dBad = (p.vitD ?? 99) < 30
        list.append(Concern(id: "vitd", title: "维生素 D", status: dBad ? "偏低，要多补" : (p.vitD == nil ? "没填" : "正常"),
                            bad: dBad,
                            advice: "食物里主要靠鱼，每周吃 3～4 次青花鱼或三文鱼。青菜、猪牛鸡肉几乎没有。继续按时吃维生素 D 片，多晒太阳",
                            leftTitle: "多吃（µg）", left: top(foods, { $0.vitD }, fmt: { String(format: "%.1f", $0) }),
                            rightTitle: nil, right: [], goodLeft: true))

        // 结石 · 草酸
        let veg = foods.filter { $0.chol == 0 || $0.chol == nil }
        let ox = ["几乎没有", "低", "中", "高", "很高"]
        list.append(Concern(id: "ox", title: "结石 · 草酸", status: p.stone ? "有结石，要注意" : "没有结石",
                            bad: p.stone,
                            advice: "草酸高的先焯水再炒，水喝够 2 升。牛奶、豆腐里的钙能在肠道里和草酸结合，不用刻意少吃钙",
                            leftTitle: "少吃", left: top(veg, { $0.oxalate.map(Double.init) }, fmt: { ox[Int($0)] }),
                            rightTitle: "放心吃", right: top(veg.filter { $0.vitC != nil }, { $0.oxalate.map(Double.init) }, asc: true, fmt: { ox[Int($0)] }),
                            goodLeft: false))

        // 偏瘦 · 蛋白质
        let thin = (p.bmi ?? 20) < 18.5
        let prot = foods.filter { protein[$0.name] != nil }
        list.append(Concern(id: "prot", title: "增重 · 蛋白质", status: thin ? "偏瘦，要吃够" : (p.bmi == nil ? "没填身高体重" : "正常"),
                            bad: thin,
                            advice: "每顿肉要吃够一掌心，主食别减；蛋白质够了体重才长得上去",
                            leftTitle: "蛋白质多（g）", left: top(prot, { protein[$0.name] }, fmt: { "\(Int($0))" }),
                            rightTitle: nil, right: [], goodLeft: true))

        // 嘌呤 · 尿酸
        let uBad = (p.uric ?? 0) > 420
        list.append(Concern(id: "pur", title: "嘌呤 · 尿酸", status: uBad ? "尿酸偏高，要注意" : (p.uric == nil ? "没填" : "尿酸正常，不用太忌"),
                            bad: uBad,
                            advice: "肉汤、火锅汤嘌呤最多，汤少喝；干香菇泡发后倒掉泡发水。鸡蛋、豆腐、青菜嘌呤都低",
                            leftTitle: "嘌呤高（mg）", left: top(foods, { $0.purine }, fmt: mg),
                            rightTitle: "嘌呤低（mg）", right: top(foods.filter { ($0.chol ?? 0) > 0 || $0.name == "豆腐" }, { $0.purine }, asc: true, fmt: mg),
                            goodLeft: false))

        // 不正常的排前面
        return list.filter(\.bad) + list.filter { !$0.bad }
    }

    private func concernCard(_ c: Concern) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(c.title).font(.headline)
                Text(c.status)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill((c.bad ? AppColor.down : AppColor.up).opacity(0.18)))
                    .foregroundStyle(c.bad ? AppColor.down : AppColor.up)
                Spacer()
            }
            HStack(alignment: .top, spacing: 0) {
                column(c.leftTitle, c.left, color: c.goodLeft ? AppColor.up : AppColor.down)
                    .padding(.trailing, 10)
                if let rt = c.rightTitle {
                    column(rt, c.right, color: AppColor.up)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1)
                        }
                }
            }
            Text(c.advice).font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(22)
        .opacity(c.bad ? 1 : 0.85)
    }

    private func column(_ title: String, _ items: [(String, String)], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.bold)).foregroundStyle(color)
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                HStack(spacing: 4) {
                    Text(it.0).font(.subheadline).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 2)
                    Text(it.1).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

// MARK: - 填指标

struct ProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var p: HealthProfile
    @State private var paste = ""
    let onSave: (HealthProfile) -> Void

    init(profile: HealthProfile, onSave: @escaping (HealthProfile) -> Void) {
        _p = State(initialValue: profile)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("把 Claude 给的那一行粘贴到这里", text: $paste, axis: .vertical)
                        .lineLimit(2...4)
                    Button("识别并填进下面") { p = HealthProfile.parse(paste, into: p) }
                        .disabled(paste.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("粘贴一行（Claude 会给你）")
                }
                Section("体检指标") {
                    field("总胆固醇", "mmol/L", $p.chol)
                    field("LDL（低密度）", "mmol/L", $p.ldl)
                    field("尿酸", "µmol/L", $p.uric)
                    field("25-羟维生素D", "ng/ml", $p.vitD)
                    field("糖耐量 2 小时", "mmol/L", $p.ogtt2h)
                    Toggle("有肾结石", isOn: $p.stone)
                }
                Section("身高体重（算 BMI）") {
                    field("身高", "cm", $p.height)
                    field("体重", "kg", $p.weight)
                }
                Section {
                    Text("只存在这台手机里，不会上传。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("我的指标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") { onSave(p); dismiss() }.bold()
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func field(_ title: String, _ unit: String, _ value: Binding<Double?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("—", value: value, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
            Text(unit).font(.caption).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
        }
    }
}
#endif
