import Foundation
import SwiftUI
import Combine

extension Notification.Name {
    /// 未登录却想创建提醒：把设置窗口切到账号页
    static let anchorRequireSignIn = Notification.Name("anchor.requireSignIn")
    /// 免费额度用尽：把设置窗口切到通用页并弹出 PRO 付费墙
    static let anchorRequireUpgrade = Notification.Name("anchor.requireUpgrade")
}

/// 服务端下发的会员权益。活跃提醒上限、历史记录权限、套餐与价格全部由服务端决定，
/// 客户端不硬编码任何数字或开关 —— 后台改配置后下一次请求立即生效。
@MainActor
final class Entitlements: ObservableObject {
    static let shared = Entitlements()

    struct Payload: Codable {
        struct Features: Codable {
            let unlimitedActive: Bool
            let history: Bool
            let cloudSync: Bool
        }
        struct Limits: Codable {
            /// nil = 不限量
            let activeTimers: Int?
        }
        let tier: String
        let isPro: Bool
        let features: Features
        let limits: Limits
        let activeCount: Int
        let freeActiveLimit: Int
    }

    @Published private(set) var tier = "free"
    @Published private(set) var isPro = false
    @Published private(set) var unlimitedActive = false
    @Published private(set) var historyUnlocked = false
    @Published private(set) var activeLimit: Int? = 3
    @Published private(set) var serverActiveCount = 0
    @Published private(set) var freeActiveLimit = 3

    private let defaults = UserDefaults.standard
    private let cacheKey = "entitlements.payload"
    private var payload: Payload?

    private init() { restore() }

    var isSignedIn: Bool { AccountService.shared.isSignedIn }

    /// 启动时先装缓存（离线可用），再异步向服务端核对。
    func bootstrap() {
        restore()
        Task { await refresh() }
    }

    func apply(_ p: Payload) {
        payload = p
        if let data = try? JSONEncoder().encode(p) { defaults.set(data, forKey: cacheKey) }
        tier = p.tier
        isPro = p.isPro
        unlimitedActive = p.features.unlimitedActive
        historyUnlocked = p.features.history
        activeLimit = p.limits.activeTimers
        serverActiveCount = p.activeCount
        freeActiveLimit = p.freeActiveLimit
        // AppSettings.isPro 只是旧 UI 的镜像，不再提供任何本地解锁入口
        if AppSettings.shared.isPro != p.isPro { AppSettings.shared.isPro = p.isPro }
    }

    private func restore() {
        guard let data = defaults.data(forKey: cacheKey),
              let p = try? JSONDecoder().decode(Payload.self, from: data) else { return }
        payload = p
        apply(p)
    }

    func clear() {
        payload = nil
        defaults.removeObject(forKey: cacheKey)
        tier = "free"
        isPro = false
        unlimitedActive = false
        historyUnlocked = false
        activeLimit = 3
        serverActiveCount = 0
        freeActiveLimit = 3
        if AppSettings.shared.isPro { AppSettings.shared.isPro = false }
    }

    func refresh() async {
        guard isSignedIn else { return }
        do {
            let data = try await AccountService.shared.request("GET", "/api/auth/me")
            applyIfPresent(data)
        } catch {
            // 离线：沿用本地缓存
        }
    }

    /// 从任意带 `entitlements` 的响应体里抽取并应用（登录、/api/timers、403 都一样）。
    func applyIfPresent(_ data: Data) {
        struct Response: Decodable { let entitlements: Payload? }
        if let p = try? JSONDecoder().decode(Response.self, from: data).entitlements { apply(p) }
    }

    /// 本地实时活跃数（已提交、未完成）与服务端口径一致；这里只做即时反馈，
    /// 真正的拦截在服务端 POST /api/timers。
    func canCreate(localActive: Int) -> Bool {
        guard isSignedIn else { return false }
        if unlimitedActive { return true }
        guard let limit = activeLimit else { return true }
        return localActive < limit
    }
}
