import SwiftUI
import AppKit

/// 会员弹窗。账号 / 内购上线前先由网站承接，套餐卡片只做选择占位。
struct ProPaywallView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) var dismiss
    @State private var selected: MembershipPlan = .lifetimePro

    var body: some View {
        VStack(spacing: 0) {
            AppGlyph(size: 56)
            Text("Anchor PRO").font(.title2.bold())
                .padding(.top, 8)
            Text("Unlimited reminders, full history and every advanced feature.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 4)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)],
                      spacing: 10) {
                ForEach(MembershipPlan.allCases) { plan in
                    planCard(plan)
                }
            }
            .padding(.top, 16)

            Text("Account login and in-app purchase are coming soon. Plans can be activated on our website for now.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)

            HStack(spacing: 10) {
                Button("Restore Purchases") { openWebsite() }
                Button("Continue on the Web") { openWebsite() }
                    .buttonStyle(.borderedProminent)
                if settings.isPro {
                    Text("PRO unlocked")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
            .padding(.top, 14)

            #if DEBUG
            // 正式构建不出现：账号 / 支付上线前只用于本地调试
            Button("Unlock locally (debug)") {
                settings.isPro = true
                dismiss()
            }
            .buttonStyle(.plain)
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .padding(.top, 10)
            #endif
        }
        .padding(24)
        .frame(width: 470, height: 520)
    }

    private func planCard(_ plan: MembershipPlan) -> some View {
        Button { selected = plan } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plan.title)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 4)
                    if let badge = plan.badge {
                        Text(badge)
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    }
                }
                Text(plan.price)
                    .font(.system(size: 20, weight: .bold))
                Text(plan.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected == plan
                          ? Color.accentColor.opacity(0.12)
                          : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected == plan
                            ? Color.accentColor.opacity(0.70)
                            : Color.primary.opacity(0.10),
                            lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func openWebsite() {
        NSWorkspace.shared.open(AppLinks.website)
    }
}