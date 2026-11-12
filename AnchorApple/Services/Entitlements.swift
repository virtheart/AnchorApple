import Foundation
import SwiftUI
import Combine

extension Notification.Name {
    /// 未登录却想创建提醒：把设置窗口切到账号页
    static let anchorRequireSignIn = Notification.Name("anchor.requireSignIn")
    /// 免费额度用尽：把设置窗口切到通用页并弹出 PRO 付费墙
    static let anchorRequireUpgrade = Notification.Name("anchor.requireUpgrade")
}

/// 账号权益：PRO 状态 + 每日创建额度。
///
/// 服务端 `/api/auth/me` 与 `/api/timers` 返回的 `quota` 是唯一真相：按账号统计
/// 当日新建数量（北京时间日界），PRO / 管理员不限量。这里只做本地缓存与
/// 「创建成功后立刻预扣」，联网响应一到就会被服务端值校准，离线也不会连点破限。
@MainActor
final class Entitlements: ObservableObject {
    static let shared = Entitlements()
    static let freeDailyLimit = 5

    struct Quota: Codable {
        let plan: String
        let isPro: Bool
        let dailyLimit: Int?
        let usedToday: Int
        let remaining: Int?
        /// 下一个自然日零点的毫秒时间戳
        let resetAt: Int64
    }

    @Published private(set) var isPro = false
    @Published private(set) var usedToday = 0
    @Published private(set) var remaining: Int? = 5
    @Published private(set) var resetAt: Date = .distantFuture

    private let defaults = UserDefaults.standard
    private let cacheKey = "entitlements.quota"
    private var quota: Quota?

    private init() { restore() }

    var isSignedIn: Bool { AccountService.shared.isSignedIn }
    var canCreate: Bool { isSignedIn && (isPro || (remaining ?? 0) > 0) }
    var dailyLimit: Int { quota?.dailyLimit ?? Entitlements.freeDailyLimit }

    /// 启动时先装缓存（离线可用），再异步向服务端核对。
    func bootstrap() {
        restore()
        Task { await refresh() }
    }

    func apply(_ q: Quota) {
        quota = q
        if let data = try? JSONEncoder().encode(q) { defaults.set(data, forKey: cacheKey) }
        publish(q)
    }

    private func publish(_ q: Quota) {
        let nextReset = Date(timeIntervalSince1970: Double(q.resetAt) / 1000)
        resetAt = nextReset
        if Date() >= nextReset {
            // 已跨过日界但还没联网：本地先按新一天放行，联网后由服务端纠正
            usedToday = 0
            remaining = q.dailyLimit ?? Entitlements.freeDailyLimit
        } else {
            usedToday = q.usedToday
            remaining = q.remaining
        }
        isPro = q.isPro
        // AppSettings.isPro 只是给旧 UI 用的镜像，不再提供任何本地解锁入口
        if AppSettings.shared.isPro != q.isPro { AppSettings.shared.isPro = q.isPro }
    }

    private func restore() {
        guard let data = defaults.data(forKey: cacheKey),
              let q = try? JSONDecoder().decode(Quota.self, from: data) else {
            isPro = false
            usedToday = 0
            remaining = Entitlements.freeDailyLimit
            return
        }
        quota = q
        publish(q)
    }

    /// 创建成功后本地先扣一次，避免连点在同一秒内突破上限；服务端下次响应会校准。
    func consumeLocal() {
        guard !isPro, let q = quota else { return }
        apply(Quota(plan: q.plan, isPro: q.isPro, dailyLimit: q.dailyLimit,
                    usedToday: q.usedToday + 1,
                    remaining: q.remaining.map { max(0, $0 - 1) },
                    resetAt: q.resetAt))
    }

    func clear() {
        quota = nil
        defaults.removeObject(forKey: cacheKey)
        isPro = false
        usedToday = 0
        remaining = Entitlements.freeDailyLimit
        if AppSettings.shared.isPro { AppSettings.shared.isPro = false }
    }

    func refresh() async {
        guard isSignedIn else { return }
        do {
            let data = try await AccountService.shared.request("GET", "/api/auth/me")
            applyIfPresent(data)
        } catch {
            // 离线：沿用本地缓存，不做任何放行
        }
    }

    /// 从任意带 `quota` 的响应体里抽取并应用（登录、/api/timers、403 都一样）。
    func applyIfPresent(_ data: Data) {
        struct Response: Decodable { let quota: Quota? }
        if let q = try? JSONDecoder().decode(Response.self, from: data).quota { apply(q) }
    }
}
