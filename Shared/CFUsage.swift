import SwiftUI
import UIKit
import Photos

// MARK: - Cloudflare 免费额度用量（数据来自阿波自己部署的 cfyl Worker：/api/usage?w=1&k=密码）

struct CFUsageData: Codable {
    var v: String?
    var at: String
    var reset: String?
    var worst: CFWorst?
    var accounts: [CFAccount]

    var updated: Date? { CFUsageData.parse(at) }
    var resetDate: Date? { reset.flatMap(CFUsageData.parse) }

    static func parse(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    /// 所有账号的所有项，按严重程度排（最要紧的在前）
    var ranked: [CFRankedItem] {
        let multi = accounts.count > 1
        var out: [CFRankedItem] = []
        for a in accounts where a.ok {
            for it in a.items ?? [] {
                out.append(CFRankedItem(account: a.name, showAccount: multi, item: it))
            }
        }
        return out.sorted { $0.item.score > $1.item.score }
    }

    var overall: CFLevel {
        if accounts.contains(where: { !$0.ok }) && ranked.isEmpty { return .over }
        return ranked.first.map { $0.item.lv } ?? .ok
    }
}

struct CFWorst: Codable {
    var level: String
    var label: String
    var pct: Double
    var ppct: Double
    var account: String
}

struct CFAccount: Codable, Identifiable {
    var name: String
    var ok: Bool
    var err: String?
    var items: [CFItem]?
    var days: [Double]?
    var id: String { name }
}

struct CFItem: Codable, Identifiable {
    var id: String
    var label: String
    var used: Double
    var limit: Double
    var proj: Double
    var pct: Double
    var ppct: Double
    var level: String
    var period: String
    var unit: String?

    var lv: CFLevel { CFLevel(rawValue: level) ?? .ok }
    var score: Double { Double(lv.rank) * 10 + max(pct, ppct) }
    var isBytes: Bool { unit == "B" }

    var periodText: String { period == "month" ? "本月" : period == "total" ? "总共" : "今天" }
    var usedText: String { CFFormat.num(used, bytes: isBytes) }
    var limitText: String { CFFormat.num(limit, bytes: isBytes) }
    var projText: String { CFFormat.num(proj, bytes: isBytes) }
}

struct CFRankedItem: Identifiable {
    let account: String
    let showAccount: Bool
    let item: CFItem
    var id: String { account + "/" + item.id }
    var title: String { showAccount ? "\(account)·\(item.label)" : item.label }
}

enum CFLevel: String {
    case ok, warn, risk, over

    var rank: Int {
        switch self { case .ok: return 0; case .warn: return 1; case .risk: return 2; case .over: return 3 }
    }

    var text: String {
        switch self { case .ok: return "安全"; case .warn: return "注意"; case .risk: return "可能会超"; case .over: return "已超" }
    }

    var color: Color {
        switch self {
        case .ok: return Color(red: 0.20, green: 0.78, blue: 0.48)
        case .warn: return Color(red: 0.96, green: 0.73, blue: 0.25)
        case .risk: return Color(red: 1.0, green: 0.54, blue: 0.24)
        case .over: return Color(red: 1.0, green: 0.36, blue: 0.36)
        }
    }
}

enum CFFormat {
    static func num(_ n: Double, bytes: Bool = false) -> String {
        if bytes {
            var v = n
            var i = 0
            let u = ["B", "KB", "MB", "GB"]
            while v >= 1000 && i < 3 { v /= 1000; i += 1 }
            return (i == 0 ? String(Int(v)) : trim(String(format: v < 10 ? "%.2f" : "%.1f", v))) + u[i]
        }
        if n >= 1e8 { return trim(String(format: "%.2f", n / 1e8)) + "亿" }
        if n >= 1e4 { return trim(String(format: n >= 1e5 ? "%.1f" : "%.2f", n / 1e4)) + "万" }
        return String(Int(n.rounded()))
    }

    static func pct(_ x: Double) -> String {
        let p = x * 100
        if p > 0 && p < 1 { return String(format: "%.1f%%", p) }
        return "\(Int(p.rounded()))%"
    }

    private static func trim(_ s: String) -> String {
        guard s.contains(".") else { return s }
        var t = s
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t
    }
}

/// 小组件地址：App 设置页保存，小组件读取。
/// 重签后 App Group 不一定能用，所以同时写进相册里一个空相簿的名字（「阿波设置·CF·地址」，和其它小组件设置一样）
/// 和「命名剪贴板」，小组件读到后自己缓存一份。
/// 小组件也可以在「编辑小组件」里直接粘贴地址，那个优先。
enum CFUsageStore {
    private static let key = "cfusage_url"
    private static let board = UIPasteboard.Name("com.hmb269.nbawidget.cfusage")
    private static let groupID = "group.com.hmb269.nbawidget"
    private static var group: UserDefaults? { UserDefaults(suiteName: groupID) }

    static var savedURL: String {
        UserDefaults.standard.string(forKey: key) ?? ""
    }

    static let albumPrefix = "阿波设置·CF·"

    private static func album() -> PHAssetCollection? {
        let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard st == .authorized || st == .limited else { return nil }
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "title BEGINSWITH %@", albumPrefix)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: opts).firstObject
    }

    /// 保存（空 = 清除）。返回给用户看的说明
    @discardableResult
    static func save(_ raw: String) async -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(s, forKey: key)
        group?.set(s, forKey: key)
        UIPasteboard(name: board, create: true)?.string = s.isEmpty ? "none" : s
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return "已保存。没有相册权限的话小组件可能读不到，可以在小组件「编辑小组件」里直接粘贴地址"
        }
        do {
            if s.isEmpty {
                if let col = album() {
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetCollectionChangeRequest.deleteAssetCollections([col] as NSArray)
                    }
                }
                return "已清除"
            }
            let title = albumPrefix + s
            if let col = album() {
                if col.localizedTitle != title {
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetCollectionChangeRequest(for: col)?.title = title
                    }
                }
            } else {
                try await PHPhotoLibrary.shared().performChanges {
                    _ = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                }
            }
            return "已保存，小组件一会儿就会更新"
        } catch {
            return "已保存，但写相簿失败（\(error.localizedDescription)），可以在「编辑小组件」里直接粘贴地址"
        }
    }

    static func urlForWidget(_ fromIntent: String?) -> String? {
        if let s = fromIntent?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
        var s: String?
        if let g = group?.string(forKey: key), !g.isEmpty { s = g }
        if s == nil, let t = album()?.localizedTitle, t.hasPrefix(albumPrefix) { s = String(t.dropFirst(albumPrefix.count)) }
        if s == nil, let b = UIPasteboard(name: board, create: false)?.string { s = b == "none" ? "" : b }
        if let s {
            UserDefaults.standard.set(s, forKey: key)
            return s.isEmpty ? nil : s
        }
        let c = UserDefaults.standard.string(forKey: key) ?? ""
        return c.isEmpty ? nil : c
    }

    enum LoadError: LocalizedError {
        case badURL, server(String), http(Int)
        var errorDescription: String? {
            switch self {
            case .badURL: return "地址不对，请从网页里点「复制小组件地址」"
            case .server(let m): return m
            case .http(let c): return "网页返回 \(c)"
            }
        }
    }

    /// 拉数据。地址里没写 w=1 也会补上
    static func fetch(_ raw: String, fresh: Bool = false) async throws -> CFUsageData {
        guard var comps = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              comps.scheme?.hasPrefix("http") == true, comps.host != nil else { throw LoadError.badURL }
        if comps.path.isEmpty || comps.path == "/" { comps.path = "/api/usage" }
        var q = comps.queryItems ?? []
        if !q.contains(where: { $0.name == "w" }) { q.append(URLQueryItem(name: "w", value: "1")) }
        if fresh { q.append(URLQueryItem(name: "fresh", value: "1")) }
        comps.queryItems = q
        guard let url = comps.url else { throw LoadError.badURL }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("application/json", forHTTPHeaderField: "accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if let e = try? JSONDecoder().decode([String: String].self, from: data), let m = e["error"] {
            throw LoadError.server(m)
        }
        guard code == 200 else { throw LoadError.http(code) }
        return try JSONDecoder().decode(CFUsageData.self, from: data)
    }
}
