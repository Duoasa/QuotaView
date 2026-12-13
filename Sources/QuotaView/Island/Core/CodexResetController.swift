import Combine
import Foundation
import QuotaViewCore
import SwiftUI

@MainActor
final class CodexResetController: ObservableObject {
    @Published private(set) var ticketAnimationSerial: UInt64 = 0
    @Published private(set) var ticketDissolveInFlight = false
    @Published private(set) var ticketRefillInFlight = false
    @Published private(set) var ticketRefillStarted = false
    var ticketHidden: Bool { ticketRefillInFlight || (ticketDissolveInFlight && !ticketRefillStarted) }
    private var ticketDissolveTimeout: DispatchWorkItem?
    private var ticketRefillTimeout: DispatchWorkItem?
    func startTicketRefill(serial: UInt64) {
        guard serial == ticketAnimationSerial, ticketDissolveInFlight,
              !ticketRefillStarted else { return }
        // The page retains the same card at zero. Animate that presentation too;
        // this is only a visual handoff and never changes the account balance.
        // Keep the static face hidden while the incoming layer takes over.
        ticketRefillInFlight = true
        ticketRefillStarted = true
        let timeout = DispatchWorkItem { [weak self] in self?.finishTicketRefill(serial: serial) }
        ticketRefillTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: timeout)
    }
    func finishTicketDissolve(serial: UInt64, animateRefill: Bool = true) {
        guard serial == ticketAnimationSerial, ticketDissolveInFlight else { return }
        ticketDissolveTimeout?.cancel()
        ticketDissolveTimeout = nil
        // Fallback for a renderer that could not deliver the early handoff.
        // A completed overlapping refill must never start a second time.
        if animateRefill { startTicketRefill(serial: serial) }
        else { finishTicketRefill(serial: serial) }
        ticketDissolveInFlight = false
    }
    func finishTicketRefill(serial: UInt64) {
        guard serial == ticketAnimationSerial else { return }
        ticketRefillTimeout?.cancel()
        ticketRefillTimeout = nil
        ticketRefillInFlight = false
    }
    private func cancelTicketAnimations() {
        ticketDissolveTimeout?.cancel(); ticketDissolveTimeout = nil
        ticketRefillTimeout?.cancel(); ticketRefillTimeout = nil
        ticketDissolveInFlight = false
        ticketRefillInFlight = false
        ticketRefillStarted = false
    }
    enum Phase: Equatable {
        case idle, preparing, confirming(CodexResetPreparation), submitting
        case finished(CodexResetOutcome), failed(CodexResetError)
    }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var usageDisabled = false
    private var preferenceObservation: AnyCancellable?
    private let makeCoordinator: () -> CodexRateLimitResetCoordinator
    private let refresh: () async -> Void
    private let journalURL: URL
    private var coordinator: CodexRateLimitResetCoordinator?
    private var revision: UInt64 = 0
    var hasPendingAttempt: Bool { FileManager.default.fileExists(atPath: journalURL.path) }
    var busy: Bool { phase == .preparing || phase == .submitting || ticketDissolveInFlight || ticketRefillInFlight }

    static var defaultJournalURL: URL {
        let folder = Bundle.main.bundleIdentifier == "com.quotaview.development073" ? "QuotaView-073-Development" : "QuotaView"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folder).appendingPathComponent("pending-codex-reset.json")
    }

    init(journalURL: URL, makeCoordinator: @escaping () -> CodexRateLimitResetCoordinator,
         refresh: @escaping () async -> Void, preferences: AppPreferences? = nil) {
        self.journalURL = journalURL
        self.makeCoordinator = makeCoordinator
        self.refresh = refresh
        preferenceObservation = preferences?.$resetCreditUsageDisabled.removeDuplicates().sink { [weak self] disabled in
            self?.usageDisabled = disabled
            if disabled { self?.cancelConfirmation() }
        }
    }

    func prepare() async {
        guard !usageDisabled, !busy else { return }
        revision &+= 1
        let generation = revision
        phase = .preparing
        let service = makeCoordinator()
        coordinator = service
        do {
            let confirmation = try await service.prepare()
            guard generation == revision, !usageDisabled else { return }
            phase = .confirming(confirmation)
        } catch {
            guard generation == revision else { return }
            phase = .failed(error as? CodexResetError ?? .connectionFailed)
        }
    }

    func cancelConfirmation() {
        guard phase != .submitting else { return }
        cancelTicketAnimations()
        revision &+= 1
        coordinator = nil
        phase = .idle
    }

    func confirm() async {
        guard !usageDisabled, case .confirming(let preparation) = phase, let coordinator else { return }
        let generation = revision
        phase = .submitting
        let result: Phase
        do { result = .finished(try await coordinator.execute(preparation)) }
        catch { result = .failed(error as? CodexResetError ?? .outcomeUnknown) }
        // Server truth drives all surfaces. Never synthesize 100% or decrement
        // credits locally, including after an ambiguous response.
        await refresh()
        phase = result
        // Animate only a newly confirmed success, after server data refresh.
        // Unknown outcomes/retries must never imply another card was consumed.
        if generation == revision, phase == .finished(.reset), !usageDisabled {
            beginTicketDissolve()
        }
    }
    private func beginTicketDissolve() {
        ticketAnimationSerial &+= 1
        ticketRefillStarted = false
        ticketDissolveInFlight = true
        let serial = ticketAnimationSerial
        let timeout = DispatchWorkItem { [weak self] in self?.finishTicketDissolve(serial: serial) }
        ticketDissolveTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
    }
}

struct IslandCodexResetControls: View {
    @ObservedObject var controller: CodexResetController
    let data: IslandResetPageData
    let copy: AppCopy
    let isCurrent: Bool

    private var confirmation: (availableCount: Int, isRetry: Bool)? {
        switch controller.phase {
        case .confirming(let preparation): return (preparation.availableCount, preparation.isRetry)
        default: return nil
        }
    }

    private var captionColor: Color { Color.white.opacity(0.50) }

    var body: some View {
        VStack(spacing: 8) {
            if let preparation = confirmation {
                VStack(alignment: .leading, spacing: 12) {
                    Text(copy.text("确认额度重置", "Confirm quota reset"))
                        .font(AstaSans.semiBold(13.5))
                        .foregroundStyle(Color.white.opacity(0.98))
                    Text(preparation.isRetry
                        ? copy.text("上次提交结果未确认。将核对并重试同一次操作，不会改用另一张重置卡。", "The previous result is unknown. Retry the same operation without selecting another reset credit.")
                        : copy.text("将使用 1 次重置机会，重置符合条件的 Codex 用量周期。当前可用 \(preparation.availableCount) 次，操作无法撤销。", "Use one reset credit for eligible Codex usage windows. \(preparation.availableCount) available. This cannot be undone."))
                        .font(AstaSans.regular(12))
                        .lineSpacing(3)
                        .foregroundStyle(Color.white.opacity(0.70))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { controller.cancelConfirmation() } label: {
                            Text(copy.text("取消", "Cancel"))
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                        }
                        .buttonStyle(IslandResetActionButtonStyle(destructive: false))
                        Button {
                            Task { await controller.confirm() }
                        } label: {
                            Text(preparation.isRetry ? copy.text("确认重试", "Confirm retry") : copy.text("确认使用 1 次", "Use one reset"))
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                        }
                        .buttonStyle(IslandResetActionButtonStyle(destructive: true))
                        .disabled(controller.usageDisabled)
                    }
                    .font(AstaSans.semiBold(12.5))
                    .controlSize(.large)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .islandCardSurface(RoundedRectangle(cornerRadius: 14, style: .continuous),
                    fill: Color(white: 0.075, opacity: 0.72), solid: Color(white: 0.075))
            } else {
                Button {
                    Task { await controller.prepare() }
                } label: {
                    Text(actionTitle)
                        .font(AstaSans.semiBold(13.5))
                        .frame(maxWidth: .infinity)
                        .frame(height: IslandApprovalMetrics.buttonHeight)
                }
                .buttonStyle(IslandResetActionButtonStyle(destructive: true))
                .disabled(controller.usageDisabled || controller.busy || (!controller.hasPendingAttempt && (!data.canRequestReset || !isCurrent)))
                .accessibilityHint(copy.text("先检查重置卡，再由你确认使用。", "Checks reset credits before asking you to confirm."))
            }
            Text(caption)
                .font(AstaSans.regular(11))
                .lineSpacing(2)
                .foregroundStyle(captionColor)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actionTitle: String {
        if controller.usageDisabled && !controller.busy { return copy.text("重置卡使用已禁用", "Reset credit use disabled") }
        switch controller.phase {
        case .preparing: return copy.text("正在检查重置卡…", "Checking reset credits…")
        case .submitting: return copy.text("正在重置…", "Resetting…")
        default:
            if controller.hasPendingAttempt { return copy.text("核对上次重置", "Check previous reset") }
            return data.actionTitle(copy: copy)
        }
    }

    private var caption: String {
        if controller.usageDisabled && !controller.busy {
            let page = IslandSettingsPage.usage.title(copy)
            let section = copy.text("操作保护", "Action protection")
            return copy.text("设置 / \(page) / \(section)", "Settings / \(page) / \(section)")
        }
        switch controller.phase {
        case .finished(.reset), .finished(.alreadyRedeemed):
            return copy.text("重置已确认，额度以刷新结果为准。", "Reset confirmed. Quota follows the refreshed account data.")
        case .finished(.nothingToReset): return copy.text("当前没有符合条件的用量周期，未使用重置卡。", "No eligible usage window; no reset credit used.")
        case .finished(.noCredit): return copy.text("当前没有可用重置卡。", "No reset credits available.")
        case .failed(let error):
            switch error {
            case .disabledByPreference: return copy.text("重置卡使用已禁用，未提交操作。", "Reset credit use is disabled. No request was submitted.")
            case .signInRequired: return copy.text("请先在 Codex 登录 ChatGPT 账户。", "Sign in to a ChatGPT account in Codex first.")
            case .accountChanged: return copy.text("账户或重置卡已变化，请切回原账户后重试。", "The account or reset credit changed. Return to the original account and retry.")
            case .noCredit: return copy.text("当前没有可用重置卡。", "No reset credits available.")
            case .creditDetailsUnavailable: return copy.text("无法确认可用重置卡，请刷新或更新 Codex 后重试。", "Reset credit details are unavailable. Refresh or update Codex and retry.")
            case .confirmationExpired: return copy.text("确认已过期，请重新检查。", "Confirmation expired. Check again.")
            case .storageUnavailable: return copy.text("无法安全保存重置记录，已停止操作。", "Cannot safely save the reset record. Operation stopped.")
            case .unsupported: return copy.text("当前 Codex 不支持重置接口，请更新 Codex。", "Update Codex to use the reset interface.")
            case .outcomeUnknown: return copy.text("结果尚未确认，核对重试会复用同一次操作。", "Result unknown. Retry will reuse the same operation.")
            case .connectionFailed: return copy.text("连接失败，尚未提交重置，请稍后重试。", "Connection failed before submission. Try again later.")
            case .busy: return copy.text("正在处理上一次操作。", "The previous operation is still running.")
            }
        case .preparing: return copy.text("正在读取当前账户与可用重置卡。", "Reading the current account and reset credits.")
        case .submitting: return copy.text("正在等待 Codex 确认，请勿重复操作。", "Waiting for Codex confirmation. Please do not repeat the action.")
        default:
            if controller.hasPendingAttempt { return copy.text("存在待确认的重置结果，请先核对。", "A previous reset needs reconciliation.") }
            if !isCurrent { return copy.text("请先刷新额度数据。", "Refresh quota data first.") }
            return data.caption(copy: copy)
        }
    }
}

struct IslandResetActionButtonStyle: ButtonStyle {
    let destructive: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.islandUsesNativeGlass) private var nativeGlass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    private func foreground(pressed: Bool) -> Color {
        guard enabled else { return Color.white.opacity(0.36) }
        if destructive {
            return hovered || pressed ? .white : Color(red: 1, green: 0.88, blue: 0.86)
        }
        return hovered || pressed ? .white : Color.white.opacity(0.86)
    }

    private func glassTint(pressed: Bool) -> Color {
        guard enabled else { return .white.opacity(0.04) }
        if destructive {
            if pressed { return Color(nsColor: .systemRed).opacity(0.56) }
            if hovered { return Color(nsColor: .systemRed).opacity(0.46) }
            return Color(nsColor: .systemRed).opacity(0.32)
        }
        if pressed { return .white.opacity(0.18) }
        if hovered { return .white.opacity(0.14) }
        return .white.opacity(0.06)
    }

    private func solidTint(pressed: Bool) -> Color {
        guard enabled else { return Color(white: 0.12) }
        if destructive {
            if pressed { return Color(red: 0.56, green: 0.13, blue: 0.15) }
            if hovered { return Color(red: 0.68, green: 0.16, blue: 0.18) }
            return Color(red: 0.58, green: 0.14, blue: 0.16)
        }
        if pressed { return Color(white: 0.20) }
        if hovered { return Color(white: 0.18) }
        return Color(white: 0.14)
    }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: IslandApprovalAppearance.buttonRadius, style: .continuous)
        let pressed = configuration.isPressed && enabled
        let activeHover = hovered && enabled
        configuration.label
            .foregroundStyle(foreground(pressed: pressed))
            .islandGlass(
                shape,
                tint: glassTint(pressed: pressed),
                solidTint: solidTint(pressed: pressed),
                // The regular material fallback carries the destructive tint on macOS 14–15.
                clearSurface: nativeGlass || !destructive,
                interactive: enabled
            )
            .overlay {
                if activeHover || contrast == .increased {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(contrast == .increased ? 0.34 : (destructive ? 0.30 : 0.26)),
                                Color.white.opacity(contrast == .increased ? 0.16 : 0.06)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                    .allowsHitTesting(false)
                }
            }
            .scaleEffect(reduceMotion ? 1 : (pressed ? 0.985 : (activeHover ? 1.01 : 1)))
            .contentShape(shape)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: pressed)
            .onHover { hovered = enabled && $0 }
            .onChange(of: enabled) { _, isEnabled in if !isEnabled { hovered = false } }
            .onDisappear { hovered = false }
            .environment(\.colorScheme, .dark)
    }
}
