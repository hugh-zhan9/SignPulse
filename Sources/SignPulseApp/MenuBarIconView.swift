import SignPulseCore
import SwiftUI

struct MenuBarIconView: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbolName)
                .symbolRenderingMode(.hierarchical)
            if model.config.settings.showDaysInMenuBar, !model.config.apps.isEmpty {
                Text(badgeText)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .accessibilityLabel("SignPulse iOS 续签状态")
    }

    private var symbolName: String {
        if model.anyRenewing {
            return "arrow.triangle.2.circlepath"
        }
        switch model.overallHealth {
        case .healthy:
            return "checkmark.seal.fill"
        case .renewing:
            return "arrow.triangle.2.circlepath"
        case .dueSoon:
            return "clock.badge.exclamationmark"
        case .critical:
            return "exclamationmark.shield.fill"
        }
    }

    private var badgeText: String {
        if model.anyRenewing {
            return "续签"
        }
        if model.overallHealth == .critical,
           model.config.apps.contains(where: { $0.enabled && model.record(for: $0).lastOutcome == .failed })
        {
            return "!"
        }
        return HealthEvaluator.shortMenuBarBadge(expirationDate: model.soonestExpirationDate, now: model.now)
    }
}
