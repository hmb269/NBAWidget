import Foundation
import Photos
import CryptoKit
import HealthKit
import UIKit

// 家里 ESP32「阿波在家」收香山体脂秤的体重。点健康小组件刷新时，去 ESP32 领自己的那次称重写进健康 App。
// 规则（ESP32 那边定）：称的时候只有一个人在家 → 只能他领；两个人都在家 → 谁先点算谁的。
// 连接设置（地址、密码、我是谁）在 App 里填，和其它设置一样通过 App Group + 空相簿名传给小组件（加密）。

struct ScaleLink: Codable, Equatable {
    var host = "abo-presence.local"
    var ip = ""            // 测试连接时记下的 IP（小组件用它更稳）
    var pass = ""          // ESP32 管理网页密码（没设就空着）
    var me = ""            // 我在 ESP32 里的名字
    var expireMin = 10     // 称完多少分钟没人领就作废，过了再点小组件也不记

    var ready: Bool { !me.isEmpty && !(host.isEmpty && ip.isEmpty) }
    var expireSec: Int { min(max(expireMin, 1), 120) * 60 }

    init() {}
    // 旧版存的设置里没有 expireMin：缺的字段用默认值，不能整个读不出来
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? "abo-presence.local"
        ip = try c.decodeIfPresent(String.self, forKey: .ip) ?? ""
        pass = try c.decodeIfPresent(String.self, forKey: .pass) ?? ""
        me = try c.decodeIfPresent(String.self, forKey: .me) ?? ""
        expireMin = try c.decodeIfPresent(Int.self, forKey: .expireMin) ?? 10
    }
}

enum ScaleLinkStore {
    static let prefix = "阿波设置·秤·"
    private static let key = "scaleLinkSealed"
    private static let groupID = "group.com.hmb269.nbawidget"
    private static let secret = SymmetricKey(data: SHA256.hash(data: Data("阿波·体脂秤·v1".utf8)))

    private static var group: UserDefaults? {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) != nil else { return nil }
        return UserDefaults(suiteName: groupID)
    }

    static func seal(_ l: ScaleLink) -> String? {
        guard let d = try? JSONEncoder().encode(l), let box = try? AES.GCM.seal(d, using: secret).combined else { return nil }
        return box.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func open(_ s: String) -> ScaleLink? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let d = Data(base64Encoded: b), let box = try? AES.GCM.SealedBox(combined: d),
              let plain = try? AES.GCM.open(box, using: secret) else { return nil }
        return try? JSONDecoder().decode(ScaleLink.self, from: plain)
    }

    static func load() -> ScaleLink? {
        for s in [group?.string(forKey: key), UserDefaults.standard.string(forKey: key)].compactMap({ $0 }) {
            if let l = open(s) { return l }
        }
        return nil
    }

    private static func album() -> PHAssetCollection? {
        let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard st == .authorized || st == .limited else { return nil }
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format: "title BEGINSWITH %@", prefix)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: o).firstObject
    }

    /// 小组件里调用：从相簿名读最新设置
    static func refreshFromAlbum() {
        guard let t = album()?.localizedTitle, t.hasPrefix(prefix) else { return }
        let sealed = String(t.dropFirst(prefix.count))
        if open(sealed) != nil { UserDefaults.standard.set(sealed, forKey: key) }
    }

    /// App 里调用
    static func save(_ l: ScaleLink) async {
        guard let s = seal(l) else { return }
        UserDefaults.standard.set(s, forKey: key)
        group?.set(s, forKey: key)
        let st = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard st == .authorized || st == .limited else { return }
        let title = prefix + s
        if let col = album() {
            if col.localizedTitle != title {
                try? await PHPhotoLibrary.shared().performChanges { PHAssetCollectionChangeRequest(for: col)?.title = title }
            }
        } else {
            try? await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            }
        }
    }
}

// MARK: - 和 ESP32 说话

struct ScaleState: Decodable {
    struct Person: Decodable, Identifiable { var id: Int; var name: String; var home: Bool }
    struct Item: Decodable, Identifiable {
        var id: Int
        var kg: Double
        var ago: Int          // 多少秒前称的
        var t: Int            // 称的时间（ESP32 没对时为 0）
        var owner: String     // 只有他在家；空 = 谁先领算谁的
        var home: [String]
        var claimedBy: String
        var date: Date { t > 0 ? Date(timeIntervalSince1970: TimeInterval(t)) : Date().addingTimeInterval(-TimeInterval(ago)) }
    }
    var now: Int?
    var ip: String?
    var live: Double?
    var liveAgo: Int?
    var people: [Person]
    var items: [Item]
    var frames: [String]?
}

enum ScaleClient {
    struct Fail: LocalizedError { var errorDescription: String? }

    private static func request(_ l: ScaleLink, host: String, path: String, body: [String: Any]? = nil, timeout: TimeInterval) -> URLRequest? {
        guard let u = URL(string: "http://\(host)\(path)") else { return nil }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        if let body {
            r.httpMethod = "POST"
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if !l.pass.isEmpty {
            r.setValue("Basic " + Data("admin:\(l.pass)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        }
        return r
    }

    /// 先用记下的 IP，不通再用主机名
    private static func send(_ l: ScaleLink, path: String, body: [String: Any]? = nil, timeout: TimeInterval) async throws -> Data {
        var last: Error = Fail(errorDescription: "没填 ESP32 地址")
        for h in [l.ip, l.host].filter({ !$0.isEmpty }) {
            guard let req = request(l, host: h, path: path, body: body, timeout: timeout) else { continue }
            do {
                let (d, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 401 { throw Fail(errorDescription: "ESP32 密码不对") }
                if code == 404 { throw Fail(errorDescription: "ESP32 固件太旧，先在路由管家里升级到 1.7.0 以上") }
                if code == 400, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    throw Fail(errorDescription: (j["msg"] as? String) ?? "ESP32 不同意")
                }
                return d
            } catch let e as Fail { throw e } catch { last = error }
        }
        throw last
    }

    static func state(_ l: ScaleLink, timeout: TimeInterval = 4) async throws -> ScaleState {
        let d = try await send(l, path: "/api/scale", timeout: timeout)
        return try JSONDecoder().decode(ScaleState.self, from: d)
    }

    static func claim(_ l: ScaleLink, id: Int, timeout: TimeInterval = 4) async throws {
        _ = try await send(l, path: "/api/scale/claim", body: ["id": id, "who": l.me], timeout: timeout)
    }

    static func delete(_ l: ScaleLink, id: Int?) async throws {
        _ = try await send(l, path: "/api/scale/del", body: id.map { ["id": $0] } ?? ["all": true], timeout: 4)
    }

    static func release(_ l: ScaleLink, id: Int) async {
        _ = try? await send(l, path: "/api/scale/release", body: ["id": id, "who": l.me], timeout: 4)
    }
}

// MARK: - 领体重、写健康（小组件点一下 / App 里都用这个）

enum ScaleSync {
    private static let writtenKey = "scaleWrittenKeys"
    static let retryAgeSec = 30 * 60    // 已经领到手、上次没写进健康的，半小时内还补写

    private static func key(_ it: ScaleState.Item) -> String {
        "\(Int(it.date.timeIntervalSince1970 / 60))-\(Int((it.kg * 100).rounded()))"
    }
    private static var written: [String] {
        get { UserDefaults.standard.stringArray(forKey: writtenKey) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(60)), forKey: writtenKey) }
    }
    static func isWritten(_ it: ScaleState.Item) -> Bool { written.contains(key(it)) }

    /// 没人领、而且称完超过设定的分钟数：作废，谁点都不记
    static func isExpired(_ it: ScaleState.Item, _ l: ScaleLink) -> Bool {
        it.claimedBy.isEmpty && it.ago > l.expireSec
    }

    /// 这一条能不能自动领：没人领、没作废、只有我在家或者两个人都在家
    static func claimable(_ it: ScaleState.Item, _ l: ScaleLink) -> Bool {
        it.claimedBy.isEmpty && !isExpired(it, l) && (it.owner.isEmpty || it.owner == l.me)
    }

    /// 写进健康（按实际称重时间）
    static func write(_ it: ScaleState.Item) async throws {
        let type = HKQuantityType(.bodyMass)
        let s = HKQuantitySample(type: type, quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: it.kg),
                                 start: it.date, end: it.date, metadata: ["来源": "香山秤 · 阿波在家 ESP32"])
        try await HealthService.store.save(s)
        written.append(key(it))
    }

    /// 在健康里删了一次称重：ESP32 上对应的那条也删掉（同样的公斤数、前后 3 分钟内）
    static func forget(kg: Double, at date: Date) async {
        guard let l = ScaleLinkStore.load(), l.ready, let st = try? await ScaleClient.state(l, timeout: 4) else { return }
        for it in st.items where abs(it.kg - kg) < 0.005 && abs(it.date.timeIntervalSince(date)) < 180 {
            try? await ScaleClient.delete(l, id: it.id)
        }
    }

    /// 小组件点一下时调用：领走能领的，写进健康。返回写进去的条数。不会抛错，失败就算了（下次再点）
    @discardableResult
    static func run(timeout: TimeInterval = 4) async -> Int {
        ScaleLinkStore.refreshFromAlbum()
        guard let l = ScaleLinkStore.load(), l.ready, let st = try? await ScaleClient.state(l, timeout: timeout) else { return 0 }
        // 领过了但还没写进健康的（上次写失败）
        var n = 0
        for it in st.items where it.claimedBy == l.me && !isWritten(it) && it.ago <= retryAgeSec {
            if (try? await write(it)) != nil { n += 1 }
        }
        // 只领最新的那一次：同一次称重 ESP32 可能记了好几条
        if n == 0, let it = st.items.filter({ claimable($0, l) && !isWritten($0) }).min(by: { $0.ago < $1.ago }) {
            do {
                try await ScaleClient.claim(l, id: it.id, timeout: timeout)
                try await write(it)
                n += 1
            } catch {}
        }
        return n
    }
}
