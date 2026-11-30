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
        let f = flags
        Task { await HealthFlags.save(f) }   // 小组件只拿得到「哪项不正常」
    }

    /// 只有是/否的开关，给小组件用
    var flags: HealthFlags {
        isEmpty ? HealthFlags()
            : HealthFlags(glucose: glucoseBad, chol: cholBad, vitDLow: vitDLow, stone: stone, thin: thin, uric: uricHigh)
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

// MARK: - 按我的指标给建议

extension HealthProfile {
    var glucoseBad: Bool { (ogtt2h ?? 0) >= 7.8 }
    var cholBad: Bool { (chol ?? 0) >= 5.2 || (ldl ?? 0) >= 3.4 }
    var vitDLow: Bool { (vitD ?? 99) < 30 }
    var uricHigh: Bool { (uric ?? 0) > 420 }
    var thin: Bool { (bmi ?? 20) < 18.5 }

    /// 这项指标对我要不要紧（不正常的排前面）
    func matters(_ n: Nutrient) -> Bool {
        switch n {
        case .gi: return glucoseBad
        case .chol, .fat: return cholBad
        case .vitD: return vitDLow
        case .oxalate: return stone
        case .protein: return thin
        case .purine: return uricHigh
        case .vitC: return false
        }
    }

    func status(_ n: Nutrient) -> String {
        switch n {
        case .gi: return glucoseBad ? "糖耐量偏高" : (ogtt2h == nil ? "没填糖耐量" : "正常")
        case .chol: return cholBad ? "胆固醇偏高" : (chol == nil ? "没填" : "正常")
        case .fat: return cholBad ? "胆固醇偏高" : "参考"
        case .vitD: return vitDLow ? (vitD == nil ? "没填" : "偏低，要多补") : "正常"
        case .oxalate: return stone ? "有结石" : "没有结石"
        case .protein: return thin ? "偏瘦，要吃够" : (bmi == nil ? "没填身高体重" : "正常")
        case .purine: return uricHigh ? "尿酸偏高" : (uric == nil ? "没填" : "尿酸正常，不用太忌")
        case .vitC: return "参考"
        }
    }
}

struct FoodAdvice {
    let verdict: String
    let color: Color
    let reasons: [(String, Color)]
}

enum NutritionAdvisor {
    static func advise(_ f: NutriFood, _ p: HealthProfile) -> FoodAdvice {
        let red = AppColor.down, green = AppColor.up, orange = Color(red: 0.95, green: 0.62, blue: 0.25)
        var bad: [String] = [], good: [String] = [], mild: [String] = []
        if let g = f.gi {
            let t = "（GI \(Int(g))）"
            if g >= 70 {
                if p.glucoseBad { bad.append("升糖快" + t + "，要控量，先吃菜和肉") } else { mild.append("升糖快" + t) }
            } else if g <= 55 {
                good.append("升糖慢" + t)
            } else {
                mild.append("升糖中等" + t)
            }
        }
        if let c = f.chol, c >= 200 {
            if p.cholBad { bad.append("胆固醇高（\(Int(c)) mg）") } else { mild.append("胆固醇高（\(Int(c)) mg）") }
        }
        if f.goodFat {
            good.append("脂肪多是 ω-3 好脂肪，对血脂有帮助")
        } else if let fa = f.fat, fa >= 15 {
            if p.cholBad { bad.append("脂肪多（\(Int(fa)) g）") } else { mild.append("脂肪多（\(Int(fa)) g）") }
        }
        if let d = f.vitD, d >= 5 {
            good.append(p.vitDLow ? "维生素 D 多（\(Nutrient.vitD.text(d))），正好补你偏低的" : "维生素 D 多")
        }
        if let o = f.oxalate {
            if o >= 3 {
                if p.stone { bad.append("草酸高，有结石要少吃，吃前先焯水") } else { mild.append("草酸高") }
            } else if o == 2 && p.stone {
                mild.append("草酸中等，焯水再做")
            }
        }
        if let pr = f.protein, pr >= 15 {
            good.append(p.thin ? "蛋白质多（\(Int(pr)) g），增重好" : "蛋白质多")
        }
        if let pu = f.purine, pu >= 150 {
            if p.uricHigh { bad.append("嘌呤高（\(Int(pu)) mg）") } else { mild.append("嘌呤高（\(Int(pu)) mg），别天天吃、汤少喝") }
        }
        if let c = f.vitC, c >= 40 { good.append("维生素 C 多") }

        let verdict: String, color: Color
        if !bad.isEmpty { verdict = "少吃"; color = red }
        else if !good.isEmpty && mild.isEmpty { verdict = "多吃"; color = green }
        else if !good.isEmpty { verdict = "可以吃"; color = green }
        else if !mild.isEmpty { verdict = "适量"; color = orange }
        else { verdict = "可以吃"; color = green }
        return FoodAdvice(verdict: verdict, color: color,
                          reasons: bad.map { ($0, red) } + mild.map { ($0, orange) } + good.map { ($0, green) })
    }
}

// MARK: - 「营养」分页

struct MyNutritionView: View {
    @State private var profile = HealthProfile.saved
    @State private var editing = false
    @State private var dishStats: [FoodStat] = []
    @State private var mine: [NutriFood] = []          // 我常吃的食材（从菜库菜名里认出来）
    @State private var detail: Nutrient?
    @State private var showGlucose = false

    private var ordered: [Nutrient] {
        let all = Nutrient.allCases
        return all.filter { profile.matters($0) } + all.filter { !profile.matters($0) }
    }

    var body: some View {
        VStack(spacing: 14) {
            FoodSearchCard(profile: profile)
            profileCard

            if !dishStats.isEmpty { glucoseCard }

            // 两张一排，同一排强制一样高
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                let list = ordered
                ForEach(Array(stride(from: 0, to: list.count, by: 2)), id: \.self) { i in
                    GridRow {
                        cardButton(list[i])
                        if i + 1 < list.count { cardButton(list[i + 1]) } else { Color.clear }
                    }
                }
            }

            Text("每 100 克生重的大约值，只用来比高低。来源：GI—Atkinson 2008 国际 GI 表；嘌呤—Kaneko 2014 日本食物嘌呤表；胆固醇、脂肪、蛋白质、维生素—美国农业部 FoodData Central；草酸只分等级（哈佛草酸表为主）。没有可靠数据的不列。指标只存在这台手机里。")
                .font(.caption2).foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
        .task {
            let dishes = DishLibrary.dishes(from: MealHistory.meals(days: 180))
            dishStats = dishes.filter { $0.avg != nil }
            mine = NutritionData.ingredients(in: dishes.map(\.name) + MealPlan.week.flatMap { $0.lunch.dishes + $0.dinner.dishes }.map(\.name))
        }
        .sheet(isPresented: $editing) {
            ProfileEditor(profile: profile) { p in
                profile = p
                p.save()
            }
        }
        .sheet(item: $detail) { n in
            NutrientDetailView(nutrient: n, profile: profile, mine: Set(mine.map(\.id)))
        }
        .sheet(isPresented: $showGlucose) {
            DishGlucoseView(stats: dishStats)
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
                        Text(cs[i].0)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(cs[i].1.opacity(0.18)))
                            .foregroundStyle(cs[i].1)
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
        if let v = p.ogtt2h { out.append(("糖耐量2小时 \(String(format: "%.1f", v))" + (v >= 7.8 ? " 偏高" : " 正常"), v >= 7.8 ? AppColor.down : AppColor.up)) }
        if let v = p.chol { out.append(("总胆固醇 \(String(format: "%.2f", v))" + (v >= 5.2 ? " 偏高" : " 正常"), v >= 5.2 ? AppColor.down : AppColor.up)) }
        if let v = p.ldl { out.append(("LDL \(String(format: "%.2f", v))" + (v >= 3.4 ? " 偏高" : v >= 3.0 ? " 接近上限" : " 正常"), v >= 3.4 ? AppColor.down : v >= 3.0 ? .orange : AppColor.up)) }
        if let v = p.vitD { out.append(("维生素D \(String(format: "%.1f", v))" + (v < 20 ? " 缺乏" : v < 30 ? " 偏低" : " 正常"), v < 30 ? AppColor.down : AppColor.up)) }
        if let v = p.uric { out.append(("尿酸 \(Int(v))" + (v > 420 ? " 偏高" : " 正常"), v > 420 ? AppColor.down : AppColor.up)) }
        if p.stone { out.append(("肾结石 有", AppColor.down)) }
        if let b = p.bmi { out.append(("BMI \(String(format: "%.1f", b))" + (b < 18.5 ? " 偏瘦" : b >= 24 ? " 偏胖" : " 正常"), b < 18.5 || b >= 24 ? .orange : AppColor.up)) }
        return out
    }

    // MARK: 我自己的餐后血糖

    private var glucoseCard: some View {
        let high = dishStats.sorted { ($0.avg ?? 0) > ($1.avg ?? 0) }.prefix(3)
        let low = dishStats.sorted { ($0.avg ?? 0) < ($1.avg ?? 0) }.prefix(3)
        return Button { showGlucose = true } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("我的餐后血糖", systemImage: "drop.fill").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                HStack(alignment: .top, spacing: 0) {
                    miniColumn("偏高的菜", high.map { ($0.name, String(format: "%.1f", $0.avg ?? 0)) }, AppColor.down)
                        .padding(.trailing, 10)
                    miniColumn("稳的菜", low.map { ($0.name, String(format: "%.1f", $0.avg ?? 0)) }, AppColor.up)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) { Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1) }
                }
                Text("按你自己记录里吃了那道菜那几顿的餐后 2 小时平均").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassCard(22)
    }

    private func miniColumn(_ title: String, _ items: [(String, String)], _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.bold)).foregroundStyle(color)
            ForEach(items.indices, id: \.self) { i in
                HStack(spacing: 4) {
                    Text(items[i].0).font(.footnote).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 2)
                    Text(items[i].1).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: 每项一张小卡：外面显示我常吃的

    private func cardButton(_ n: Nutrient) -> some View {
        Button { detail = n } label: { metricCard(n) }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func metricCard(_ n: Nutrient) -> some View {
        let matters = profile.matters(n)
        let items = mine.compactMap { f in n.value(f).map { (f, $0) } }
            .sorted { $0.1 > $1.1 }
            .prefix(4)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(n.rawValue).font(.subheadline.weight(.bold)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
            Text(profile.status(n))
                .font(.caption2.weight(.bold))
                .foregroundStyle(matters ? AppColor.down : .secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
            // 固定 4 行：不够的用空行补齐，所有卡片一样高
            let rows = Array(items)
            ForEach(0..<4, id: \.self) { i in
                HStack(spacing: 3) {
                    if i < rows.count {
                        Text(rows[i].0.names.first ?? rows[i].0.name).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 2)
                        Text(n.text(rows[i].1)).font(.caption2.monospacedDigit()).foregroundStyle(n.color(rows[i].1))
                    } else if i == 0 {
                        Text("点开看全部排名").font(.caption2).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    } else {
                        Text(" ").font(.caption)
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: 18)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassCard(18)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(matters ? AppColor.down.opacity(0.5) : Color.clear, lineWidth: 1)
        )
    }
}

// MARK: - 点进去：全部食材的排名，左右两栏

struct NutrientDetailView: View {
    let nutrient: Nutrient
    let profile: HealthProfile
    let mine: Set<String>
    @Environment(\.dismiss) private var dismiss

    private var all: [(NutriFood, Double)] {
        NutritionData.foods.compactMap { f in nutrient.value(f).map { (f, $0) } }
    }
    /// 左：要少吃的（高）或者要多吃的（多）
    private var left: [(NutriFood, Double)] {
        all.filter { nutrient.level($0.1) >= 1 }.sorted { $0.1 > $1.1 }
    }
    /// 右：放心吃的（低）或者含量少的
    private var right: [(NutriFood, Double)] {
        all.filter { nutrient.level($0.1) == 0 }.sorted { $0.1 < $1.1 }
    }

    private var tip: String {
        switch nutrient {
        case .gi: return "GI 越高升糖越快（≥70 快，≤55 慢）。鱼肉蛋青菜几乎没有碳水，不算 GI。同样是米，熬成粥更快；米饭掺鹰嘴豆、燕麦能慢下来。GI 低也要看吃多少"
        case .chol: return "胆固醇偏高时左边少吃，蛋黄和内脏最高；植物里没有胆固醇。三文鱼、青花鱼的油是好油"
        case .fat: return "三文鱼、青花鱼、秋刀鱼的脂肪多是 ω-3，属于好脂肪；五花肉、鸡皮、排骨、培根要少吃"
        case .vitD: return "维生素 D 主要靠鱼，左边多吃；植物里几乎没有。晒太阳也能补"
        case .oxalate: return "有结石的左边少吃，吃之前先焯水再炒。鱼肉蛋几乎不含草酸；牛奶、豆腐里的钙能在肠道里和草酸结合"
        case .protein: return "偏瘦要增重，左边多吃，每顿肉要吃够一掌心"
        case .purine: return "≥150 算高。尿酸正常的不用太忌，但内脏、肉汤、火锅汤、干香菇少吃；泡发干货倒掉泡发水"
        case .vitC: return "维生素 C 怕久煮，清炒、快炒、蒸留得多"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(profile.status(nutrient))
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill((profile.matters(nutrient) ? AppColor.down : AppColor.up).opacity(0.18)))
                            .foregroundStyle(profile.matters(nutrient) ? AppColor.down : AppColor.up)
                        Spacer()
                        Text("● 是你常吃的").font(.caption2).foregroundStyle(Color(red: 0.40, green: 0.88, blue: 0.88))
                    }
                    Text(tip).font(.footnote).foregroundStyle(.secondary)

                    HStack(alignment: .top, spacing: 10) {
                        column(nutrient.moreIsGood ? "多吃 · \(left.count)" : "少吃 · \(left.count)", left,
                               nutrient.moreIsGood ? AppColor.up : AppColor.down)
                        column(nutrient.moreIsGood ? "含量少 · \(right.count)" : "放心吃 · \(right.count)", right,
                               nutrient.moreIsGood ? Color.secondary : AppColor.up)
                    }
                    Text("每 100 克生重的大约值；草酸只分等级。")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .navigationTitle(nutrient.rawValue + "排名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() }.bold() }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func column(_ title: String, _ items: [(NutriFood, Double)], _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.footnote.weight(.bold)).foregroundStyle(color).padding(.bottom, 6)
            ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                let isMine = mine.contains(it.0.id)
                HStack(spacing: 4) {
                    Text("\(i + 1)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(width: 18, alignment: .leading)
                    Text(it.0.name)
                        .font(.caption.weight(isMine ? .bold : .regular))
                        .foregroundStyle(isMine ? Color(red: 0.40, green: 0.88, blue: 0.88) : Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 2)
                    Text(nutrient.text(it.1)).font(.caption2.monospacedDigit()).foregroundStyle(nutrient.color(it.1))
                }
                .padding(.vertical, 5)
                if i < items.count - 1 { Divider().overlay(Color.white.opacity(0.06)) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

// MARK: - 我吃过的菜：餐后血糖全部

struct DishGlucoseView: View {
    let stats: [FoodStat]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(stats.sorted { ($0.avg ?? 0) > ($1.avg ?? 0) }) { s in
                        HStack {
                            Text(s.name).font(.subheadline)
                            Text("×\(s.count)").font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.1f", s.avg ?? 0))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle((s.avg ?? 0) >= 8 ? AppColor.down : (s.avg ?? 0) >= 7 ? .orange : AppColor.up)
                        }
                    }
                } footer: {
                    Text("吃了这道菜的那几顿，餐后 2 小时血糖的平均。只吃过一两次的不太准，那顿高也可能是别的菜或米饭多。")
                }
            }
            .navigationTitle("我的餐后血糖")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() }.bold() } }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 查一样食材

struct FoodSearchCard: View {
    let profile: HealthProfile
    @State private var query = ""
    @State private var results: [NutriFood] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("查一样食材，比如 虾、红薯、鸡蛋", text: $query)
                    .submitLabel(.search)
                    .onSubmit { results = NutritionData.search(query) }
                if !query.isEmpty {
                    Button { query = ""; results = [] } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Capsule().fill(Color.white.opacity(0.08)))

            if !query.isEmpty && results.isEmpty {
                Text("没找到，换个叫法试试，比如 西红柿 → 番茄")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(results.prefix(3)) { f in resultCard(f) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(22)
        // 边打边查（只有一百多样，很快；只刷新这张卡片）
        .onChange(of: query) { _, q in results = NutritionData.search(q) }
    }

    private func resultCard(_ f: NutriFood) -> some View {
        let a = NutritionAdvisor.advise(f, profile)
        let items = Nutrient.allCases.compactMap { n in n.value(f).map { (n, $0) } }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(f.name).font(.headline)
                Text(f.group.rawValue).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(a.verdict)
                    .font(.subheadline.weight(.heavy))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(a.color.opacity(0.2)))
                    .foregroundStyle(a.color)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                ForEach(items.indices, id: \.self) { i in
                    let n = items[i].0, v = items[i].1
                    HStack(spacing: 4) {
                        Text(n.rawValue).font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 2)
                        Text(n.text(v)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(n.color(v))
                    }
                }
            }
            ForEach(a.reasons.indices, id: \.self) { i in
                Label(a.reasons[i].0, systemImage: "circle.fill")
                    .font(.footnote)
                    .foregroundStyle(a.reasons[i].1)
                    .labelStyle(DotLabel())
            }
            if let note = f.note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

private struct DotLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.font(.system(size: 6))
            configuration.title.foregroundStyle(.primary)
        }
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
