import Foundation
import SwiftUI
import Combine

/// 账号（账号密码登录 + 注册邮箱验证码）。登录态 = 后端签发的会话 token，保存在 UserDefaults。
/// 会话有效期由服务端统一按「最后一次活动起 7 天」滑动续期，Mac / Windows / Web 三端一致，客户端无需刷新 token。
@MainActor
final class AccountService: ObservableObject {
    static let shared = AccountService()

    struct User: Codable, Equatable {
        var id: Int
        var username: String
        var nickname: String
        var email: String?
        var phone: String?
        var role: String
    }

    @Published private(set) var user: User?
    @Published var busy = false
    @Published var sendingCode = false
    @Published var errorMessage: String?
    @Published var infoMessage: String?

    private enum Keys {
        static let token = "account.token"
        static let user = "account.user"
        static let clientId = "account.clientId"
        static let server = "account.server"
    }

    /// 本机唯一标识：服务端广播时据此不回显给发起端。
    let clientId: String
    private(set) var token: String?
    /// 签发 token 的后端。Debug（局域网开发机）与 Release（正式域名）共用同一份
    /// UserDefaults，登录态必须按后端隔离：否则在另一个后端上跑一次拿到 401，
    /// 就会把原后端的 token 当成过期清掉，切回来又要重新登录。
    private var sessionServer: String?

    var isSignedIn: Bool { user != nil && token != nil && sessionServer == serverURL }

    private init() {
        let d = UserDefaults.standard
        if let id = d.string(forKey: Keys.clientId) {
            clientId = id
        } else {
            clientId = "mac-" + UUID().uuidString.lowercased()
            d.set(clientId, forKey: Keys.clientId)
        }
        token = d.string(forKey: Keys.token)
        if let data = d.data(forKey: Keys.user), let u = try? JSONDecoder().decode(User.self, from: data) {
            user = u
        }
        // 老版本没记录签发后端：有 token 就视为当前后端签发的，并写回。
        // 只放内存的话，下次启动又回到「未记录」，Debug（局域网）构建会把正式 token
        // 发给开发机拿到 401，再把它当成过期清掉。
        if let s = d.string(forKey: Keys.server) {
            sessionServer = s
        } else if token != nil {
            sessionServer = serverURL
            d.set(serverURL, forKey: Keys.server)
        }
    }

    /// 服务器地址固定：开发环境（Debug）用局域网开发机，生产环境（Release）用正式域名。
    #if DEBUG
    let serverURL = "http://192.168.31.110:8000"
    #else
    let serverURL = "https://hostbox.virtheart.com"
    #endif

    var baseURL: URL? {
        var s = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return URL(string: s)
    }

    // MARK: - HTTP

    struct APIError: LocalizedError {
        let status: Int
        let message: String
        /// 错误响应体：403 QUOTA_EXCEEDED 时会带最新 quota
        var data: Data?
        var errorDescription: String? { message }
    }

    /// 带鉴权的 JSON 请求；非 2xx 抛 APIError。
    func request(_ method: String, _ path: String, body: Encodable? = nil) async throws -> Data {
        guard let base = baseURL, let url = URL(string: path, relativeTo: base) else {
            throw APIError(status: 0, message: "Invalid server address")
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = method
        req.setValue(clientId, forHTTPHeaderField: "X-Client-Id")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            if status == 401 && isSignedIn && path != "/api/auth/login" { clearSession() }
            throw APIError(status: status, message: msg ?? "HTTP \(status)", data: data)
        }
        return data
    }

    private struct AnyEncodable: Encodable {
        let value: Encodable
        init(_ v: Encodable) { value = v }
        func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
    }

    // MARK: - 登录 / 注册 / 退出

    private struct AuthBody: Encodable {
        let username: String
        let password: String
        let platform = "mac"
        let deviceName: String
        let email: String?
        let code: String?
    }
    private struct AuthResponse: Decodable {
        let token: String
        let user: User
        /// 登录 / 注册响应直接带回会员权益，登录后无需再请求一次 /me
        let entitlements: Entitlements.Payload?
    }

    /// 注册前发送邮箱验证码。三端共用 POST /api/auth/email-code。
    func sendEmailCode(email: String) async {
        errorMessage = nil
        infoMessage = nil
        let addr = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard addr.contains("@"), addr.contains("."), !addr.hasSuffix(".") else {
            errorMessage = "Please enter a valid email address"
            return
        }
        sendingCode = true
        defer { sendingCode = false }
        struct Body: Encodable { let email: String }
        struct CodeResponse: Decodable { let expiresIn: Int? }
        do {
            let data = try await request("POST", "/api/auth/email-code", body: Body(email: addr))
            let r = try? JSONDecoder().decode(CodeResponse.self, from: data)
            let minutes = (r?.expiresIn ?? 600) / 60
            infoMessage = "A 6-digit code was sent to \(addr). Valid for \(minutes) minutes."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signIn(username: String, password: String, register: Bool, email: String? = nil, code: String? = nil) async {
        errorMessage = nil
        infoMessage = nil
        let name = username.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !password.isEmpty else { errorMessage = L("Please enter username and password"); return }
        if register {
            guard password.count >= 8 else { errorMessage = L("Password must be at least 8 characters"); return }
            let addr = (email ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            guard addr.contains("@"), addr.contains(".") else { errorMessage = "Please enter a valid email address"; return }
            let c = (code ?? "").trimmingCharacters(in: .whitespaces)
            guard c.count == 6, c.allSatisfy({ $0.isNumber }) else { errorMessage = "Please enter the 6-digit email code"; return }
        }
        busy = true
        defer { busy = false }
        do {
            let body = AuthBody(
                username: name,
                password: password,
                deviceName: Host.current().localizedName ?? "Mac",
                email: register ? email?.trimmingCharacters(in: .whitespaces).lowercased() : nil,
                code: register ? code?.trimmingCharacters(in: .whitespaces) : nil
            )
            let data = try await request("POST", register ? "/api/auth/register" : "/api/auth/login", body: body)
            let r = try JSONDecoder().decode(AuthResponse.self, from: data)
            token = r.token
            user = r.user
            sessionServer = serverURL
            UserDefaults.standard.set(r.token, forKey: Keys.token)
            UserDefaults.standard.set(try? JSONEncoder().encode(r.user), forKey: Keys.user)
            UserDefaults.standard.set(serverURL, forKey: Keys.server)
            if let e = r.entitlements {
                Entitlements.shared.apply(e)
            } else {
                Task { await Entitlements.shared.refresh() }
            }
            SyncService.shared.start()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 绑定 / 修改 / 清空手机号（只做唯一约束，不做短信验证）。
    func updatePhone(_ phone: String) async {
        errorMessage = nil
        infoMessage = nil
        struct Body: Encodable { let phone: String }
        struct Response: Decodable { let user: User }
        do {
            let data = try await request("PATCH", "/api/auth/me", body: Body(phone: phone))
            let r = try JSONDecoder().decode(Response.self, from: data)
            user = r.user
            UserDefaults.standard.set(try? JSONEncoder().encode(r.user), forKey: Keys.user)
            infoMessage = phone.isEmpty ? L("Phone number removed") : L("Phone number saved")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 服务端通过 WebSocket 推来的账号快照（角色、昵称、手机号等）。
    /// 只接受同一个账号的同一次登录，避免退出后迟到的推送把旧账号写回来。
    func applyRemote(_ u: User) {
        guard let current = user, current.id == u.id, current != u else { return }
        user = u
        UserDefaults.standard.set(try? JSONEncoder().encode(u), forKey: Keys.user)
    }

    func signOut() async {
        _ = try? await request("POST", "/api/auth/logout")
        clearSession()
    }

    /// 本地清掉登录态并停止同步（本地数据保留）。
    func clearSession() {
        token = nil
        user = nil
        sessionServer = nil
        UserDefaults.standard.removeObject(forKey: Keys.token)
        UserDefaults.standard.removeObject(forKey: Keys.user)
        UserDefaults.standard.removeObject(forKey: Keys.server)
        SyncService.shared.stop()
        Entitlements.shared.clear()
    }
}
