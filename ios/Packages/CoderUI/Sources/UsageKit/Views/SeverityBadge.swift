import CoderModels
import DesignKit
import SwiftUI

/// `SeverityBadge` and `severityIndicators` (`severityIndicators.tsx`): an
/// orange triangle nearing the limit, a red octagon past it, and nothing
/// while normal.
struct SeverityBadge: View {
    let severity: UsageSeverity

    var body: some View {
        if let symbol {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(severity.color)
                .frame(width: 18, height: 18)
                .background(severity.color.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                .accessibilityHidden(true)
        }
    }

    private var symbol: String? {
        switch severity {
        case .normal: nil
        case .warning: "exclamationmark.triangle"
        case .exceeded: "exclamationmark.octagon"
        }
    }
}

extension UsageSeverity {
    /// The screen reader label of an elevated severity.
    var label: String? {
        switch self {
        case .normal: nil
        case .warning: L10n.string("usage.severity.warning")
        case .exceeded: L10n.string("usage.severity.exceeded")
        }
    }

    /// An organization's name with its severity, as the pickers read it.
    func organizationLabel(_ name: String) -> String {
        switch self {
        case .normal: name
        case .warning: L10n.format("usage.organization.warning", name)
        case .exceeded: L10n.format("usage.organization.exceeded", name)
        }
    }
}
