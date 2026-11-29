import SwiftUI
import Photos

// 今日菜单小组件的外观：底色、点缀色、挂件。
// 和喝水小组件一样，App 把设置写成一个空相簿的名字，小组件读相簿名，
// 例如「阿波设置·菜谱·外观5·色2·挂件3」。

/// 挂件：放在小组件右上角的小装饰
enum MealCharm: Int, CaseIterable, Identifiable {
    case none = 0, rice, chopsticks, fish, shrimp, veggie, tomato, cat, bear, star, heart, clover
    var id: Int { rawValue }

    var emoji: String {
        switch self {
        case .none: return ""
        case .rice: return "🍚"
        case .chopsticks: return "🥢"
        case .fish: return "🐟"
        case .shrimp: return "🦐"
        case .veggie: return "🥬"
        case .tomato: return "🍅"
        case .cat: return "🐱"
        case .bear: return "🐻"
        case .star: return "⭐️"
        case .heart: return "❤️"
        case .clover: return "🍀"
        }
    }

    var title: String {
        switch self {
        case .none: return "不要"
        case .rice: return "米饭"
        case .chopsticks: return "筷子"
        case .fish: return "小鱼"
        case .shrimp: return "虾"
        case .veggie: return "青菜"
        case .tomato: return "番茄"
        case .cat: return "小猫"
        case .bear: return "小熊"
        case .star: return "星星"
        case .heart: return "爱心"
        case .clover: return "四叶草"
        }
    }
}

/// 点缀色：标题、当前这一顿的颜色
enum MealAccent: Int, CaseIterable, Identifiable {
    case cyan = 0, orange, pink, gold, green, purple, red, blue
    var id: Int { rawValue }

    var color: Color {
        switch self {
        case .cyan: return Color(red: 0.25, green: 0.80, blue: 0.80)
        case .orange: return Color(red: 1.0, green: 0.58, blue: 0.25)
        case .pink: return Color(red: 1.0, green: 0.45, blue: 0.62)
        case .gold: return Color(red: 0.95, green: 0.76, blue: 0.25)
        case .green: return Color(red: 0.35, green: 0.82, blue: 0.45)
        case .purple: return Color(red: 0.66, green: 0.52, blue: 1.0)
        case .red: return Color(red: 1.0, green: 0.33, blue: 0.33)
        case .blue: return Color(red: 0.32, green: 0.62, blue: 1.0)
        }
    }

    var title: String {
        switch self {
        case .cyan: return "青"
        case .orange: return "橙"
        case .pink: return "粉"
        case .gold: return "金"
        case .green: return "绿"
        case .purple: return "紫"
        case .red: return "红"
        case .blue: return "蓝"
        }
    }
}

struct MealStyle: Equatable {
    /// -1 = 跟设置里的「小组件配色」一样；其他见 WidgetThemes
    var theme: Int = -1
    var accent: MealAccent = .cyan
    var charm: MealCharm = .none

    static let prefix = "阿波设置·菜谱·"

    var albumTitle: String { Self.prefix + "外观\(theme)·色\(accent.rawValue)·挂件\(charm.rawValue)" }

    init(theme: Int = -1, accent: MealAccent = .cyan, charm: MealCharm = .none) {
        self.theme = theme; self.accent = accent; self.charm = charm
    }

    init?(albumTitle t: String) {
        guard t.hasPrefix(Self.prefix) else { return nil }
        var r = MealStyle()
        for part in t.dropFirst(Self.prefix.count).split(separator: "·").map(String.init) {
            if part.hasPrefix("外观"), let n = Int(part.dropFirst(2)),
               n == -1 || WidgetThemes.all.contains(where: { $0.id == n }) { r.theme = n }
            if part.hasPrefix("色"), let n = Int(part.dropFirst(1)), let a = MealAccent(rawValue: n) { r.accent = a }
            if part.hasPrefix("挂件"), let n = Int(part.dropFirst(2)), let c = MealCharm(rawValue: n) { r.charm = c }
        }
        self = r
    }

    /// 实际用的配色（-1 时跟全局设置走）
    var themeDef: WidgetThemeDef {
        WidgetThemes.def(theme == -1 ? RefreshSettings.current.theme : theme)
    }

    // MARK: 本地缓存（App、小组件各存一份）

    private static let key = "mealStyleTitle"

    static var current: MealStyle {
        UserDefaults.standard.string(forKey: key).flatMap(MealStyle.init(albumTitle:)) ?? MealStyle()
    }

    static var savedTitle: String? { UserDefaults.standard.string(forKey: "mealStyleSaved") }

    // MARK: 相簿

    private static func album() -> PHAssetCollection? {
        let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard st == .authorized || st == .limited else { return nil }
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "title BEGINSWITH %@", prefix)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: opts).firstObject
    }

    /// 小组件里调用：从相簿名读最新设置
    static func refreshFromAlbum() {
        if let t = album()?.localizedTitle, MealStyle(albumTitle: t) != nil {
            UserDefaults.standard.set(t, forKey: key)
        }
    }

    /// App 里调用：保存设置（改相簿名；没有就建一个空相簿）
    static func save(_ s: MealStyle) async throws {
        UserDefaults.standard.set(s.albumTitle, forKey: key)
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw NSError(domain: "阿波", code: 1, userInfo: [NSLocalizedDescriptionKey: "没有相册权限，小组件读不到设置"])
        }
        let title = s.albumTitle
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
        UserDefaults.standard.set(title, forKey: "mealStyleSaved")
    }
}
