import SwiftUI
import AppKit

/// 会员弹窗：四档套餐由服务端下发，点购买直接创建支付宝订单并打开浏览器，
/// 支付完成后轮询订单状态，成功即刷新权益并关闭。价格与权益全部以服务端为准。
struct ProPaywallView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) var dismiss
    @ObservedObject private var entitlements = Entitlements.shared

    struct Plan: Decodable, Identifiable {
        let key: String
        let priceCents: Int
        let title: String
        let period: String
        let plan: String
        var id: String { key }
    }

    @State private var plans: [Plan] = []
    @State private var selected = "lifetime"
    @State private var busy = false
    @State private var message: String?
    @State private var polling: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            AppGlyph(size: 56)
            Text("Anchor PRO").font(.title2.bold())
                .padding(.top, 8)
            Text("Unlimited active reminders and full history. Cloud sync stays free for everyone.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 4)

            if plans.isEmpty {
                ProgressView().padding(.top, 28)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10)],
                          spacing: 10) {
                    ForEach(plans) { plan in
                        planCard(plan)
                    }
                }
                .padding(.top, 16)
            }

            if let message {
                Text(verbatim: message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }

            HStack(spacing: 10) {
                Button("Continue on the Web") { openWebsite() }
                Button(busy ? "Waiting for payment…" : "Pay with Alipay") { buy() }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || plans.isEmpty)
                if entitlements.isPro {
                    Text("PRO unlocked").font(.caption).foregroundStyle(.green)
                }
            }
            .padding(.top, 14)

            Text("Payment is handled by Alipay. Your plan activates automatically after payment.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.top, 10)
        }
        .padding(24)
        .frame(width: 500, height: 540)
        .task { await loadPlans() }
        .onDisappear { polling?.cancel() }
        // 不管是本机轮询还是别的设备付款，只要权益变成 PRO 就自动收掉弹窗
        .onChange(of: entitlements.isPro) { _, pro in
            guard pro else { return }
            polling?.cancel()
            busy = false
            dismiss()
        }
    }

    private func planCard(_ plan: Plan) -> some View {
        Button {
            selected = plan.key
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: plan.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                Text(verbatim: "¥" + priceText(plan.priceCents))
                    .font(.system(size: 20, weight: .bold))
                Text(verbatim: periodText(plan.period))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected == plan.key ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected == plan.key ? Color.accentColor.opacity(0.70) : Color.primary.opacity(0.10),
                            lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func loadPlans() async {
        guard let data = try? await AccountService.shared.request("GET", "/api/billing/plans") else { return }
        struct Response: Decodable { let plans: [Plan] }
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return }
        plans = r.plans
        if !plans.contains(where: { $0.key == selected }) {
            selected = plans.first?.key ?? selected
        }
    }

    private func buy() {
        guard !busy else { return }
        busy = true
        message = nil
        Task {
            struct Body: Encodable { let plan: String }
            struct Order: Decodable { let id: String; let status: String }
            struct Response: Decodable { let order: Order; let payUrl: String }
            do {
                let data = try await AccountService.shared.request("POST", "/api/billing/orders", body: Body(plan: selected))
                let r = try JSONDecoder().decode(Response.self, from: data)
                if let url = URL(string: r.payUrl) { NSWorkspace.shared.open(url) }
                startPolling(orderId: r.order.id)
            } catch {
                message = error.localizedDescription
                busy = false
            }
        }
    }

    /// 轮询订单：异步通知到不了本地时，服务端会主动查单兜底。
    private func startPolling(orderId: String) {
        polling?.cancel()
        polling = Task {
            for _ in 0..<40 {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                struct Response: Decodable {
                    struct Order: Decodable { let status: String }
                    let order: Order
                }
                if let data = try? await AccountService.shared.request("GET", "/api/billing/orders/\(orderId)"),
                   let r = try? JSONDecoder().decode(Response.self, from: data) {
                    if r.order.status == "paid" {
                        await entitlements.refresh()
                        busy = false
                        dismiss()
                        return
                    }
                }
            }
            busy = false
            message = L("Payment not confirmed yet. Please try Sync in a moment.")
        }
    }

    private func priceText(_ cents: Int) -> String {
        let value = Double(cents) / 100
        return value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value)
    }

    private func periodText(_ period: String) -> String {
        switch period {
        case "month": return L("/ month")
        case "year": return L("/ year")
        default: return L("one-time")
        }
    }

    private func openWebsite() {
        NSWorkspace.shared.open(AppLinks.website)
    }
}
