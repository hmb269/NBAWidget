import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Cloudflare 免费额度用量小组件（全能版）

/// 编辑小组件：可以直接粘贴网页里复制的地址（不填就用 App 设置里保存的）
struct CFUsageConfigIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Cloudflare 用量"
    static var description = IntentDescription("粘贴 Cloudflare 用量网页里「复制小组件地址」复制的地址。不填就用 App 设置里保存的。")

    @Parameter(title: "小组件地址")
    var url: String?

    init() {}
}

/// 点小组件：马上重新拉一次（让网页跳过 5 分钟缓存）
struct CFUsageRefreshIntent: AppIntent {
    static var title: LocalizedStringResource = "刷新 Cloudflare 用量"
    static var isDiscoverable: Bool = false

    @Parameter(title: "地址") var url: String

    init() {}
    init(url: String) { self.url = url }

    func perform() async throws -> some IntentResult {
        if !url.isEmpty, let d = try? await CFUsageStore.fetch(url, fresh: true) {
            CFUsageCache.put(d)
        }
        return .result()
    }
}

enum CFUsageCache {
    private static let key = "cfusage_cache"
    private static let atKey = "cfusage_cache_at"

    static func put(_ d: CFUsageData) {
        if let data = try? JSONEncoder().encode(d) {
            UserDefaults.standard.set(data, forKey: key)
            UserDefaults.standard.set(Date(), forKey: atKey)
        }
    }

    static func get() -> (CFUsageData, Date)? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let d = try? JSONDecoder().decode(CFUsageData.self, from: data),
              let at = UserDefaults.standard.object(forKey: atKey) as? Date else { return nil }
        return (d, at)
    }
}

struct CFUsageEntry: TimelineEntry {
    let date: Date
    let data: CFUsageData?
    let url: String
    let note: String?
    let stale: Bool
}

struct CFUsageProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CFUsageEntry {
        CFUsageEntry(date: Date(), data: CFUsageSample.data, url: "", note: nil, stale: false)
    }

    func snapshot(for configuration: CFUsageConfigIntent, in context: Context) async -> CFUsageEntry {
        if context.isPreview && CFUsageStore.urlForWidget(configuration.url) == nil {
            return placeholder(in: context)
        }
        return await load(configuration)
    }

    func timeline(for configuration: CFUsageConfigIntent, in context: Context) async -> Timeline<CFUsageEntry> {
        let e = await load(configuration)
        let mins = Double(max(15, RefreshSettings.current.health))
        var next = Date().addingTimeInterval(max(30, mins) * 60)
        // 北京时间 8 点额度清零，清零后马上刷新一次
        if let r = e.data?.resetDate, r > Date(), r < next { next = r.addingTimeInterval(120) }
        return Timeline(entries: [e], policy: .after(next))
    }

    private func load(_ c: CFUsageConfigIntent) async -> CFUsageEntry {
        guard let url = CFUsageStore.urlForWidget(c.url) else {
            return CFUsageEntry(date: Date(), data: nil, url: "", note: "长按 → 编辑小组件，粘贴网页里复制的小组件地址", stale: false)
        }
        // 刚点过刷新（1 分钟内）就直接用
        if let c = CFUsageCache.get(), Date().timeIntervalSince(c.1) < 60 {
            return CFUsageEntry(date: Date(), data: c.0, url: url, note: nil, stale: false)
        }
        do {
            let d = try await CFUsageStore.fetch(url)
            CFUsageCache.put(d)
            return CFUsageEntry(date: Date(), data: d, url: url, note: nil, stale: false)
        } catch {
            let m = error.localizedDescription
            if let c = CFUsageCache.get() {
                return CFUsageEntry(date: Date(), data: c.0, url: url, note: "连不上：" + String(m.prefix(14)), stale: true)
            }
            return CFUsageEntry(date: Date(), data: nil, url: url, note: m, stale: false)
        }
    }

}

enum CFUsageSample {
    static let data = CFUsageData(
        v: "1.0", at: ISO8601DateFormatter().string(from: Date()), reset: nil, worst: nil,
        accounts: [CFAccount(name: "主号", ok: true, err: nil, items: [
            CFItem(id: "wreq", label: "Worker 请求", used: 23500, limit: 100000, proj: 41000, pct: 0.235, ppct: 0.41, level: "ok", period: "day", unit: ""),
            CFItem(id: "kvr", label: "KV 读", used: 3200, limit: 100000, proj: 6000, pct: 0.032, ppct: 0.06, level: "ok", period: "day", unit: ""),
            CFItem(id: "kvw", label: "KV 写", used: 210, limit: 1000, proj: 420, pct: 0.21, ppct: 0.42, level: "ok", period: "day", unit: ""),
        ], days: [52000, 48000, 61000, 39000, 44000, 57000, 23500])])
}

struct CFUsageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "AboCFUsage", intent: CFUsageConfigIntent.self, provider: CFUsageProvider()) { e in
            CFUsageWidgetView(e: e).widgetTheme()
        }
        .configurationDisplayName("Cloudflare 用量")
        .description("Worker、KV 等今天用了多少，会不会超免费额度。点一下刷新")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

// MARK: - 外观

struct CFUsageWidgetView: View {
    let e: CFUsageEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let d = e.data {
                switch family {
                case .systemSmall: small(d)
                case .systemLarge: large(d)
                default: medium(d)
                }
            } else {
                empty
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            Button(intent: CFUsageRefreshIntent(url: e.url)) { Color.clear.contentShape(Rectangle()) }
                .buttonStyle(.plain)
        )
        .containerBackground(widgetBackground, for: .widget)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            header(nil)
            Spacer(minLength: 0)
            Text(e.note ?? "还没设置")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(4)
            Spacer(minLength: 0)
        }
    }

    private func header(_ d: CFUsageData?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "cloud.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(red: 0.96, green: 0.51, blue: 0.12))
            Text(family == .systemSmall ? "CF 用量" : "Cloudflare 用量")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 2)
            if let d {
                Text(d.overall.text)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(d.overall.color)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(d.overall.color.opacity(0.15)))
                    .lineLimit(1)
            }
        }
    }

    private func footer(_ d: CFUsageData) -> some View {
        HStack(spacing: 4) {
            if let n = e.note {
                Text(n).foregroundStyle(CFLevel.risk.color)
            } else {
                Text("8 点清零")
            }
            Spacer(minLength: 2)
            if let t = d.updated {
                Text(t, format: .dateTime.hour().minute())
                Text("更新")
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func errorRows(_ d: CFUsageData) -> some View {
        ForEach(d.accounts.filter { !$0.ok }) { a in
            Text("\(a.name)：\(a.err ?? "读不到")")
                .font(.system(size: 10))
                .foregroundStyle(CFLevel.over.color)
                .lineLimit(2)
        }
    }

    // 小号：最要紧的 3 项
    private func small(_ d: CFUsageData) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            header(d)
            Spacer(minLength: 0)
            ForEach(Array(d.ranked.prefix(3))) { r in
                row(r, compact: true)
            }
            if d.ranked.isEmpty { errorRows(d) }
            Spacer(minLength: 0)
            footer(d)
        }
    }

    // 中号：左边一个大圆环（最要紧那项），右边 4 行
    private func medium(_ d: CFUsageData) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header(d)
            HStack(alignment: .center, spacing: 12) {
                if let top = d.ranked.first { ring(top) }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(d.ranked.dropFirst().prefix(3))) { r in
                        row(r, compact: true)
                    }
                    if d.ranked.isEmpty { errorRows(d) }
                }
            }
            .frame(maxHeight: .infinity)
            footer(d)
        }
    }

    // 大号：所有项 + 最近 7 天 Worker 请求
    private func large(_ d: CFUsageData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(d)
            ForEach(Array(d.ranked.prefix(7))) { r in
                row(r, compact: false)
            }
            errorRows(d)
            Spacer(minLength: 0)
            if let a = d.accounts.first(where: { $0.ok && ($0.days?.count ?? 0) > 0 }), let days = a.days {
                week(days, name: d.accounts.count > 1 ? a.name : nil)
            }
            footer(d)
        }
    }

    private func ring(_ r: CFRankedItem) -> some View {
        let it = r.item
        return ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: 8)
            Circle()
                .trim(from: 0, to: min(1, it.ppct))
                .stroke(it.lv.color.opacity(0.3), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle()
                .trim(from: 0, to: min(1, max(it.pct, it.used > 0 ? 0.01 : 0)))
                .stroke(it.lv.color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(CFFormat.pct(it.pct))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6)
                Text(r.title)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("预计 " + CFFormat.pct(it.ppct))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(it.lv.color)
                    .lineLimit(1)
            }
            .padding(10)
        }
        .frame(width: 92, height: 92)
    }

    private func row(_ r: CFRankedItem, compact: Bool) -> some View {
        let it = r.item
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(r.title)
                    .font(.system(size: compact ? 11 : 12, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                if compact {
                    Text(CFFormat.pct(it.pct))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(it.lv == .ok ? Color.primary : it.lv.color)
                } else {
                    Text("\(it.periodText) \(it.usedText) / \(it.limitText)")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(CFFormat.pct(it.pct))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(it.lv == .ok ? Color.primary : it.lv.color)
                }
            }
            bar(it)
            if !compact && it.period != "total" {
                Text("预计\(it.period == "month" ? "本月" : "今天") \(it.projText)（\(CFFormat.pct(it.ppct))）· \(it.lv.text)")
                    .font(.system(size: 10))
                    .foregroundStyle(it.lv == .ok ? Color.secondary : it.lv.color)
                    .lineLimit(1)
            }
        }
    }

    private func bar(_ it: CFItem) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(it.lv.color.opacity(0.3)).frame(width: g.size.width * min(1, it.ppct))
                Capsule().fill(it.lv.color).frame(width: max(it.used > 0 ? 3 : 0, g.size.width * min(1, it.pct)))
            }
        }
        .frame(height: 5)
    }

    private func week(_ days: [Double], name: String?) -> some View {
        let mx = max(100000, days.max() ?? 0)
        return VStack(alignment: .leading, spacing: 3) {
            Text("最近 7 天 Worker 请求" + (name.map { "（\($0)）" } ?? ""))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            GeometryReader { g in
                ZStack(alignment: .bottomLeading) {
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(days.indices, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(i == days.count - 1 ? Color(red: 0.96, green: 0.51, blue: 0.12) : Color.blue.opacity(0.7))
                                .frame(height: max(2, g.size.height * days[i] / mx))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    Rectangle()
                        .fill(CFLevel.over.color.opacity(0.7))
                        .frame(height: 1)
                        .offset(y: -g.size.height * 100000 / mx)
                }
            }
            .frame(height: 34)
        }
    }
}
