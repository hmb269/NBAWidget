import SwiftUI
import Photos

// 「这一顿对我身体」的分析：App 和小组件都用。
// 小组件读不到 App 里存的体检指标（没有 App Group），所以 App 只把「哪项不正常」这几个开关
// 写进一个空相簿的名字里（只有是/否，没有具体数值），小组件从相簿名读。

struct HealthFlags: Equatable {
    var glucose = false   // 糖耐量偏高
    var chol = false      // 胆固醇偏高
    var vitDLow = false   // 维生素 D 偏低
    var stone = false     // 有结石
    var thin = false      // 偏瘦
    var uric = false      // 尿酸偏高
    var known = false     // 填过指标没有

    static let prefix = "阿波设置·指标·"
    private static func b(_ v: Bool) -> String { v ? "1" : "0" }

    var albumTitle: String {
        Self.prefix + "糖\(Self.b(glucose))·脂\(Self.b(chol))·D\(Self.b(vitDLow))·石\(Self.b(stone))·瘦\(Self.b(thin))·酸\(Self.b(uric))"
    }

    init() {}
    init(glucose: Bool, chol: Bool, vitDLow: Bool, stone: Bool, thin: Bool, uric: Bool) {
        self.glucose = glucose; self.chol = chol; self.vitDLow = vitDLow
        self.stone = stone; self.thin = thin; self.uric = uric; self.known = true
    }

    init?(albumTitle t: String) {
        guard t.hasPrefix(Self.prefix) else { return nil }
        let parts = t.dropFirst(Self.prefix.count).components(separatedBy: "·")
        func on(_ k: String) -> Bool { parts.contains(k + "1") }
        self.init(glucose: on("糖"), chol: on("脂"), vitDLow: on("D"), stone: on("石"), thin: on("瘦"), uric: on("酸"))
    }

    // MARK: 本地缓存 + 相簿

    private static let key = "healthFlagsTitle"

    static var current: HealthFlags {
        UserDefaults.standard.string(forKey: key).flatMap(HealthFlags.init(albumTitle:)) ?? HealthFlags()
    }

    private static func album() -> PHAssetCollection? {
        let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard st == .authorized || st == .limited else { return nil }
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "title BEGINSWITH %@", prefix)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: opts).firstObject
    }

    /// 小组件里调用
    static func refreshFromAlbum() {
        if let t = album()?.localizedTitle, HealthFlags(albumTitle: t) != nil {
            UserDefaults.standard.set(t, forKey: key)
        }
    }

    /// App 里调用：指标变了就改相簿名（没有就建一个空相簿）
    static func save(_ f: HealthFlags) async {
        UserDefaults.standard.set(f.albumTitle, forKey: key)
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        let title = f.albumTitle
        if let col = album() {
            guard col.localizedTitle != title else { return }
            try? await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest(for: col)?.title = title
            }
        } else {
            try? await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            }
        }
    }
}

struct MealInsight: Hashable {
    enum Kind: Int { case bad = 0, warn = 1, good = 2 }
    let kind: Kind
    let text: String

    var color: Color {
        switch kind {
        case .bad: return Color(red: 1.0, green: 0.36, blue: 0.36)
        case .warn: return Color(red: 0.98, green: 0.65, blue: 0.25)
        case .good: return Color(red: 0.28, green: 0.85, blue: 0.48)
        }
    }
    var symbol: String {
        switch kind {
        case .bad: return "exclamationmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .good: return "checkmark.circle.fill"
        }
    }
}

enum MealAnalysis {
    /// 一顿饭（两肉一青菜）对我身体的分析，要紧的排前面
    static func analyze(_ meal: Meal, flags f: HealthFlags = .current) -> [MealInsight] {
        let names = meal.dishes.map(\.name)
        // 蒜、葱、姜只是佐料，量少不算
        let foods = NutritionData.ingredients(in: names).filter { !["大蒜", "大葱", "姜"].contains($0.name) }
        guard !foods.isEmpty else { return [] }
        var out: [MealInsight] = []
        func list(_ xs: [NutriFood]) -> String { xs.prefix(2).map { $0.names.first ?? $0.name }.joined(separator: "、") }
        func top(_ n: Nutrient, _ ok: (Double) -> Bool) -> [NutriFood] {
            foods.filter { n.value($0).map(ok) ?? false }.sorted { (n.value($0) ?? 0) > (n.value($1) ?? 0) }
        }

        // 升糖
        let fastGI = top(.gi) { $0 >= 70 }
        let midGI = top(.gi) { $0 > 55 && $0 < 70 }
        if !fastGI.isEmpty {
            out.append(.init(kind: f.glucose ? .bad : .warn, text: "升糖：\(list(fastGI)) 升糖快，" + (f.glucose ? "饭要减半，最后吃" : "别配太多饭")))
        } else if !midGI.isEmpty {
            out.append(.init(kind: .warn, text: "升糖：\(list(midGI)) 有淀粉，算半碗饭，饭少盛点"))
        } else if f.glucose {
            out.append(.init(kind: .good, text: "升糖：菜本身不升糖，先吃菜和肉，饭一小碗"))
        }

        // 胆固醇 / 脂肪
        let highChol = top(.chol) { $0 >= 150 }
        if !highChol.isEmpty {
            let c = Int(Nutrient.chol.value(highChol[0]) ?? 0)
            out.append(.init(kind: f.chol ? .bad : .warn, text: "胆固醇：\(list(highChol)) 偏高（\(c) mg）" + (f.chol ? "，今天别再吃第二个蛋" : "")))
        }
        let fish = foods.filter(\.goodFat)
        if !fish.isEmpty {
            out.append(.init(kind: .good, text: "好脂肪：\(list(fish)) 的鱼油对血脂好"))
        }
        let fatty = top(.fat) { $0 >= 15 }.filter { !$0.goodFat }
        if !fatty.isEmpty {
            out.append(.init(kind: f.chol ? .bad : .warn, text: "脂肪：\(list(fatty)) 偏肥，汤少喝、肥的挑掉"))
        }

        // 维生素 D
        let vd = top(.vitD) { $0 >= 5 }
        if !vd.isEmpty {
            let v = Nutrient.vitD.text(Nutrient.vitD.value(vd[0]) ?? 0)
            out.append(.init(kind: .good, text: "维生素D：\(list(vd)) 有 \(v)" + (f.vitDLow ? "，正好补你偏低的" : "")))
        } else if f.vitDLow {
            out.append(.init(kind: .warn, text: "维生素D：这顿几乎没有，白天出去晒晒太阳"))
        }

        // 草酸（结石）
        let ox = top(.oxalate) { $0 >= 3 }
        let oxMid = top(.oxalate) { $0 == 2 }
        if !ox.isEmpty {
            out.append(.init(kind: f.stone ? .bad : .warn, text: "草酸：\(list(ox)) 草酸高，先焯水再炒" + (f.stone ? "，多喝水" : "")))
        } else if f.stone && !oxMid.isEmpty {
            out.append(.init(kind: .warn, text: "草酸：\(list(oxMid)) 中等，焯一下水更好"))
        }

        // 嘌呤
        let pu = top(.purine) { $0 >= 150 }
        if !pu.isEmpty {
            out.append(.init(kind: f.uric ? .bad : .warn, text: "嘌呤：\(list(pu)) 偏高，" + (f.uric ? "这顿少吃点" : "汤少喝就行")))
        }

        // 蛋白质
        let pr = top(.protein) { $0 >= 15 }
        if !pr.isEmpty {
            out.append(.init(kind: .good, text: "蛋白质：\(list(pr)) 够了" + (f.thin ? "，肉吃完对增重好" : "")))
        }

        // 维生素 C
        let vc = top(.vitC) { $0 >= 40 }
        if !vc.isEmpty {
            out.append(.init(kind: .good, text: "维生素C：\(list(vc)) 多，别炒太久"))
        }

        // 不正常的指标相关的排最前；同级按 坏 → 注意 → 好
        return out.enumerated().sorted { a, b in
            a.element.kind.rawValue != b.element.kind.rawValue ? a.element.kind.rawValue < b.element.kind.rawValue : a.offset < b.offset
        }.map(\.element)
    }

    /// 一句话结论
    static func verdict(_ xs: [MealInsight]) -> (String, Color) {
        let bad = xs.filter { $0.kind == .bad }.count
        let warn = xs.filter { $0.kind == .warn }.count
        if bad > 0 { return ("\(bad) 项要注意", MealInsight(kind: .bad, text: "").color) }
        if warn > 0 { return ("基本合适", MealInsight(kind: .warn, text: "").color) }
        return ("很合适", MealInsight(kind: .good, text: "").color)
    }
}
