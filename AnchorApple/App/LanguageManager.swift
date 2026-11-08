import SwiftUI
import Combine
import ObjectiveC

// MARK: - 语言选项

/// 界面语言。`.system` 表示跟随系统（`AppleLanguages` 的默认行为）。
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case chinese = "zh-Hans"

    var id: String { rawValue }

    /// 传给 bundle 的语言代码；nil = 跟随系统
    var code: String? { self == .system ? nil : rawValue }
}

// MARK: - 查找层

/// 把 `Bundle.main` 的本地化查找改道到指定语言的 `.lproj`。
///
/// 为什么要在 Bundle 层做，而不是给每个文案换 API：
/// SwiftUI 的 `Text("字面量")`、`Label`、`Button`、`NSLocalizedString`、
/// `String(localized:)` 最终都会走到 `-[NSBundle localizedStringForKey:value:table:]`。
/// 在这里改道，上述所有写法一次性生效，调用点不需要 `Text(LocalizedStringKey(...))` 之类的包装，
/// 也就不会出现"某个角落的三元表达式被推断成 String 从而绕过本地化"的漏译。
///
/// `Bundle.main` 是进程内的单例，用 `object_setClass` 换成子类即可——子类不新增存储属性，
/// 是这项技术的安全前提。
final class LocalizedBundle: Bundle, @unchecked Sendable {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        if let bundle = LanguageStore.overrideBundle {
            return bundle.localizedString(forKey: key, value: value, table: tableName)
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}

/// 语言状态的"无隔离"存放处：本地化查找可能在任意线程发生，
/// 这里只做一次性写入 + 大量只读，避免为了加锁给每次文案查找付代价。
enum LanguageStore {
    /// 当前覆盖的语言代码；nil = 跟随系统
    nonisolated(unsafe) static var overrideBundle: Bundle?
    nonisolated(unsafe) private static var installed = false

    /// 取某个语言的资源包（`.lproj`），取不到返回 nil
    static func bundle(for code: String) -> Bundle? {
        guard let path = Bundle.main.path(forResource: code, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return nil }
        return bundle
    }

    /// 只替换一次 `Bundle.main` 的类，之后所有查找都会经过 `LocalizedBundle`
    static func installSwizzle() {
        guard !installed else { return }
        installed = true
        object_setClass(Bundle.main, LocalizedBundle.self)
    }
}

// MARK: - 管理器

/// 语言总开关。三件事：
/// 1. 读写用户选择（持久化到 UserDefaults）；
/// 2. 把选择落到 `Bundle` 查找层（不写 `AppleLanguages`，见 `apply()` 注释）；
/// 3. 递增 `revision`，让窗口根视图换 id 重建，从而**不重启就生效**。
@MainActor
final class LanguageManager: ObservableObject {
    static let shared = LanguageManager()

    private static let choiceKey = "appLanguageOverride"

    @Published private(set) var language: AppLanguage
    /// 语言变化时自增；根视图用它当 `.id()`，强制重新解析全部文案
    @Published private(set) var revision = 0
    /// AppKit 侧（窗口标题、菜单）需要跟着刷新时挂在这里
    var onChange: (() -> Void)?

    private init() {
        language = AppLanguage(rawValue: UserDefaults.standard.string(forKey: Self.choiceKey) ?? "") ?? .system
        // 早期版本曾把 AppleLanguages 写进本 app 的偏好里做"重启后生效"，
        // 但 CFBundle 会在首次查找时缓存解析出的语言，写过之后再删就回不到系统语言了。
        // 现在完全靠查找层（LocalizedBundle）决定，这里把历史残留清掉。
        UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        apply()
    }

    /// 启动早期显式调用一次，确保在第一个窗口出现前完成查找层替换
    func bootstrap() { apply() }

    var locale: Locale {
        if let code = language.code { return Locale(identifier: code) }
        return .autoupdatingCurrent
    }

    func select(_ new: AppLanguage) {
        guard new != language else { return }
        language = new
        UserDefaults.standard.set(new.rawValue, forKey: Self.choiceKey)
        apply()
        revision += 1
        onChange?()
    }

    private func apply() {
        LanguageStore.installSwizzle()
        // 显式选语言 → 直接绑到那个语言的 .lproj；
        // 跟随系统 → 置空，落回 Bundle 自己的解析（系统语言，从未被改写）。
        LanguageStore.overrideBundle = language.code.flatMap { LanguageStore.bundle(for: $0) }
    }
}

// MARK: - 命令式取文案

/// 取当前语言文案。用于 AppKit（NSMenu / 窗口标题 / 通知内容）这类拿不到
/// `LocalizedStringKey` 的地方；SwiftUI 里请直接用字面量。
func L(_ key: String) -> String {
    if let bundle = LanguageStore.overrideBundle {
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
    return Bundle.main.localizedString(forKey: key, value: key, table: nil)
}

/// 带格式参数的文案，key 写法为 `"%lld min"` / `"%@ completed"`
func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: L(key), arguments: args)
}

// MARK: - 根视图包装

/// 所有窗口根视图都套一层：切换语言时让整棵子树按新语言重建，
/// 并把 `locale` 灌进环境，让日期 / 数字 / 排序也跟着语言走。
struct LocalizedRoot<Content: View>: View {
    @ObservedObject private var manager = LanguageManager.shared
    /// widget 这类带大量动画中间态的视图不能重建（会丢掉正在编辑的草稿），
    /// 置 false 只在 locale 上生效，文案由各视图自身的刷新节奏更新。
    var rebuildOnChange = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .environment(\.locale, manager.locale)
            .id(rebuildOnChange ? manager.revision : 0)
    }
}
