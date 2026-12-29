import SwiftUI

enum StepKind: Equatable, Sendable {
    case row, text
}

struct StepSpacing: Equatable {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    var hasLine = false

    static func all(for kinds: [StepKind]) -> [StepSpacing] {
        kinds.indices.map { index in
            switch kinds[index] {
            case .row:
                return StepSpacing(hasLine: index > 0 && kinds[index - 1] == .row)
            case .text:
                return StepSpacing(
                    top: index > 0 && kinds[index - 1] == .text ? 0 : 14,
                    bottom: index + 1 < kinds.count && kinds[index + 1] == .text ? 12 : 16
                )
            }
        }
    }
}
