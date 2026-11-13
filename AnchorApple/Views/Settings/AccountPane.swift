import SwiftUI
import AppKit

/// 账号页：账号密码登录 / 邮箱验证码注册；登录后显示同步状态。
struct AccountPane: View {
    @ObservedObject private var account = AccountService.shared
    @ObservedObject private var sync = SyncService.shared
    @ObservedObject private var entitlements = Entitlements.shared
    @State private var username = ""
    @State private var password = ""
    @State private var email = ""
    @State private var code = ""
    @State private var registering = false
    @State private var phone = ""

    var body: some View {
        Form {
            if let user = account.user, account.isSignedIn {
                signedIn(user)
            } else {
                signInForm
            }
        }
        .onAppear { phone = account.user?.phone ?? "" }
    }

    @ViewBuilder
    private var signInForm: some View {
        Section {
            TextField("Username", text: $username)
                .textContentType(.username)
            SecureField("Password", text: $password)
                .textContentType(registering ? .newPassword : .password)
                .onSubmit(submit)
            if registering {
                TextField("Email", text: $email)
                    .textContentType(.emailAddress)
                HStack(spacing: 8) {
                    TextField("6-digit code", text: $code)
                        .onChange(of: code) { _, newValue in
                            code = String(newValue.filter { $0.isNumber }.prefix(6))
                        }
                    Button(account.sendingCode ? "Sending…" : "Send code") {
                        Task { await account.sendEmailCode(email: email) }
                    }
                    .disabled(account.sendingCode)
                }
                if let info = account.infoMessage {
                    Text(verbatim: info).foregroundStyle(.green).font(.callout)
                }
            }
            if let message = account.errorMessage {
                Text(verbatim: message).foregroundStyle(.red).font(.callout)
            }
            HStack {
                // 明确的注册入口：点它切到「邮箱验证码注册」表单
                Button(registering ? "I already have an account" : "Create an account") {
                    registering.toggle()
                    account.errorMessage = nil
                    account.infoMessage = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
                if account.busy { ProgressView().controlSize(.small) }
                Button(registering ? "Sign Up" : "Sign In", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(account.busy)
            }
        } header: {
            Text(registering ? "Create an account" : "Sign In")
        } footer: {
            Text(registering
                 ? "A verification code will be sent to your email. New accounts require email verification. Login stays valid for 7 days of inactivity."
                 : "An account is required to create reminders. Sign in to sync across Mac and Windows; the free plan allows 5 new reminders per day.")
        }
    }

    @ViewBuilder
    private func signedIn(_ user: AccountService.User) -> some View {
        Section {
            LabeledContent {
                Button("Sign Out") { Task { await account.signOut() } }
                    .controlSize(.small)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: user.nickname.isEmpty ? user.username : user.nickname).font(.headline)
                    Text("Signed in as \(user.username)").font(.caption).foregroundStyle(.secondary)
                }
            }
            LabeledContent("Sync Status") {
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                    Text(statusText)
                    Button("Sync Now") { sync.syncNow() }.controlSize(.small)
                }
            }
            LabeledContent("Plan") {
                Text(verbatim: entitlements.isPro
                     ? L("PRO — unlimited")
                     : L("Free — %lld active reminders", entitlements.freeActiveLimit))
            }
            LabeledContent("Phone") {
                HStack(spacing: 8) {
                    TextField("Optional", text: $phone)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                    Button("Save") { Task { await account.updatePhone(phone) } }
                        .controlSize(.small)
                        .disabled(phone == (account.user?.phone ?? ""))
                }
            }
            Button("Open Web Console") {
                if let base = account.baseURL {
                    NSWorkspace.shared.open(base.appendingPathComponent("console"))
                }
            }
            .buttonStyle(.link)
        }
    }

    private var statusColor: Color {
        switch sync.status { case .connected: .green; case .connecting: .orange; case .offline: .secondary }
    }
    private var statusText: LocalizedStringKey {
        switch sync.status {
        case .connected: "Realtime sync connected"
        case .connecting: "Connecting…"
        case .offline: "Not connected"
        }
    }

    private func submit() {
        let u = username, p = password, r = registering, e = email, c = code
        Task {
            await account.signIn(username: u, password: p, register: r, email: e, code: c)
            if account.isSignedIn { password = ""; code = "" }
        }
    }
}
