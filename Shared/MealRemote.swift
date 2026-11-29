import Foundation

// Claude 排的菜单：放在仓库的 menu/menu.json（公开），App 和小组件各自联网去拿。
// 阿波在 Claude 里聊（比如「这周买了桂鱼、排骨，帮我排下周」），Claude 改好 menu.json 推到 GitHub，
// App 下拉刷新、小组件下次刷新时就换成新菜单。格式见 menu/README.md。

struct RemoteDay: Codable, Equatable {
    var lunch: [String]
    var dinner: [String]
    var tip: String?
}

struct RemoteMenu: Codable, Equatable {
    var start: String?      // 从哪天（周一，yyyy-MM-dd）开始用；没写就是马上用
    var updated: String?    // 更新时间，显示用
    var by: String?         // 谁排的，比如 Claude
    var note: String?       // 这份菜单的一句说明
    var days: [RemoteDay]   // 周一到周日，7 天

    var valid: Bool { days.count == 7 }

    var startDate: Date? {
        guard let start else { return nil }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: start)
    }
}

enum MealRemote {
    private static let path = "menu/menu.json"
    /// 国内直连 GitHub 不一定通，按顺序试
    private static var urls: [URLRequest] {
        var api = URLRequest(url: URL(string: "https://api.github.com/repos/hmb269/NBAWidget/contents/\(path)?ref=main")!)
        api.setValue("application/vnd.github.raw", forHTTPHeaderField: "Accept")
        return [
            URLRequest(url: URL(string: "https://raw.githubusercontent.com/hmb269/NBAWidget/main/\(path)")!),
            api,
            URLRequest(url: URL(string: "https://cdn.jsdelivr.net/gh/hmb269/NBAWidget@main/\(path)")!),
        ]
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    private static let activeKey = "mealRemoteActive"
    private static let pendingKey = "mealRemotePending"
    private static let checkedKey = "mealRemoteChecked"

    private static func load(_ key: String) -> RemoteMenu? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(RemoteMenu.self, from: d)
    }
    private static func store(_ m: RemoteMenu?, _ key: String) {
        if let m, let d = try? JSONEncoder().encode(m) {
            UserDefaults.standard.set(d, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// 上次联网拿到菜单的时间
    static var lastChecked: Date? { UserDefaults.standard.object(forKey: checkedKey) as? Date }

    /// 某一天用哪份 Claude 菜单（下周的菜单提前推过来，到了那周才换）
    static func menu(for date: Date = Date()) -> RemoteMenu? {
        let active = load(activeKey)
        if let p = load(pendingKey), let s = p.startDate, MealPlan.weekStart(of: date) >= s { return p }
        return active
    }

    /// 已经收到、但还没到那周的菜单（比如周末推来的下周菜单）
    static var upcoming: RemoteMenu? {
        guard let p = load(pendingKey), let s = p.startDate, s > MealPlan.weekStart(of: Date()) else { return nil }
        return p
    }

    /// 联网拿最新菜单；有变化返回 true
    @discardableResult
    static func update() async -> Bool {
        var got: RemoteMenu?
        for req in urls {
            guard let r = try? await session.data(for: req),
                  (r.1 as? HTTPURLResponse)?.statusCode == 200,
                  let m = try? JSONDecoder().decode(RemoteMenu.self, from: r.0), m.valid else { continue }
            got = m
            break
        }
        guard let m = got else { return false }
        UserDefaults.standard.set(Date(), forKey: checkedKey)

        var active = load(activeKey)
        var pending = load(pendingKey)
        // 到期的待用菜单先转正
        if let p = pending, let s = p.startDate, MealPlan.weekStart(of: Date()) >= s { active = p; pending = nil }

        let before = (active, pending)
        if let s = m.startDate, s > MealPlan.weekStart(of: Date()) {
            pending = m          // 下周的，先存着
        } else {
            active = m
            if let p = pending, let ps = p.startDate, let ms = m.startDate, ps <= ms { pending = nil }
        }
        store(active, activeKey)
        store(pending, pendingKey)
        return before.0 != active || before.1 != pending
    }
}
