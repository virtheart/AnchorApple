import SwiftUI
import AppKit

/// 关于页：App 信息 / 支持与反馈。
struct AboutPane: View {
    @EnvironmentObject var settings: AppSettings

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    AppGlyph(size: 72)
                    HStack(spacing: 8) {
                        Text("Anchor").font(.system(size: 22, weight: .bold))
                        Text(verbatim: settings.isPro ? "PRO" : "FREE")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.10)))
                    }
                    Text("Version \(appVersion)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("© 2026 Anchor. All Rights Reserved.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }

            Section {
                LabeledContent("Website") {
                    linkButton("Visit our Website") { NSWorkspace.shared.open(AppLinks.website) }
                }
                LabeledContent("Feedback") {
                    linkButton("App Review") { NSWorkspace.shared.open(AppLinks.website) }
                }
                LabeledContent("Contact") {
                    linkButton("Contact us") { NSWorkspace.shared.open(AppLinks.supportMail) }
                }
            } header: {
                Text("Support")
            } footer: {
                Text("We're a small team, and your support helps us grow. Enjoying the app? Leave a review and share your feedback or ideas by email.")
            }
        }
    }

    private func linkButton(_ title: LocalizedStringKey,
                            action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.link)
            .controlSize(.small)
    }
}