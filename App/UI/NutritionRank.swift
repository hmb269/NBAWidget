import SwiftUI

#if !LITE
// 食材营养排名：嘌呤（尿酸）、胆固醇、脂肪、维生素 D、维生素 C、草酸。
// 每 100 克生重，大约值（不同品种、产地、做法差别很大，只用来比高低）。
// 来源：嘌呤——Kaneko 等 2014《Bio Pharm Bull》日本食物嘌呤表；
//      胆固醇 / 脂肪 / 维生素 D / 维生素 C——美国农业部 FoodData Central；
//      草酸——只分等级（各家数据差别太大），参考哈佛草酸表和国内测定研究。

struct NutriFood: Identifiable {
    let name: String
    var purine: Double? = nil   // mg
    var chol: Double? = nil     // mg
    var fat: Double? = nil      // g
    var vitD: Double? = nil     // µg
    var vitC: Double? = nil     // mg
    var oxalate: Int? = nil     // 0 几乎没有 1 低 2 中 3 高 4 很高
    var note: String? = nil
    var id: String { name }
}

enum Nutrient: String, CaseIterable, Identifiable {
    case purine = "嘌呤·尿酸", chol = "胆固醇", fat = "脂肪", vitD = "维生素D", vitC = "维生素C", oxalate = "草酸"
    var id: String { rawValue }

    var unit: String {
        switch self {
        case .purine, .chol, .vitC: return "mg"
        case .fat: return "g"
        case .vitD: return "µg"
        case .oxalate: return ""
        }
    }

    /// 越多越好（维生素）还是越少越好
    var moreIsGood: Bool { self == .vitD || self == .vitC }

    var tip: String {
        switch self {
        case .purine: return "尿酸主要来自嘌呤，看这一栏就行。≥150 算高。肉汤、火锅汤里溶出的嘌呤更多，汤少喝；干香菇泡发后倒掉泡发水能少很多"
        case .chol: return "胆固醇偏高时，排在前面的少吃。鸡蛋黄是大头，虾也不低；植物里没有胆固醇"
        case .fat: return "三文鱼、青花鱼的脂肪多是 ω-3，属于好脂肪；排骨、腐竹、千张的脂肪要算着吃"
        case .vitD: return "维生素 D 偏低就多吃排在前面的。食物里主要靠鱼，蔬菜里几乎没有，晒太阳也能补"
        case .vitC: return "维生素 C 怕久煮，清炒、快炒、蒸能留得多一些"
        case .oxalate: return "有草酸钙结石的，排在前面的少吃，吃之前先焯水再炒。鱼肉蛋几乎不含草酸；牛奶、豆腐里的钙能在肠道里和草酸结合"
        }
    }

    func value(_ f: NutriFood) -> Double? {
        switch self {
        case .purine: return f.purine
        case .chol: return f.chol
        case .fat: return f.fat
        case .vitD: return f.vitD
        case .vitC: return f.vitC
        case .oxalate: return f.oxalate.map(Double.init)
        }
    }

    /// 0 低 1 中 2 高
    func level(_ v: Double) -> Int {
        switch self {
        case .purine: return v >= 150 ? 2 : v >= 50 ? 1 : 0
        case .chol: return v >= 200 ? 2 : v >= 70 ? 1 : 0
        case .fat: return v >= 15 ? 2 : v >= 5 ? 1 : 0
        case .vitD: return v >= 5 ? 2 : v >= 1 ? 1 : 0
        case .vitC: return v >= 40 ? 2 : v >= 15 ? 1 : 0
        case .oxalate: return v >= 3 ? 2 : v >= 2 ? 1 : 0
        }
    }

    func levelText(_ v: Double) -> String {
        if self == .oxalate {
            return ["几乎没有", "低", "中", "高", "很高"][min(4, max(0, Int(v)))]
        }
        return moreIsGood ? ["少", "中", "多"][level(v)] : ["低", "中", "高"][level(v)]
    }
}

enum NutritionData {
    static let foods: [NutriFood] = [
        // 水产
        NutriFood(name: "三文鱼", purine: 119, chol: 55, fat: 13, vitD: 11, oxalate: 0, note: "养殖的维生素 D 大约 3～11"),
        NutriFood(name: "青花鱼", purine: 122, chol: 70, fat: 14, vitD: 16, oxalate: 0, note: "维生素 D 按大西洋鲭鱼"),
        NutriFood(name: "鲈鱼", purine: 120, chol: 41, fat: 2, oxalate: 0),
        NutriFood(name: "虾 / 虾仁", purine: 170, chol: 161, fat: 1, oxalate: 0, note: "嘌呤 144～195，看品种"),
        NutriFood(name: "生蚝", purine: 185, chol: 50, fat: 2, vitD: 8, oxalate: 0),
        NutriFood(name: "鲍鱼", chol: 85, fat: 1, oxalate: 0, note: "嘌呤没有可靠数据，按贝类算中等偏高"),
        NutriFood(name: "扇贝", purine: 77, chol: 24, fat: 1, oxalate: 0),
        // 肉蛋
        NutriFood(name: "牛肉（瘦）", purine: 90, chol: 62, fat: 6, oxalate: 0),
        NutriFood(name: "猪瘦肉", purine: 91, chol: 62, fat: 6, oxalate: 0),
        NutriFood(name: "排骨", purine: 76, chol: 80, fat: 23, oxalate: 0),
        NutriFood(name: "鸡胸肉", purine: 141, chol: 73, fat: 2, oxalate: 0),
        NutriFood(name: "鸡腿肉（去皮）", purine: 123, chol: 90, fat: 5, oxalate: 0),
        NutriFood(name: "鸡蛋", purine: 0, chol: 372, fat: 10, vitD: 2, oxalate: 0, note: "胆固醇几乎都在蛋黄里"),
        // 豆制品
        NutriFood(name: "豆腐", purine: 31, chol: 0, fat: 5, oxalate: 1),
        NutriFood(name: "千张", chol: 0, fat: 16, oxalate: 2, note: "比豆腐浓缩，嘌呤和草酸都比豆腐高"),
        NutriFood(name: "腐竹（干）", chol: 0, fat: 22, oxalate: 2, note: "干的，泡发后按重量会低很多"),
        NutriFood(name: "豆芽", purine: 35, chol: 0, fat: 1, oxalate: 1),
        // 青菜
        NutriFood(name: "菠菜", purine: 51, chol: 0, fat: 0.4, vitC: 28, oxalate: 4),
        NutriFood(name: "苋菜", chol: 0, fat: 0.3, oxalate: 4),
        NutriFood(name: "空心菜", chol: 0, fat: 0.2, oxalate: 3),
        NutriFood(name: "竹笋", chol: 0, fat: 0.3, oxalate: 3),
        NutriFood(name: "韭菜", purine: 19, chol: 0, fat: 0.4, oxalate: 2),
        NutriFood(name: "芹菜", chol: 0, fat: 0.2, vitC: 3, oxalate: 2),
        NutriFood(name: "西兰花", purine: 70, chol: 0, fat: 0.4, vitC: 89, oxalate: 1),
        NutriFood(name: "花菜", purine: 57, chol: 0, fat: 0.3, vitC: 48, oxalate: 1),
        NutriFood(name: "苦瓜", purine: 10, chol: 0, fat: 0.2, vitC: 84, oxalate: 1),
        NutriFood(name: "上海青", chol: 0, fat: 0.2, vitC: 45, oxalate: 1),
        NutriFood(name: "包菜", purine: 3, chol: 0, fat: 0.1, vitC: 37, oxalate: 1),
        NutriFood(name: "大白菜", purine: 7, chol: 0, fat: 0.2, vitC: 27, oxalate: 1),
        NutriFood(name: "番茄", purine: 3, chol: 0, fat: 0.2, vitC: 14, oxalate: 1),
        NutriFood(name: "生菜", chol: 0, fat: 0.2, vitC: 9, oxalate: 1),
        NutriFood(name: "茄子", purine: 51, chol: 0, fat: 0.2, vitC: 2, oxalate: 1),
        NutriFood(name: "黄瓜", chol: 0, fat: 0.1, vitC: 3, oxalate: 0),
        // 菌菇
        NutriFood(name: "鲜香菇", purine: 21, chol: 0, fat: 0.5, vitD: 0.4, oxalate: 0),
        NutriFood(name: "干香菇", purine: 380, chol: 0, fat: 3, oxalate: 0, note: "干重，泡发后倒掉泡发水能少很多"),
        NutriFood(name: "姬菇 / 蟹味菇", purine: 21, chol: 0, fat: 0.5, oxalate: 0),
        NutriFood(name: "金针菇", purine: 49, chol: 0, fat: 0.3, oxalate: 0),
        NutriFood(name: "木耳（干）", purine: 156, chol: 0, fat: 1.5, oxalate: 1, note: "干重，泡发后按重量低很多"),
        // 主食
        NutriFood(name: "大米", purine: 26, chol: 0, fat: 0.7, oxalate: 0),
    ]
}

// MARK: - 页面

struct NutritionRankView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var nutrient: Nutrient = .purine

    private var ranked: [(NutriFood, Double)] {
        NutritionData.foods.compactMap { f in nutrient.value(f).map { (f, $0) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Nutrient.allCases) { n in
                                Button(n.rawValue) { nutrient = n }
                                    .font(.subheadline.weight(nutrient == n ? .bold : .regular))
                                    .foregroundStyle(nutrient == n ? Color.black : Color.primary)
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(Capsule().fill(nutrient == n ? Color(red: 0.40, green: 0.88, blue: 0.88) : Color.white.opacity(0.1)))
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    Text(nutrient.tip).font(.footnote).foregroundStyle(.secondary)
                }

                Section {
                    let maxV = max(ranked.first?.1 ?? 1, 0.0001)
                    ForEach(Array(ranked.enumerated()), id: \.offset) { i, item in
                        row(i + 1, item.0, item.1, maxV)
                    }
                } header: {
                    Text(nutrient == .oxalate ? "从高到低（等级）" : "每 100 克，从高到低")
                } footer: {
                    Text("都是大约值，品种、产地、做法不同差别很大，只用来比高低。没有可靠数据的食材不列。\n来源：嘌呤—Kaneko 等 2014 日本食物嘌呤表；胆固醇、脂肪、维生素—美国农业部 FoodData Central；草酸—哈佛草酸表和国内测定研究，只分等级。")
                }
            }
            .navigationTitle("食材营养排名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.bold()
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func color(_ v: Double) -> Color {
        let lv = nutrient.level(v)
        if nutrient.moreIsGood {
            return [Color.secondary, Color(red: 0.95, green: 0.76, blue: 0.25), AppColor.up][lv]
        }
        return [AppColor.up, Color(red: 0.95, green: 0.62, blue: 0.25), AppColor.down][lv]
    }

    private func row(_ rank: Int, _ f: NutriFood, _ v: Double, _ maxV: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(rank)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 20, alignment: .leading)
                Text(f.name).font(.subheadline.weight(.semibold))
                Spacer()
                if nutrient != .oxalate {
                    Text((v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)) + " " + nutrient.unit)
                        .font(.subheadline.monospacedDigit())
                }
                Text(nutrient.levelText(v))
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(color(v).opacity(0.2)))
                    .foregroundStyle(color(v))
            }
            GeometryReader { g in
                Capsule().fill(color(v).opacity(0.7))
                    .frame(width: max(3, g.size.width * CGFloat(v / maxV)), height: 4)
            }
            .frame(height: 4)
            .padding(.leading, 20)
            if let note = f.note {
                Text(note).font(.caption2).foregroundStyle(.secondary).padding(.leading, 20)
            }
        }
        .padding(.vertical, 2)
    }
}

/// 菜谱页上的入口
struct NutritionRankCard: View {
    @State private var show = false
    var body: some View {
        Button {
            show = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.title3)
                    .foregroundStyle(Color(red: 0.40, green: 0.88, blue: 0.88))
                VStack(alignment: .leading, spacing: 2) {
                    Text("食材营养排名").font(.subheadline.weight(.semibold))
                    Text("嘌呤·尿酸、胆固醇、脂肪、维生素 D、维生素 C、草酸").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassCard(22)
        .sheet(isPresented: $show) { NutritionRankView() }
    }
}
#endif
