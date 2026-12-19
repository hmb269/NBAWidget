import SwiftUI
import CoreBluetooth
import HealthKit
import WidgetKit

// 称体重：香山体脂秤（IF_B7）只往外广播，不用配对。
// 打开这个页面站上秤，数字稳定 2 秒就自动记到健康 App 的体重里。
// 体重在厂商数据（含公司 ID 0x0100 的两字节）的第 12–13 字节，大端 ÷100，比如 11 26 = 43.90 kg

final class ScaleScanner: NSObject, ObservableObject, CBCentralManagerDelegate {
    enum Phase: Equatable { case bluetoothOff, unauthorized, searching, ready, measuring, locked }

    @Published var phase: Phase = .searching
    @Published var live: Double?
    @Published var progress: Double = 0          // 稳定进度 0~1
    var onLocked: ((Double) -> Void)?

    static let stableSeconds = 2.0

    private var cm: CBCentralManager?
    private var scaleID: UUID?
    private var baseline: Double?                 // 刚打开时秤上还显示着的上一次读数
    private var sawChange = false
    private var stableValue: Double?
    private var stableSince: Date?
    private var lockedValue: Double?
    private var lastPacket = Date.distantPast
    private var timer: Timer?

    func start() {
        if cm == nil { cm = CBCentralManager(delegate: self, queue: nil) } else { scan() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
    }

    func stop() {
        cm?.stopScan()
        timer?.invalidate(); timer = nil
    }

    /// 撤销 / 手动记录后：等下一次称重
    func resetForNext() {
        lockedValue = nil
        stableValue = nil; stableSince = nil
        progress = 0
        if phase == .locked { phase = .ready }
    }

    /// 手动把当前读数当成结果（比如打开页面时已经站在秤上了）
    func lockNow() {
        guard let w = live, w >= 5 else { return }
        lock(w)
    }

    private func scan() {
        guard let cm, cm.state == .poweredOn else { return }
        cm.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: phase = .searching; scan()
        case .unauthorized: phase = .unauthorized
        default: phase = .bluetoothOff
        }
    }

    static func weight(_ adv: [String: Any], name: String?) -> Double? {
        guard let d = adv[CBAdvertisementDataManufacturerDataKey] as? Data, d.count >= 14 else { return nil }
        let b = [UInt8](d)
        guard b[0] == 0x00, b[1] == 0x01 else { return nil }
        let isScale = (name ?? "").uppercased().contains("IF_B7") || (b[2] == 0x02 && b[3] == 0x03)
        guard isScale else { return nil }
        let raw = Int(b[12]) << 8 | Int(b[13])
        let kg = Double(raw) / 100
        return kg <= 250 ? kg : nil
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData adv: [String: Any], rssi: NSNumber) {
        let name = (adv[CBAdvertisementDataLocalNameKey] as? String) ?? p.name
        guard let w = Self.weight(adv, name: name) else { return }
        if let id = scaleID, id != p.identifier { return }
        scaleID = p.identifier
        lastPacket = Date()
        handle(w)
    }

    private func handle(_ w: Double) {
        live = w
        if baseline == nil {
            baseline = w
            phase = .ready
            if w < 5 { sawChange = true }
            return
        }
        if let b = baseline, abs(w - b) >= 0.05 { sawChange = true }

        // 秤上没人
        if w < 5 {
            sawChange = true
            stableValue = nil; stableSince = nil; progress = 0
            lockedValue = nil
            phase = .ready
            return
        }
        // 已经记过这次了：数字明显变了（换人 / 重新站）才开始新的一次
        if let l = lockedValue {
            if abs(w - l) < 0.2 { return }
            lockedValue = nil
        }
        guard sawChange else { phase = .ready; return }   // 秤上还亮着上一次的读数，等真正站上去
        phase = .measuring
        if let s = stableValue, abs(w - s) < 0.05 {
            // 继续稳定
        } else {
            stableValue = w; stableSince = Date(); progress = 0
        }
    }

    private func tick() {
        guard cm?.state == .poweredOn else { return }
        if Date().timeIntervalSince(lastPacket) > 4, phase != .locked {
            phase = scaleID == nil ? .searching : .ready
            progress = 0
            stableValue = nil; stableSince = nil
            return
        }
        guard phase == .measuring, let since = stableSince, let v = stableValue else { return }
        let t = Date().timeIntervalSince(since)
        progress = min(1, t / Self.stableSeconds)
        if t >= Self.stableSeconds { lock(v) }
    }

    private func lock(_ v: Double) {
        lockedValue = v
        stableValue = nil; stableSince = nil
        progress = 1
        phase = .locked
        onLocked?(v)
    }
}

// MARK: - 写入健康

enum ScaleHealth {
    static let type = HKQuantityType(.bodyMass)

    static func save(_ kg: Double) async throws -> HKQuantitySample {
        let store = HealthService.store
        try await store.requestAuthorization(toShare: [type], read: [type])
        let now = Date()
        let s = HKQuantitySample(type: type, quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kg),
                                 start: now, end: now, metadata: ["来源": "香山秤自动称重"])
        try await store.save(s)
        WidgetCenter.shared.reloadAllTimelines()
        return s
    }

    static func delete(_ s: HKQuantitySample) async {
        try? await HealthService.store.delete(s)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// MARK: - 页面

struct ScaleWeighView: View {
    @StateObject private var scanner = ScaleScanner()
    @Environment(\.dismiss) private var dismiss

    struct Record: Identifiable {
        let id = UUID()
        let kg: Double
        let time: Date
        var sample: HKQuantitySample?
        var undone = false
        var error: String?
    }

    @State private var records: [Record] = []
    @State private var previous: Double?
    @State private var saving = false

    private let accent = Color(red: 0.80, green: 0.55, blue: 1.0)

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                gauge
                statusText
                if scanner.phase == .measuring, scanner.live != nil, scanner.progress < 1 {
                    Button { scanner.lockNow() } label: {
                        Label("直接记录现在这个数", systemImage: "hand.tap")
                            .frame(maxWidth: .infinity)
                    }
                    .glassButton()
                }
                ForEach($records) { $r in recordRow($r) }
                NavigationLink { ScaleLinkView() } label: {
                    HStack {
                        Image(systemName: "sensor.fill").foregroundStyle(accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("用家里的 ESP32 自动称重").font(.subheadline.weight(.semibold))
                            Text("不用开这个页面：称完点一下健康小组件就进健康").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .glassCard(18)
                }
                .buttonStyle(.plain)
                tips
            }
            .padding(20)
            .padding(.bottom, 80)
        }
        .background(AppBackground())
        .navigationTitle("称体重")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            scanner.onLocked = { kg in record(kg) }
            scanner.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            scanner.stop()
        }
        .task { previous = (try? await HealthService.latestWeight())?.kg }
    }

    // 大圆环：中间是秤上的数字，外圈是稳定进度
    private var gauge: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.08), lineWidth: 14)
            Circle()
                .trim(from: 0, to: scanner.progress)
                .stroke(scanner.phase == .locked ? Color.green : accent, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: scanner.progress)
            VStack(spacing: 4) {
                if let w = scanner.live, w >= 5, scanner.phase == .measuring || scanner.phase == .locked {
                    Text(String(format: "%.2f", w))
                        .font(.system(size: 58, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                        .animation(.snappy, value: w)
                    Text("公斤").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                } else {
                    Image(systemName: scanner.phase == .searching ? "dot.radiowaves.left.and.right" : "figure.stand")
                        .font(.system(size: 48, weight: .semibold))
                        .foregroundStyle(accent)
                        .symbolEffect(.pulse, isActive: scanner.phase == .searching)
                }
            }
        }
        .frame(width: 240, height: 240)
        .padding(.top, 10)
    }

    private var statusText: some View {
        let t: (String, String) = {
            switch scanner.phase {
            case .bluetoothOff: return ("蓝牙没打开", "到控制中心打开蓝牙")
            case .unauthorized: return ("没有蓝牙权限", "到 设置 › 阿波 里打开「蓝牙」")
            case .searching: return ("正在找秤…", "踩一下秤让它亮屏")
            case .ready: return ("站上去吧", "数字稳定 2 秒会自动记录")
            case .measuring: return ("称重中，别动…", "稳定后自动记录")
            case .locked: return ("已记录", "下秤后再站上去可以再称一次")
            }
        }()
        return VStack(spacing: 4) {
            Text(t.0).font(.title3.weight(.bold))
            Text(t.1).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func recordRow(_ r: Binding<Record>) -> some View {
        let rec = r.wrappedValue
        return HStack(spacing: 12) {
            Image(systemName: rec.undone ? "arrow.uturn.backward.circle" : (rec.error != nil ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"))
                .font(.title2)
                .foregroundStyle(rec.undone ? Color.secondary : (rec.error != nil ? Color.orange : Color.green))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.2f", rec.kg)).font(.title3.weight(.bold).monospacedDigit())
                        .strikethrough(rec.undone)
                    Text("公斤").font(.caption).foregroundStyle(.secondary)
                    if let p = previous, !rec.undone, rec.error == nil {
                        let d = rec.kg - p
                        Text(abs(d) < 0.005 ? "和上次一样" : String(format: "比上次 %+.2f", d))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(d > 0 ? Color.orange : Color.green)
                    }
                }
                Text(rec.undone ? "已撤销" : (rec.error ?? (rec.sample == nil ? "正在存到健康…" : "已存到健康 · " + timeText(rec.time))))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !rec.undone, let s = rec.sample {
                Button("不是我的") {
                    r.wrappedValue.undone = true
                    Task { await ScaleHealth.delete(s) }
                    scanner.resetForNext()
                }
                .font(.footnote.weight(.semibold))
                .glassButton()
            }
        }
        .padding(14)
        .glassCard(18)
    }

    private var tips: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("怎么用").font(.subheadline.weight(.semibold))
            Text("先打开这个页面，再站上秤，数字稳定 2 秒就自动存进健康 App 的体重，小组件也会跟着更新。下秤再站上去可以再称一次。")
            Text("秤不认人：别人称的时候点那条后面的「不是我的」就撤销了。")
            Text("想更快打开：用快捷指令「打开 URL」填 abo://weigh，放到操作按钮或锁屏上。")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(18)
    }

    private func record(_ kg: Double) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let r = Record(kg: kg, time: Date())
        records.insert(r, at: 0)
        let id = r.id
        Task {
            do {
                let s = try await ScaleHealth.save(kg)
                if let i = records.firstIndex(where: { $0.id == id }) { records[i].sample = s }
            } catch {
                if let i = records.firstIndex(where: { $0.id == id }) { records[i].error = "存健康失败：到 设置 › 健康 › 数据访问 › 阿波 打开「体重」写入" }
            }
        }
    }

    private func timeText(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: d)
    }
}

// MARK: - 家里 ESP32 自动称重（不用开 App：称完点一下健康小组件）

struct ScaleLinkView: View {
    @State private var link = ScaleLinkStore.load() ?? ScaleLink()
    @State private var state: ScaleState?
    @State private var loading = false
    @State private var error: String?
    @State private var toast: String?

    private let accent = Color(red: 0.80, green: 0.55, blue: 1.0)

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                howCard
                connectCard
                if let st = state {
                    meCard(st)
                    expireCard
                    recordsCard(st)
                }
                if let t = toast {
                    Text(t).font(.footnote.weight(.semibold)).foregroundStyle(.green)
                }
            }
            .padding(16)
            .padding(.bottom, 80)
        }
        .background(AppBackground())
        .navigationTitle("ESP32 自动称重")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task {
            await connect()
            // 开着这个页面时每 3 秒刷新一次，称完马上能看到
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { break }
                if let st = try? await ScaleClient.state(link, timeout: 3) { state = st; error = nil }
            }
        }
        .refreshable { await connect() }
    }

    private var howCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("怎么用", systemImage: "scalemass.fill").font(.headline).foregroundStyle(accent)
            Text("家里的 ESP32「阿波在家」一直在听秤的广播。站上秤，数字稳定了它就记下这一次。下秤后**点一下健康小组件**，这次体重就写进你的健康 App，不用开 App。")
            Text("分人：称的时候只有一个人在家，就只能算他的；两个人都在家，谁先点小组件算谁的。称完 \(link.expireMin) 分钟没人领就作废，过了再点小组件也不记，免得记到别人身上。")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassCard(20)
    }

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("连接 ESP32").font(.subheadline.weight(.semibold))
            TextField("地址，默认 abo-presence.local", text: $link.host)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
            SecureField("管理网页密码（没设就空着）", text: $link.pass)
                .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
            Button { Task { await connect() } } label: {
                HStack {
                    if loading { ProgressView().controlSize(.small) }
                    Text(state == nil ? "连接" : "重新连接")
                }
                .frame(maxWidth: .infinity)
            }
            .glassButton()
            .disabled(loading)
            if let e = error {
                Text(e).font(.caption).foregroundStyle(.orange)
            } else if let st = state {
                Text("已连上" + (st.ip.map { " · \($0)" } ?? "") + (st.live.map { String(format: " · 秤上最近 %.2f 公斤", $0) } ?? ""))
                    .font(.caption).foregroundStyle(.green)
            }
            Text("要在家里的 Wi-Fi 下。第一次会问「允许查找本地网络上的设备」，点允许。")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(20)
    }

    private func meCard(_ st: ScaleState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("我是谁").font(.subheadline.weight(.semibold))
            if st.people.isEmpty {
                Text("ESP32 里还没有成员，先在路由管家里加").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach(st.people) { p in
                    Button {
                        link.me = p.name
                        Task { await save() }
                    } label: {
                        HStack(spacing: 4) {
                            if link.me == p.name { Image(systemName: "checkmark") }
                            Text(p.name)
                            Circle().fill(p.home ? Color.green : Color.gray).frame(width: 6, height: 6)
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(link.me == p.name ? accent.opacity(0.3) : Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(link.me.isEmpty ? "⚠️ 还没选：点一下你自己的名字，小组件才知道该领谁的" : "这台手机领「\(link.me)」的体重。绿点 = 现在在家")
                .font(.caption.weight(link.me.isEmpty ? .semibold : .regular))
                .foregroundStyle(link.me.isEmpty ? Color.orange : Color.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(20)
    }

    // 多久没领就作废：两台手机最好设成一样
    private var expireCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("多久没领就作废").font(.subheadline.weight(.semibold))
                Spacer()
                Stepper("\(link.expireMin) 分钟", value: $link.expireMin, in: 1...120)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .fixedSize()
            }
            HStack(spacing: 8) {
                ForEach([3, 5, 10, 15, 30], id: \.self) { m in
                    Button { link.expireMin = m } label: {
                        Text("\(m) 分")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(link.expireMin == m ? accent.opacity(0.3) : Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("称完超过这个时间还没点小组件，这次称重就作废：之后谁点都不会记进健康。每台手机按自己设的时间算，所以老婆手机上的「阿波」也要装新版、设一下。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(20)
        .onChange(of: link.expireMin) {
            let l = link
            Task { await ScaleLinkStore.save(l) }
        }
    }

    private func recordsCard(_ st: ScaleState) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("最近称的").font(.subheadline.weight(.semibold))
                Spacer()
                if !st.items.isEmpty {
                    Button("全部清空", role: .destructive) { Task { await remove(nil) } }
                        .font(.caption.weight(.semibold))
                }
            }
            .padding(.bottom, 8)
            Text("长按某一条可以删掉（只删 ESP32 上的记录，不动健康 App）").font(.caption2).foregroundStyle(.tertiary).padding(.bottom, 6)
            if st.items.isEmpty {
                Text("今天还没人称").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(st.items.reversed().enumerated()), id: \.element.id) { i, it in
                if i > 0 { Divider().overlay(Color.white.opacity(0.06)) }
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "%.2f 公斤", it.kg)).font(.subheadline.weight(.bold).monospacedDigit())
                        Text(timeText(it.date) + " · " + who(it)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if it.claimedBy == link.me && !link.me.isEmpty {
                        Text(ScaleSync.isWritten(it) ? "已进健康" : "是我的").font(.caption.weight(.semibold)).foregroundStyle(.green)
                    } else if ScaleSync.isExpired(it, link) {
                        Text("已作废").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    } else if it.claimedBy.isEmpty && (it.owner.isEmpty || it.owner == link.me) && !link.me.isEmpty {
                        Button("是我的") { Task { await take(it) } }
                            .font(.caption.weight(.semibold)).glassButton()
                    } else if !it.claimedBy.isEmpty {
                        Text(it.claimedBy).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .contextMenu {
                    Button("删掉这条", systemImage: "trash", role: .destructive) { Task { await remove(it.id) } }
                }
            }
            if let f = st.frames, !f.isEmpty {
                DisclosureGroup("排查：秤最近发的包") {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(f, id: \.self) { Text($0).font(.system(size: 10, design: .monospaced)).textSelection(.enabled) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption2).foregroundStyle(.secondary).padding(.top, 8)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(20)
    }

    private func remove(_ id: Int?) async {
        do { try await ScaleClient.delete(link, id: id) } catch { self.error = error.localizedDescription }
        await connect()
    }

    private func who(_ it: ScaleState.Item) -> String {
        if !it.claimedBy.isEmpty { return "已归 \(it.claimedBy)" }
        if ScaleSync.isExpired(it, link) { return "超过 \(link.expireMin) 分钟没人领" }
        if !it.owner.isEmpty { return "只有\(it.owner)在家" }
        return it.home.isEmpty ? "等认领" : it.home.joined(separator: "、") + "都在家，等认领"
    }

    private func timeText(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "M月d日 HH:mm"
        return f.string(from: d)
    }

    private func connect() async {
        loading = true; error = nil
        defer { loading = false }
        if link.host.trimmingCharacters(in: .whitespaces).isEmpty { link.host = "abo-presence.local" }
        do {
            let st = try await ScaleClient.state(link)
            state = st
            if let ip = st.ip, !ip.isEmpty { link.ip = ip }
            if link.me.isEmpty, st.people.count == 1 { link.me = st.people[0].name }
            await save()
        } catch {
            self.error = "连不上：" + error.localizedDescription
        }
    }

    private func save() async {
        await ScaleLinkStore.save(link)
        // 小组件要能写体重：先在 App 里拿到写入权限
        let t = HKQuantityType(.bodyMass)
        try? await HealthService.store.requestAuthorization(toShare: [t], read: [t])
    }

    private func take(_ it: ScaleState.Item) async {
        if ScaleSync.isExpired(it, link) {
            error = "称完超过 \(link.expireMin) 分钟，这次已经作废了"
            return
        }
        do {
            try await ScaleClient.claim(link, id: it.id)
            try await ScaleSync.write(it)
            WidgetCenter.shared.reloadAllTimelines()
            toast = String(format: "%.2f 公斤已写进健康", it.kg)
        } catch {
            self.error = error.localizedDescription
        }
        await connect()
    }
}
