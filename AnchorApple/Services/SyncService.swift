import Foundation
import SwiftUI
import Combine

/// 与后端同步计时器（提醒 / 任务）：
/// - REST：登录后全量拉取并合并；本地每次变更按差异 POST / DELETE。
/// - WebSocket（/ws）：同账号其他设备（Windows / 网页）的变更实时推送到这里。
/// 冲突策略：服务端为准（连上时），之后 last-write-wins。
@MainActor
final class SyncService: ObservableObject {
    static let shared = SyncService()

    enum Status { case offline, connecting, connected }
    @Published private(set) var status: Status = .offline
    @Published private(set) var lastSyncAt: Date?

    /// 线上格式：时间戳均为毫秒。
    nonisolated struct Wire: Codable, Equatable, Sendable {
        var id: String
        var title: String
        var duration: Double
        var createdAt: Int64
        var fireDate: Int64
        var mode: String
        var state: String
        var pausedRemaining: Double?
        var completedAt: Int64?
        var updatedAt: Int64?
        var deleted: Bool?

        /// 比较时忽略服务端维护的字段
        func sameContent(_ o: Wire) -> Bool {
            var a = self, b = o
            a.updatedAt = nil; b.updatedAt = nil; a.deleted = nil; b.deleted = nil
            return a == b
        }
    }
    private nonisolated struct ListResponse: Decodable { let timers: [Wire] }
    private nonisolated struct BulkBody: Encodable { let timers: [Wire] }

    private let account = AccountService.shared
    private var task: URLSessionWebSocketTask?
    private var pingTimer: Timer?
    private var reconnectWork: DispatchWorkItem?
    private var backoff: TimeInterval = 2
    private var running = false
    /// 已确认与服务端一致的版本；差异推送据此计算
    private var lastSent: [String: Wire] = [:]
    private var debounce: DispatchWorkItem?
    private var initialSyncDone = false

    private init() {}

    // MARK: - 生命周期

    func start() {
        guard account.isSignedIn, !running else { return }
        running = true
        connect()
    }

    func stop() {
        running = false
        initialSyncDone = false
        reconnectWork?.cancel()
        pingTimer?.invalidate(); pingTimer = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
        lastSent = [:]
        status = .offline
    }

    func syncNow() {
        guard running else { start(); return }
        Task { await pullAndMerge() }
    }

    // MARK: - WebSocket

    private func connect() {
        guard running, account.isSignedIn, let token = account.token, let base = account.baseURL else { return }
        var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        comps.scheme = (comps.scheme == "https") ? "wss" : "ws"
        comps.path = "/ws"
        comps.queryItems = [URLQueryItem(name: "token", value: token),
                            URLQueryItem(name: "clientId", value: account.clientId)]
        guard let url = comps.url else { return }
        status = .connecting
        let t = URLSession.shared.webSocketTask(with: url)
        task = t
        t.resume()
        receive(t)
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { _ in
            Task { @MainActor in
                SyncService.shared.task?.send(.string("{\"type\":\"ping\"}")) { _ in }
            }
        }
    }

    private func receive(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.task === t else { return }
                switch result {
                case .success(let msg):
                    if self.status != .connected {
                        self.status = .connected
                        self.backoff = 2
                        await self.pullAndMerge()
                    }
                    if case .string(let s) = msg { self.handle(s) }
                    self.receive(t)
                case .failure:
                    self.connectionLost()
                }
            }
        }
    }

    private func connectionLost() {
        task = nil
        pingTimer?.invalidate(); pingTimer = nil
        status = .offline
        guard running else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                // token 可能已被吊销：先验证再重连；顺带刷新套餐与今日额度
                if let data = try? await self.account.request("GET", "/api/auth/me") {
                    Entitlements.shared.applyIfPresent(data)
                }
                if self.running { self.connect() }   // 401 时 request 内部已 stop()
            }
        }
        reconnectWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + backoff, execute: work)
        backoff = min(backoff * 2, 30)
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return }
        switch type {
        case "timer.upsert":
            if let raw = obj["timer"],
               let d = try? JSONSerialization.data(withJSONObject: raw),
               let w = try? JSONDecoder().decode(Wire.self, from: d) {
                applyRemote(w)
            }
        case "timer.delete":
            if let id = obj["id"] as? String {
                lastSent[id] = nil
                if let uuid = UUID(uuidString: id) { TimerManager.shared.applyRemoteDelete(id: uuid) }
            }
        case "announcement":
            if let m = obj["message"] as? String { TimerManager.shared.lastMessage = L("Announcement: %@", m) }
        case "account":
            // 会员开通 / 退款 / 换绑手机号：服务端主动推过来，就地刷新，不用退出重登
            if let raw = obj["entitlements"],
               let d = try? JSONSerialization.data(withJSONObject: raw),
               let p = try? JSONDecoder().decode(Entitlements.Payload.self, from: d) {
                Entitlements.shared.apply(p)
            }
            if let raw = obj["user"],
               let d = try? JSONSerialization.data(withJSONObject: raw),
               let u = try? JSONDecoder().decode(AccountService.User.self, from: d) {
                AccountService.shared.applyRemote(u)
            }
        default: break
        }
    }

    // MARK: - 拉取 & 合并

    private func pullAndMerge() async {
        do {
            let data = try await account.request("GET", "/api/timers")
            let list = try JSONDecoder().decode(ListResponse.self, from: data).timers
            lastSent = [:]
            for w in list {
                if w.deleted == true {
                    if let uuid = UUID(uuidString: w.id) { TimerManager.shared.applyRemoteDelete(id: uuid) }
                } else {
                    applyRemote(w, initial: true)
                }
            }
            initialSyncDone = true
            lastSyncAt = Date()
            // 本地独有的（离线时创建 / 登录前已有的）推上去
            flush()
        } catch {
            // 失败交给下次重连重试
        }
    }

    private func applyRemote(_ w: Wire, initial: Bool = false) {
        lastSent[w.id] = w
        TimerManager.shared.applyRemote(w, silentIfExpired: initial)
        lastSyncAt = Date()
    }

    // MARK: - 本地变更 → 服务端

    /// TimerManager.persist() 每次变更后调用；去抖后做差异推送。
    func localChanged() {
        guard running, initialSyncDone else { return }
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.flush() }
        }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func flush() {
        guard running, initialSyncDone else { return }
        let current = Dictionary(uniqueKeysWithValues: TimerManager.shared.syncableWire().map { ($0.id, $0) })
        let changed = current.values.filter { w in
            guard let old = lastSent[w.id] else { return true }
            return !old.sameContent(w)
        }
        // 历史被 500 条上限裁掉的不算删除，只有未完成的消失才是用户删除
        let removed = lastSent.values.filter { current[$0.id] == nil && $0.state != "completed" }
        guard !changed.isEmpty || !removed.isEmpty else { return }
        // 本批次里「服务端还没见过」的 id：若被 403 拒绝，这些新建要从本地撤掉，
        // 否则改客户端绕过本地拦截、或断网攒一批再联网，都能把超额数据留在本地白用。
        let newIds = Set(changed.filter { lastSent[$0.id] == nil }.map(\.id))
        for w in changed { lastSent[w.id] = w }
        for w in removed { lastSent[w.id] = nil }
        Task {
            do {
                if !changed.isEmpty {
                    // 服务端在响应里回传当天剩余额度，作为 quota 的唯一校准来源
                    let data = try await account.request("POST", "/api/timers", body: BulkBody(timers: changed))
                    Entitlements.shared.applyIfPresent(data)
                }
                for w in removed { _ = try await account.request("DELETE", "/api/timers/\(w.id)") }
                lastSyncAt = Date()
            } catch {
                // 403 QUOTA_EXCEEDED：多设备竞态导致超额，按服务端的 quota 纠正并提示升级
                if let e = error as? AccountService.APIError, e.status == 403, let data = e.data {
                    Entitlements.shared.applyIfPresent(data)
                    TimerManager.shared.lastMessage = e.message
                    // 服务端为准：被拒绝的本批新建项不能留在本地
                    for id in newIds {
                        if let uuid = UUID(uuidString: id) {
                            TimerManager.shared.applyRemoteDelete(id: uuid)
                        }
                    }
                    NotificationCenter.default.post(name: .anchorRequireUpgrade, object: nil)
                }
                // 失败：撤销「已发送」标记，下次变更 / 重连时重试
                for w in changed { lastSent[w.id] = nil }
                for w in removed { lastSent[w.id] = w }
            }
        }
    }
}
