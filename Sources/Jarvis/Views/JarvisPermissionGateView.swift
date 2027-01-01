import AppKit
import SwiftUI

struct JarvisTaskPermissionOverlay: View {
    @Environment(AppModel.self) private var app
    let prompt: JarvisTaskPermissionPrompt

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.16))
                .ignoresSafeArea()
                .contentShape(Rectangle())

            VStack(spacing: JarvisSpacing.sectionGap) {
                Image(systemName: prompt.permission.systemImage)
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(Color.jarvisAccent)
                    .frame(width: 108, height: 84)
                    .background(Color.jarvisAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 20))

                VStack(spacing: JarvisSpacing.controlGap) {
                    Text(prompt.title)
                        .font(JarvisTypography.pageTitle)
                        .multilineTextAlignment(.center)
                    Text(prompt.message)
                        .font(JarvisTypography.secondary)
                        .foregroundStyle(Color.jarvisTextSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: JarvisSpacing.itemGap) {
                    Button("获取权限") {
                        app.handleTaskPermissionPromptAction()
                    }
                    .buttonStyle(PermissionCapsuleButtonStyle(isPrimary: true))
                    .frame(maxWidth: .infinity)

                    Button("暂不") {
                        app.dismissTaskPermissionPrompt()
                    }
                    .buttonStyle(PermissionCapsuleButtonStyle(isPrimary: false))
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(JarvisSpacing.pageInset)
            .frame(width: 440)
            .jarvisGlass(cornerRadius: 24, interactive: false)
            .shadow(color: Color.black.opacity(0.16), radius: 32, y: 14)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(prompt.title)
    }
}

private struct PermissionCapsuleButtonStyle: ButtonStyle {
    let isPrimary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(JarvisTypography.bodyEmphasis)
            .foregroundStyle(isPrimary ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background {
                Capsule(style: .continuous)
                    .fill(isPrimary ? Color.jarvisAccent : Color.jarvisInsetSurface)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(isPrimary ? Color.clear : Color.primary.opacity(0.08), lineWidth: 1)
            }
            .jarvisButtonShadow()
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

struct JarvisPermissionList: View {
    var body: some View {
        VStack(spacing: JarvisSpacing.itemGap) {
            ForEach(JarvisRequiredPermission.allCases) { permission in
                if permission != JarvisRequiredPermission.allCases.first {
                    Divider()
                }
                JarvisPermissionSettingsRow(permission: permission)
            }
        }
    }
}

private struct JarvisPermissionSettingsRow: View {
    @Environment(AppModel.self) private var app
    let permission: JarvisRequiredPermission

    var body: some View {
        let isGranted = app.isRequiredPermissionGranted(permission)
        return HStack(spacing: JarvisSpacing.itemGap) {
            HStack(spacing: JarvisSpacing.controlGap) {
                Text(permission.title)
                    .font(SettingsTypography.itemTitle)
                    .foregroundStyle(Color.primary)
                Image(systemName: isGranted ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isGranted ? Color.green : Color.jarvisTextSecondary)
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(isGranted ? "已开启" : "未开启")
            Spacer(minLength: 8)
            Button(isGranted ? "关闭" : "获取") {
                if isGranted {
                    if JarvisPrivacyPermissionAccess.openSettings(for: permission.privacyPermission) {
                        app.showToast("请在系统设置中关闭\(permission.title)权限")
                    } else {
                        app.showToast("无法打开系统设置，请前往隐私与安全性关闭\(permission.title)权限")
                    }
                } else {
                    app.requestRequiredPermission(permission)
                }
            }
            .buttonStyle(JarvisSecondaryButtonStyle())
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel("\(isGranted ? "关闭" : "获取")\(permission.title)权限")
            .help(isGranted ? "前往系统设置关闭\(permission.title)权限" : "获取\(permission.title)权限")
        }
        .frame(maxWidth: .infinity, minHeight: SettingsFormMetrics.controlHeight, alignment: .leading)
        .accessibilityElement(children: .contain)
        .animation(JarvisMotion.selection, value: isGranted)
    }
}
