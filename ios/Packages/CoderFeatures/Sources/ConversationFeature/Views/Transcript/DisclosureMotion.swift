import SwiftUI

/// Opens or closes a disclosure in a transcript row at once, as the web
/// mounts and unmounts its content. Without `disablesAnimations` the cell's
/// hosting view animates the content's move when its size changes: the
/// content that stays slides from where it sat, centered in the new
/// height, back to the top, over the rows above on a close and over the
/// opened text on an open (D103).
@MainActor
func withoutDisclosureAnimation(_ change: () -> Void) {
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    withTransaction(transaction, change)
}

extension View {
    /// Turns a disclosure chevron a quarter turn when open. The turn is the
    /// toggle's only motion, as the web chevron's `transition-transform`
    /// (150 ms).
    func disclosureRotation(isExpanded: Bool) -> some View {
        modifier(DisclosureRotation(isExpanded: isExpanded))
    }
}

private struct DisclosureRotation: ViewModifier {
    let isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transaction { transaction in
            // The toggle's transaction disables animations for the row.
            transaction.disablesAnimations = false
            transaction.animation = reduceMotion ? nil : .timingCurve(0.4, 0, 0.2, 1, duration: 0.15)
        } body: {
            $0.rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
    }
}
