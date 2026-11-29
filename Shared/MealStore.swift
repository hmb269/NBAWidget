import Foundation
import Photos

// 自己改过的菜单（只管改的那一周）。重签名后 App 和小组件不能共享存储，
// 所以每改一天，就用一个空相簿的名字记下来，小组件读相簿名：
//   「阿波菜谱·周三·w20261123·午·香煎桂鱼、红菜苔炒瘦肉、清炒上海青·晚·芹菜炒牛肉、千张炒瘦肉丝、清炒杭白菜」
// w 后面是那周的周一。恢复时改成「阿波菜谱·周三·w20261123·默认」（不删相簿，免得系统每次弹窗确认）。

enum MealStore {
    static let prefix = "阿波菜谱·"
    private static let key = "mealCustomTitles"   // [周几序号: 相簿名]

    // MARK: 编码

    /// 菜名里不能有分隔符
    static func clean(_ name: String) -> String {
        name.replacingOccurrences(of: "·", with: " ")
            .replacingOccurrences(of: "、", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func title(day i: Int, week: String, lunch: [String], dinner: [String]) -> String {
        let l = lunch.map(clean).filter { !$0.isEmpty }.joined(separator: "、")
        let d = dinner.map(clean).filter { !$0.isEmpty }.joined(separator: "、")
        return prefix + MealPlan.dayNames[i] + "·w" + week + "·午·" + l + "·晚·" + d
    }

    static func defaultTitle(day i: Int, week: String) -> String { prefix + MealPlan.dayNames[i] + "·w" + week + "·默认" }

    /// 旧版相簿名没有记周，算作 2026-11-23 那周（菜谱功能就是那周加的）
    private static let legacyWeek = "20261123"

    /// 相簿名 → (周几序号, 哪一周, 那天的菜单)；「默认」返回菜单 nil
    static func decode(_ t: String) -> (Int, String, DayMenu?)? {
        guard t.hasPrefix(prefix) else { return nil }
        var parts = t.dropFirst(prefix.count).components(separatedBy: "·")
        guard let name = parts.first, let i = MealPlan.dayNames.firstIndex(of: name) else { return nil }
        var week = legacyWeek
        if parts.count > 1, parts[1].hasPrefix("w") {
            week = String(parts[1].dropFirst())
            parts.remove(at: 1)
        }
        if parts.count == 2, parts[1] == "默认" { return (i, week, nil) }
        guard parts.count == 5, parts[1] == "午", parts[3] == "晚" else { return nil }
        func meal(_ s: String) -> Meal {
            Meal(dishes: s.components(separatedBy: "、").filter { !$0.isEmpty }.map(Dish.init))
        }
        return (i, week, DayMenu(title: name, lunch: meal(parts[2]), dinner: meal(parts[4])))
    }

    // MARK: 本地缓存（App、小组件各存一份）

    private static var titles: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// 某一周自己改过的天
    static func customDays(weekOf date: Date) -> [Int: DayMenu] {
        let wk = MealPlan.weekKey(of: date)
        var out: [Int: DayMenu] = [:]
        for (_, t) in titles {
            if let r = decode(t), r.1 == wk, let menu = r.2 { out[r.0] = menu }
        }
        return out
    }

    /// 这周的这天自己改过没有
    static func isCustom(_ i: Int) -> Bool { customDays(weekOf: Date())[i] != nil }

    // MARK: 相簿

    private static func albums() -> [PHAssetCollection] {
        let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard st == .authorized || st == .limited else { return [] }
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "title BEGINSWITH %@", prefix)
        let r = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: opts)
        var out: [PHAssetCollection] = []
        r.enumerateObjects { c, _, _ in out.append(c) }
        return out
    }

    /// 小组件里调用：从相簿名读最新菜单
    static func refreshFromAlbum() {
        let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard st == .authorized || st == .limited else { return }
        var t: [String: String] = [:]
        for c in albums() {
            if let title = c.localizedTitle, let r = decode(title) { t[r.1 + "-" + String(r.0)] = title }
        }
        titles = t
    }

    /// App 里调用：保存某一周的某一天（默认这周；和底子一样就记成「默认」）
    static func save(day i: Int, weekOf date: Date = Date(), lunch: [String], dinner: [String]) async throws {
        let def = MealPlan.base(for: date)[i]
        let wk = MealPlan.weekKey(of: date)
        let isDefault = lunch.map(clean).filter { !$0.isEmpty } == def.lunch.dishes.map(\.name)
            && dinner.map(clean).filter { !$0.isEmpty } == def.dinner.dishes.map(\.name)
        let newTitle = isDefault ? defaultTitle(day: i, week: wk) : title(day: i, week: wk, lunch: lunch, dinner: dinner)

        var t = titles
        t[wk + "-" + String(i)] = newTitle
        // 旧版只按周几存，过期的顺手清掉
        let thisWeek = MealPlan.weekKey(of: Date())
        t = t.filter { decode($0.value).map { $0.1 >= thisWeek } ?? false }
        t[wk + "-" + String(i)] = newTitle
        titles = t

        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw NSError(domain: "阿波", code: 1, userInfo: [NSLocalizedDescriptionKey: "没有相册权限，小组件读不到改过的菜单（App 里已经改好了）"])
        }
        // 同一周同一天的相簿优先；没有就拿这天已经过期（早于这周）的相簿来改名；再没有才新建
        let dayPrefix = prefix + MealPlan.dayNames[i] + "·"
        let mine = albums().filter { $0.localizedTitle?.hasPrefix(dayPrefix) == true }
        let same = mine.first { ($0.localizedTitle).flatMap(decode)?.1 == wk }
        let stale = mine.first { (($0.localizedTitle).flatMap(decode)?.1 ?? "") < thisWeek }
        if let col = same ?? stale {
            if col.localizedTitle != newTitle {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest(for: col)?.title = newTitle
                }
            }
        } else if !isDefault {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: newTitle)
            }
        }
    }
}
