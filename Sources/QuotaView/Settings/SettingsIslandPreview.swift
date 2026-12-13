import AppKit
import QuotaViewCore
import SwiftUI

/// Bundled wallpaper and fallback artwork for unavailable Metal renderers.
private enum SettingsIslandPreviewAssets {
    static var bundle: Bundle {
        #if SWIFT_PACKAGE
        Bundle.module
        #else
        Bundle.main
        #endif
    }

    static func image(_ name: String) -> Image {
        Image("SettingsIslandPreview" + name, bundle: bundle)
    }

    static func effectName(_ effect: AppPreferences.CodexActivityProgressEffect) -> String {
        switch effect {
        case .stateSmoke: "StateSmoke"
        case .dropField: "QuantumNoise"
        case .sloshFlow: "LiquidWave"
        }
    }
}

private enum SettingsPreviewContour {
    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 20, style: .continuous) }
}

// The main card and effect thumbnails share the bounded 24 fps renderer.
private struct SettingsLiveEffectPreview: NSViewRepresentable {
    let effect: AppPreferences.CodexActivityProgressEffect
    var cornerRadius: CGFloat = IslandBoardLayout.rowRadius
    var progressFraction: Double = CodexActivityStateSmokeContract.previewProgressFraction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeNSView(context: Context) -> CodexActivityStateSmokePreviewHostView {
        CodexActivityStateSmokePreviewHostView(effect: effect, progressFraction: progressFraction)
    }
    func updateNSView(_ view: CodexActivityStateSmokePreviewHostView, context: Context) {
        view.update(effect: effect, reduceMotion: reduceMotion, cornerRadius: cornerRadius,
                    progressFraction: progressFraction)
        if !view.isRendererAvailable {
            view.setFallbackImage(SettingsIslandPreviewAssets.bundle.image(forResource:
                "SettingsIslandPreview" + SettingsIslandPreviewAssets.effectName(effect)))
        }
    }
    static func dismantleNSView(_ view: CodexActivityStateSmokePreviewHostView, coordinator: ()) {
        view.stop()
    }
}

/// Abstract Light / Dark / Auto thumbnails depicting a minimalist cropped window.
struct SettingsGlassAppearanceThumbnail: View {
    let appearance: AppPreferences.IslandGlassAppearance
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        ZStack {
            if appearance == .automatic {
                abstractWindowTile(dark: false).mask {
                    HStack(spacing: 0) { Rectangle(); Color.clear }
                }
                abstractWindowTile(dark: true).mask {
                    HStack(spacing: 0) { Color.clear; Rectangle() }
                }
            } else {
                abstractWindowTile(dark: appearance == .dark)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08),
                lineWidth: 0.5
            )
        }
        .accessibilityHidden(true)
    }

    private func abstractWindowTile(dark: Bool) -> some View {
        GeometryReader { geometry in
            let w = max(1, geometry.size.width)
            let h = max(1, geometry.size.height)
            let insetX = max(12, w * 0.14)
            let insetY = max(9, h * 0.18)
            let windowShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

            let canvasColors: [Color] = dark
                ? [Color(white: 0.245), Color(white: 0.205)]
                : [Color(white: 0.93), Color(white: 0.89)]
            let titlebarFill = dark ? Color(white: 0.155) : Color(white: 0.965)
            let bodyFill = dark ? Color(white: 0.115) : Color.white
            let windowRim = dark ? Color.white.opacity(0.06) : Color.black.opacity(0.06)
            let hairline = dark ? Color.white.opacity(0.07) : Color.black.opacity(0.06)
            let dotFill = dark ? Color.white.opacity(0.28) : Color.black.opacity(0.20)
            let primaryBarFill = dark ? Color.white.opacity(0.32) : Color.black.opacity(0.20)
            let secondaryBarFill = dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10)

            ZStack(alignment: .topLeading) {
                LinearGradient(colors: canvasColors, startPoint: .top, endPoint: .bottom)

                // Oversized minimalist window cropped cleanly past the right and bottom edges.
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 3.5) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle()
                                .fill(dotFill)
                                .frame(width: 4, height: 4)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 8)
                    .frame(height: 15)
                    .background(titlebarFill)

                    Rectangle()
                        .fill(hairline)
                        .frame(height: 0.5)

                    VStack(alignment: .leading, spacing: 5) {
                        Capsule()
                            .fill(primaryBarFill)
                            .frame(width: 34, height: 4.5)
                        Capsule()
                            .fill(secondaryBarFill)
                            .frame(width: 22, height: 3.5)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 8)
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(bodyFill)
                }
                .frame(width: w + 16, height: h + 16, alignment: .topLeading)
                .clipShape(windowShape)
                .overlay {
                    windowShape.strokeBorder(windowRim, lineWidth: 0.5)
                }
                .shadow(color: Color.black.opacity(dark ? 0.34 : 0.10), radius: dark ? 5 : 4, y: 1.5)
                .offset(x: insetX, y: insetY)
            }
            .frame(width: w, height: h)
            .clipped()
        }
    }
}

private struct SettingsPreviewWallpaperTone: ViewModifier {
    @Environment(\.islandGlassColorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(scheme == .dark ? Color.black.opacity(0.42) : Color.white.opacity(0.14))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: scheme)
    }
}

/// Settings illustration with native materials, image wallpaper and one live task effect.
/// It has no task store, lifecycle timers or request handles.
struct SettingsIslandPreview: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject var preferences: AppPreferences
    let expandedWidth: CGFloat
    let maximumExpandedWidth: CGFloat
    private var copy: AppCopy { preferences.copy }
    private let secondary = Color(white: 133.0 / 255)
    private var previewHeight: CGFloat { IslandBoardLayout.headerHeight + IslandBoardLayout.rowHeight + IslandBoardLayout.listVerticalInset * 2 + IslandChromeMetrics.footerHeight }
    // Map the effective production width to the existing 510 pt illustration.
    // Reflow its content rather than scaling text, icons or the desktop backdrop.
    private var islandWidth: CGFloat { 510 * min(1, expandedWidth / max(1, maximumExpandedWidth)) }
    private var taskTitle: String {
        preferences.codexIslandPrivacy ? copy.text("Codex 任务", "Codex task")
            : copy.text("整理项目资料", "Organize project notes")
    }
    private var taskOperation: String {
        // Keep the privacy preview explicit instead of leaving an empty field.
        preferences.codexIslandPrivacy ? copy.text("内容已隐藏", "Content hidden")
            : copy.text("汇总文档，准备更新说明", "Summarizing notes for release")
    }
    private var accessibilityValue: String {
        let effect = preferences.codexActivityProgressEffect.displayName
        let privacy = preferences.codexIslandPrivacy
            ? copy.text("隐私模式已开启", "Privacy mode is on")
            : copy.text("隐私模式已关闭", "Privacy mode is off")
        let width = copy.text("展开宽度 \(Int(expandedWidth)) pt", "Expanded width \(Int(expandedWidth)) pt")
        return [copy.named(effect.simplifiedChinese, effect.english), privacy, width].joined(separator: ", ")
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                SettingsIslandPreviewAssets.image("Wallpaper")
                    .resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .modifier(SettingsPreviewWallpaperTone())
                    .clipShape(SettingsPreviewContour.shape)
                VStack(spacing: 0) {
                    header
                    taskCard.padding(.horizontal, IslandBoardLayout.listInset).padding(.vertical, IslandBoardLayout.listVerticalInset)
                    footer
                }
                .frame(width: islandWidth, height: previewHeight, alignment: .top)
                .background(alignment: .top) {
                    // Share the toolbar/card height budget so the footer stays inside the shell.
                    previewBackdrop
                        .environment(\.colorScheme, .dark)
                        .frame(width: islandWidth, height: previewHeight)
                }
                if preferences.islandFloatingUsageEnabled && !preferences.codexIslandPrivacy {
                    // Fixed dual-period illustration; weekly sample matches the preview header.
                    // Never reads account data and never injects into the live island.
                    IslandUsageCapsuleContent(periods: [
                        .init(copy.text("5小时", "5h"), 72, Date(timeIntervalSince1970: 3 * 3600 + 20 * 60)),
                        .init(copy.text("周额度", "Weekly"), 46, Date(timeIntervalSince1970: 4 * 86400))
                    ], english: preferences.resolvedLanguage.usesLatinLayout,
                       now: Date(timeIntervalSince1970: 0), glassTint: preferences.islandGlassTint)
                    .modifier(IslandGlassColorScheme())
                    .padding(.top, previewHeight + 8)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .clipShape(SettingsPreviewContour.shape)
        }
        .environment(\.islandLiquidGlassEnabled, preferences.islandMaterial == .liquidGlass)
        .environment(\.islandGlassColorScheme, .dark)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(copy.text("灵动岛外观预览", "Island appearance preview"))
        .accessibilityValue(accessibilityValue)
        .transaction { $0.animation = nil }
    }

    @ViewBuilder private var previewBackdrop: some View {
        if preferences.islandMaterial == .classic || reduceTransparency {
            IslandNotchShape(bottomRadius: 26).fill(.black)
        } else {
            IslandLiquidGlassShell(
                size: CGSize(width: islandWidth, height: previewHeight),
                bottomRadius: 26,
                degree: preferences.islandGlassDegree,
                tint: preferences.islandGlassTint
            )
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                IslandQuotaRing(remainingPercent: 46)
                Text(copy.text("46% · 4 天", "46% · 4 d"))
                    .font(IslandChromeMetrics.font).foregroundStyle(.white).fixedSize()
            }
            .padding(.leading, IslandChromeMetrics.quotaRingLeadingInset)
            .padding(.trailing, IslandChromeMetrics.labelInset).frame(height: IslandChromeMetrics.buttonSize)
            .islandGlass(Capsule(), tint: .white.opacity(0.04), clearSurface: true)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                icon("pin")
                icon("chevron.up")
            }
            .islandGlassGroup(spacing: 8)
            .frame(height: IslandChromeMetrics.buttonSize)
        }
        .padding(.horizontal, IslandChromeMetrics.horizontalInset)
        .frame(height: IslandBoardLayout.headerHeight)
    }

    private var taskCard: some View {
        let appearance = IslandTaskCardAppearance(visualState: .working, hovered: false, selected: true)
        return VStack(spacing: IslandBoardLayout.lineGap) {
            HStack(spacing: 6) {
                Text(taskTitle)
                    .font(.system(size: IslandBoardLayout.titleFont, weight: .semibold))
                    .foregroundStyle(.white)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                if preferences.cardShowsModel {
                    Text("6 Sol · High")
                        .font(.system(size: IslandBoardLayout.metadataFont, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.58))
                        .fixedSize()
                    if preferences.cardShowsDuration {
                        Rectangle().fill(Color.white.opacity(0.20)).frame(width: 1, height: 9)
                    }
                }
                if preferences.cardShowsDuration {
                    Text("2m")
                        .font(.system(size: IslandBoardLayout.metadataFont, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.52))
                        .fixedSize()
                }
                Image(systemName: "archivebox").font(.system(size: 12, weight: .medium))
                    .frame(width: 16, height: 16, alignment: .topLeading)
            }
            .frame(height: IslandBoardLayout.textRowHeight)
            HStack(spacing: 8) {
                Text(copy.text("工作中", "Working"))
                    .font(.system(size: IslandBoardLayout.operationFont, weight: .semibold)).foregroundStyle(IslandBoardStyle.statusColor(.working)).fixedSize()
                Text("·").font(.system(size: IslandBoardLayout.operationFont, weight: .medium)).foregroundStyle(Color.white.opacity(0.38))
                Text(taskOperation)
                    .font(.system(size: IslandBoardLayout.operationFont, weight: .regular))
                    .foregroundStyle(Color(nsColor: IslandBoardStyle.runningDetailInk))
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                if preferences.cardShowsOutputRate || preferences.cardShowsTokens {
                    HStack(spacing: 5) {
                        if preferences.cardShowsOutputRate {
                            HStack(spacing: 4) {
                                Image(systemName: "hare.circle.fill")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.60))
                                Text("34 tok/s")
                            }
                            if preferences.cardShowsTokens {
                                Rectangle().fill(Color.white.opacity(0.20)).frame(width: 1, height: 9)
                            }
                        }
                        if preferences.cardShowsTokens { Text("128K tok") }
                    }
                    .font(.system(size: IslandBoardLayout.metadataFont, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.56))
                    .fixedSize()
                }
            }
            .frame(height: IslandBoardLayout.textRowHeight)
        }
        .lineLimit(1)
        .foregroundStyle(secondary)
        .padding(IslandBoardLayout.contentInset)
        .frame(width: max(0, islandWidth - 2 * IslandBoardLayout.listInset),
               height: IslandBoardLayout.rowHeight)
        .background {
            GeometryReader { geometry in
                SettingsLiveEffectPreview(effect: preferences.codexActivityProgressEffect)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipShape(IslandBoardLayout.rowShape)
            }
        }
        .islandTaskCardGlass(appearance)
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(copy.text("1 个会话", "1 session")).fixedSize().modifier(IslandGlassTextShadow())
                .padding(.leading, IslandChromeMetrics.labelInset)
            Spacer(minLength: 0)
            Text(copy.text("1 工作中", "1 working")).fixedSize().modifier(IslandGlassTextShadow())
            HStack(spacing: 8) {
                icon("arrow.clockwise")
                icon("gearshape")
            }.islandGlassGroup(spacing: 8)
        }
        .font(IslandChromeMetrics.font).modifier(IslandGlassForeground())
        .frame(height: IslandChromeMetrics.buttonSize)
        .padding(.horizontal, IslandChromeMetrics.horizontalInset)
        .padding(.bottom, IslandChromeMetrics.bottomInset)
        .modifier(IslandGlassColorScheme())
    }

    private func icon(_ name: String) -> some View {
        Button {} label: {
            Image(systemName: name).font(IslandChromeMetrics.iconFont)
                .frame(width: IslandChromeMetrics.buttonSize, height: IslandChromeMetrics.buttonSize)
        }.buttonStyle(IslandUtilityButtonStyle())
    }

}
private struct SettingsIslandNavigationButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Capsule(style: .continuous)
                .fill(Color.primary.opacity(configuration.isPressed ? 0.10 : hovered ? 0.06 : 0)))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .onHover { hovered = $0 }
            .onDisappear { hovered = false }
    }
}

private enum SettingsIllustrationPalette {
    static let secondary = Color.white.opacity(0.80)
    static let shadow = Color.black.opacity(0.24)
}

enum SettingsEffectPreviewMetrics {
    static let previewCornerRadius = IslandBoardLayout.rowRadius
    static let inset: CGFloat = 3
    static let outerCornerRadius = previewCornerRadius + inset
    static let height: CGFloat = 44
}

struct SettingsEffectOptionStyle: ButtonStyle {
    let effect: AppPreferences.CodexActivityProgressEffect
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    // Calibrate each shader's front parameter on the compact 44 pt swatch so all
    // three live previews visually occupy ~60% of the tile width consistently.
    private static func thumbnailProgress(for effect: AppPreferences.CodexActivityProgressEffect) -> Double {
        switch effect {
        case .stateSmoke: 0.45
        case .dropField: 0.64
        case .sloshFlow: 0.60
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let appearance = IslandTaskCardAppearance(
            visualState: .working,
            hovered: hovered,
            selected: true
        )
        VStack(spacing: 5) {
            Color.clear
                .frame(height: SettingsEffectPreviewMetrics.height)
                .background {
                    GeometryReader { geometry in
                        SettingsLiveEffectPreview(
                            effect: effect,
                            cornerRadius: SettingsEffectPreviewMetrics.previewCornerRadius,
                            progressFraction: Self.thumbnailProgress(for: effect)
                        )
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipShape(IslandBoardLayout.rowShape)
                    }
                }
                .islandTaskCardGlass(appearance)
                .environment(\.colorScheme, .dark)
                .environment(\.islandGlassColorScheme, .dark)
                // The effect thumbnails keep their glass finish across island material choices.
                .environment(\.islandGlassActive, true)
                .environment(\.islandLiquidGlassEnabled, true)
                .padding(SettingsEffectPreviewMetrics.inset)
                .background(Color.primary.opacity(configuration.isPressed ? 0.10 : hovered ? 0.06 : 0.025),
                            in: RoundedRectangle(cornerRadius: SettingsEffectPreviewMetrics.outerCornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: SettingsEffectPreviewMetrics.outerCornerRadius, style: .continuous)
                        .strokeBorder(selected ? Color(nsColor: .controlAccentColor) : .clear, lineWidth: 2)
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            configuration.label.font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? .primary : .secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .onHover { hovered = $0 }.onDisappear { hovered = false }
    }
}
