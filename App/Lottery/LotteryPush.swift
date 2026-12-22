import SwiftUI
import UIKit

// 彩票中奖推送：把「彩票」里的票（拍照扫的、收藏里点「买了」的）同步到家里路由器，
// 路由器每晚开奖后自己对奖，中了就推企业微信。手机不用开着。
// 连路由器用的是「空气连接码」（路由管家 → 空气传感器 → 复制给家人的空气连接码），同一个码。

enum LotteryPush {
    private static let lastKey = "lotteryPushLastSync"
    private static var pending: Task<Void, Never>?

    static var lastSync: String? { UserDefaults.standard.string(forKey: lastKey) }
    static var connected: Bool { AirFamilyStore.current != nil }

    /// 票有变化就过 3 秒同步一次（连着改好几张只发一次）
    static func scheduleSync() {
        guard connected else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if Task.isCancelled { return }
            _ = try? await sync()
        }
    }

    static func payload() -> [[String: Any]] {
        let cutoff = Date().addingTimeInterval(-120 * 86400)
        return LotteryTickets.load().filter { $0.savedAt > cutoff }.map { t in
            [
                "id": t.id, "game": t.game.rawValue, "from": t.issueFrom, "to": t.issueTo,
                "multiple": t.multiple, "added": t.added, "saved": t.savedAt.timeIntervalSince1970,
                "fav": t.fromFavorite == true,
                "bets": t.bets.map { b -> [String: Any] in
                    var d: [String: Any] = ["f": b.front, "b": b.back, "m": b.multiple, "a": b.added || t.added]
                    if let p = b.pick { d["p"] = p }
                    return d
                },
            ]
        }
    }

    @discardableResult
    static func sync() async throws -> Int {
        guard let f = AirFamilyStore.current else { throw AirOneShot.Failure(msg: "还没粘贴连接码") }
        let raw = try await AirOneShot.call("lottery.sync", ["tickets": payload()], f, timeout: 15)
        let obj = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
        let fmt = DateFormatter(); fmt.dateFormat = "M月d日 HH:mm"
        UserDefaults.standard.set(fmt.string(from: Date()), forKey: lastKey)
        return obj?["count"] as? Int ?? 0
    }

    static func status() async throws -> [String: Any] {
        guard let f = AirFamilyStore.current else { throw AirOneShot.Failure(msg: "还没粘贴连接码") }
        let raw = try await AirOneShot.call("lottery.status", [:], f, timeout: 12)
        return (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
    }

    static func test() async throws {
        guard let f = AirFamilyStore.current else { throw AirOneShot.Failure(msg: "还没粘贴连接码") }
        _ = try await AirOneShot.call("lottery.test", [:], f, timeout: 15)
    }
}

/// 设置页：彩票中奖推送
struct LotteryPushCard: View {
    @State private var conn = AirFamilyStore.current
    @State private var message: String?
    @State private var busy = false
    @State private var info: String?

    var body: some View {
        CardSection(footer: message ?? "「彩票」里的票（拍照扫的、收藏里点「买了」的）会自动同步到家里路由器。每晚开奖后路由器自己对奖，中了就推到企业微信「我的」，手机不用开着。连接码在「路由管家 → 空气传感器 → 复制给家人的空气连接码」，复制后点下面「粘贴连接码」。") {
            CardTitle("彩票中奖推送（企业微信）")
            RowDivider()
            HStack {
                Text("状态")
                Spacer()
                Text(conn == nil ? "还没粘贴连接码" : (info ?? (LotteryPush.lastSync.map { "已同步 · \($0)" } ?? "已连接")))
                    .foregroundStyle(conn == nil ? .orange : .green)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.vertical, 10)

            RowDivider()
            Button { Task { await paste() } } label: {
                Label(conn == nil ? "粘贴连接码" : "重新粘贴连接码", systemImage: "doc.on.clipboard")
            }
            .disabled(busy)
            .padding(.vertical, 10)

            if conn != nil {
                RowDivider()
                Button { Task { await syncNow() } } label: {
                    HStack {
                        Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(busy)
                .padding(.vertical, 10)

                RowDivider()
                Button { Task { await test() } } label: {
                    Label("发一条测试推送", systemImage: "paperplane")
                }
                .disabled(busy)
                .padding(.vertical, 10)
            }
        }
        .task { if conn != nil { await refreshInfo() } }
    }

    private func paste() async {
        guard let s = UIPasteboard.general.string, let f = AirFamily.parse(s) else {
            message = "剪贴板里没找到连接码（RKAIR: 开头的一长串）。先在路由管家里复制，再点这里。"
            return
        }
        busy = true
        defer { busy = false }
        _ = await AirFamilyStore.save(f)
        conn = f
        await syncNow()
    }

    private func syncNow() async {
        busy = true
        defer { busy = false }
        do {
            let n = try await LotteryPush.sync()
            message = "同步好了：路由器上现在有 \(n) 张票。开奖后中了会推送。"
            await refreshInfo()
        } catch {
            message = explain(error)
        }
    }

    private func test() async {
        busy = true
        defer { busy = false }
        do {
            try await LotteryPush.test()
            message = "发了，看一下企业微信有没有收到。"
        } catch {
            message = explain(error)
        }
    }

    private func refreshInfo() async {
        if let st = try? await LotteryPush.status() {
            let n = st["count"] as? Int ?? 0
            let ch = st["channel"] as? String
            info = "路由器上 \(n) 张票" + (ch.map { " · 推到\($0)" } ?? "")
        }
    }

    private func explain(_ e: Error) -> String {
        let m = e.localizedDescription
        if m.contains("只能看空气") || m.contains("不认识") || m.contains("token") {
            return "路由器端要更新：在路由管家里打开一次，会自动更新路由器端（或者点「路由器端更新」）。"
        }
        return "没成功：\(m)"
    }
}
