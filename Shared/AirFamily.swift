import CryptoKit
import Foundation
import Photos
import UIKit

// MARK: - 「空气连接码」：路由管家里复制出来（RKAIR:...），粘贴到阿波精简版，小组件就能看家里的大金空气传感器。
// 连接码里是外网 MQTT（EMQX）的地址和账号 + 看板密钥；路由器只允许它读空气，别的都做不了。

struct AirFamily: Codable, Equatable {
    var h: String          // EMQX 地址
    var p: String          // 端口
    var u: String          // 用户名
    var w: String          // 密码
    var k: String          // 看板密钥

    /// 从一段文字里找出 RKAIR:xxxx 解析（前后有别的字也行，比如微信里转发过来的）
    static func parse(_ raw: String) -> AirFamily? {
        guard let r = raw.range(of: "RKAIR:") else { return nil }
        let rest = raw[r.upperBound...]
        var b = String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "/" || $0 == "=" || $0 == "-" || $0 == "_" })
        b = b.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let d = Data(base64Encoded: b),
              let f = try? JSONDecoder().decode(AirFamily.self, from: d),
              !f.h.isEmpty, !f.k.isEmpty else { return nil }
        return f
    }
}

/// App 和小组件之间传连接码。全能签重签后哪条通道能用说不准，所以几条一起写：
/// App Group → 命名剪贴板 → 相册里一个空相簿的名字（和喝水、菜谱小组件同一个办法）。都加密，不是明文。
enum AirFamilyStore {
    static let prefix = "阿波设置·空气·"
    private static let key = "airFamilySealed"
    private static let groupID = "group.com.hmb269.nbawidget"
    private static let board = UIPasteboard.Name("com.hmb269.abo.airfamily")
    private static let pbType = "com.hmb269.abo.airfamily"
    private static let secret = SymmetricKey(data: SHA256.hash(data: Data("阿波·空气连接码·v1".utf8)))

    private static var groupDefaults: UserDefaults? {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) != nil else { return nil }
        return UserDefaults(suiteName: groupID)
    }

    // MARK: 加密成一串字

    static func seal(_ f: AirFamily) -> String? {
        guard let d = try? JSONEncoder().encode(f),
              let box = try? AES.GCM.seal(d, using: secret).combined else { return nil }
        // 相簿名里不要 / 和 +，换成 URL 安全的写法
        return box.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func open(_ s: String) -> AirFamily? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let d = Data(base64Encoded: b),
              let box = try? AES.GCM.SealedBox(combined: d),
              let plain = try? AES.GCM.open(box, using: secret) else { return nil }
        return try? JSONDecoder().decode(AirFamily.self, from: plain)
    }

    // MARK: 读

    /// App 里用：自己存的那份
    static var current: AirFamily? {
        UserDefaults.standard.string(forKey: key).flatMap(open)
    }

    /// 小组件里用：几条通道挨个试，读到了顺便存一份，下次通道不通也能用
    static func loadForWidget() -> AirFamily? {
        var sealed: String?
        if let s = groupDefaults?.string(forKey: key) { sealed = s }
        if sealed == nil, let s = UIPasteboard(name: board, create: false)?.value(forPasteboardType: pbType) as? String { sealed = s }
        if sealed == nil, let t = album()?.localizedTitle, t.hasPrefix(prefix) { sealed = String(t.dropFirst(prefix.count)) }
        if let s = sealed, let f = open(s) {
            UserDefaults.standard.set(s, forKey: key)
            return f
        }
        // 相簿被删 = 清除了；其他通道也读不到时，用上次缓存的
        return UserDefaults.standard.string(forKey: key).flatMap(open)
    }

    // MARK: 写

    /// 保存（nil = 清除）。返回给用户看的说明
    @discardableResult
    static func save(_ f: AirFamily?) async -> String {
        guard let f, let s = seal(f) else {
            UserDefaults.standard.removeObject(forKey: key)
            groupDefaults?.removeObject(forKey: key)
            UIPasteboard.remove(withName: board)
            if let col = album() {
                try? await PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest.deleteAssetCollections([col] as NSArray)
                }
            }
            return "已清除"
        }
        UserDefaults.standard.set(s, forKey: key)
        groupDefaults?.set(s, forKey: key)
        UIPasteboard(name: board, create: true)?.setValue(s, forPasteboardType: pbType)

        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return "已保存。没有相册权限的话小组件可能读不到，请在 设置 → 隐私 → 照片 里允许"
        }
        let title = prefix + s
        do {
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
        } catch {
            return "已保存，但写相簿失败：\(error.localizedDescription)"
        }
        return "已保存"
    }

    private static func album() -> PHAssetCollection? {
        let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard st == .authorized || st == .limited else { return nil }
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "title BEGINSWITH %@", prefix)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: opts).firstObject
    }
}

/// 连一次 EMQX，向路由器要空气数据，拿到就断开（和路由管家小组件同一个办法）
enum AirOneShot {
    static let requestTopic = "home/app/req"

    struct Failure: LocalizedError {
        let msg: String
        var errorDescription: String? { msg }
    }

    static func status(_ f: AirFamily, hist: Int = 0, timeout: Double = 12) async throws -> AirStatus {
        let raw = try await call("air.status", ["hist": hist], f, timeout: timeout)
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        return try dec.decode(AirStatus.self, from: raw)
    }

    static func call(_ action: String, _ data: [String: Any], _ f: AirFamily, timeout: Double) async throws -> Data {
        let clientID = "abo-air-" + UUID().uuidString.prefix(8).lowercased()
        let cbQueue = DispatchQueue(label: "abo.air.oneshot")
        let reply = "home/app/resp/\(clientID)"
        let reqID = String(UUID().uuidString.prefix(8)).lowercased()
        let c = MQTTClient(host: f.h.trimmingCharacters(in: .whitespaces),
                           port: UInt16(f.p.trimmingCharacters(in: .whitespaces)) ?? 8883,
                           clientID: clientID, username: f.u, password: f.w,
                           callbackQueue: cbQueue)
        let payload = try JSONSerialization.data(withJSONObject: [
            "id": reqID, "token": "air:" + f.k, "action": action, "data": data, "reply": reply,
        ] as [String: Any])

        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            let box = OnceBox(cont)
            c.onEvent = { ev in
                switch ev {
                case .connected:
                    c.subscribe(reply)
                    cbQueue.asyncAfter(deadline: .now() + 0.4) { c.publish(requestTopic, payload) }
                case .disconnected(let m):
                    box.fail(m ?? "连接断开")
                case .message(let topic, let body):
                    guard topic == reply,
                          let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                          (obj["id"] as? String) == reqID else { return }
                    if (obj["ok"] as? Bool) == true {
                        let d = (try? JSONSerialization.data(withJSONObject: obj["data"] ?? [String: Any]())) ?? Data("{}".utf8)
                        box.succeed(d)
                    } else {
                        box.fail(obj["msg"] as? String ?? "路由器返回失败")
                    }
                    c.onEvent = nil
                    c.disconnect()
                }
            }
            c.connect()
            cbQueue.asyncAfter(deadline: .now() + timeout) {
                box.fail("路由器没有回应")
                c.onEvent = nil
                c.disconnect()
            }
        }
    }

    /// 回调可能来好几次（成功后又断开、又超时），只认第一次
    private final class OnceBox: @unchecked Sendable {
        private var cont: CheckedContinuation<Data, Error>?
        private let lock = NSLock()
        init(_ c: CheckedContinuation<Data, Error>) { cont = c }
        func succeed(_ d: Data) { take()?.resume(returning: d) }
        func fail(_ m: String) { take()?.resume(throwing: Failure(msg: m)) }
        private func take() -> CheckedContinuation<Data, Error>? {
            lock.lock(); defer { lock.unlock() }
            let c = cont; cont = nil; return c
        }
    }
}
