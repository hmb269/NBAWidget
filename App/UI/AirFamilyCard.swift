import SwiftUI
import UIKit
import WidgetKit

/// 设置页：粘贴「空气连接码」，给空气小组件用
struct AirFamilyCard: View {
    @State private var conn = AirFamilyStore.current
    @State private var message: String?
    @State private var busy = false
    @State private var reading: AirNow?

    var body: some View {
        CardSection(footer: message ?? "在阿波的「路由管家 → 空气传感器」里点「复制给家人的空气连接码」，发过来后复制，再点上面的「粘贴连接码」。这个码只能看空气，在外面也能看。") {
            CardTitle("空气小组件（家里的大金传感器）")
            RowDivider()
            HStack {
                Text("状态")
                Spacer()
                Text(conn == nil ? "还没粘贴连接码" : "已设置").foregroundStyle(conn == nil ? .orange : .green)
            }
            .padding(.vertical, 10)

            if let n = reading {
                RowDivider()
                HStack(spacing: 14) {
                    reads("CO₂", n.co2.map { "\(Int($0))" })
                    reads("PM2.5", n.pm25.map { "\(Int($0))" })
                    reads("温度", n.temp.map { String(format: "%.1f°", $0) })
                    reads("湿度", n.hum.map { "\(Int($0))%" })
                }
                .padding(.vertical, 10)
            }

            RowDivider()
            Button {
                Task { await paste() }
            } label: {
                Label("粘贴连接码", systemImage: "doc.on.clipboard")
            }
            .disabled(busy)
            .padding(.vertical, 10)

            if conn != nil {
                RowDivider()
                Button {
                    Task { await test() }
                } label: {
                    HStack {
                        Label("试一下，读一次空气", systemImage: "aqi.medium")
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(busy)
                .padding(.vertical, 10)

                RowDivider()
                Button(role: .destructive) {
                    Task {
                        message = await AirFamilyStore.save(nil)
                        conn = nil
                        reading = nil
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                } label: {
                    Label("清除连接码", systemImage: "trash")
                }
                .padding(.vertical, 10)
            }
        }
    }

    private func reads(_ t: String, _ v: String?) -> some View {
        VStack(spacing: 2) {
            Text(v ?? "--").font(.headline.monospacedDigit())
            Text(t).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func paste() async {
        guard let s = UIPasteboard.general.string, let f = AirFamily.parse(s) else {
            message = "剪贴板里没找到连接码（应该是 RKAIR: 开头的一长串）。先把阿波发来的整段复制一下再点。"
            return
        }
        busy = true
        defer { busy = false }
        message = await AirFamilyStore.save(f)
        conn = f
        WidgetCenter.shared.reloadAllTimelines()
        await test()
    }

    private func test() async {
        guard let f = conn else { return }
        busy = true
        defer { busy = false }
        do {
            let st = try await AirOneShot.status(f, timeout: 12)
            reading = st.now
            message = st.now == nil ? "连上了，但路由器还没读到空气传感器" : "连上了 ✓ 小组件过一会儿会自己更新，也可以点一下小组件刷新"
        } catch {
            let m = error.localizedDescription
            message = m.contains("token") || m.contains("不认识")
                ? "路由器端还没更新，让阿波在路由管家里点一下「路由器端更新」"
                : "没连上：\(m)"
        }
    }
}
