import DesignKit
import SwiftUI
import UniformTypeIdentifiers

struct ChatPinDrag: Codable, Transferable {
    let id: String
    let list: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
            .visibility(.ownProcess)
    }
}

struct ChatPinDrop: ViewModifier {
    let list: UUID
    var showsHint = false
    let pin: (String) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .background(targeted ? CoderColor.surfaceQuaternary : Color.clear, in: RoundedRectangle(cornerRadius: CoderMetrics.tileRadius))
            .overlay(alignment: .bottom) {
                if targeted && showsHint {
                    Label(L10n.string("section.pinned"), systemImage: "pin")
                        .coderTextStyle(.callout)
                        .frame(maxWidth: .infinity, minHeight: CoderMetrics.touchTarget)
                        .background(CoderColor.surfaceQuaternary, in: Capsule())
                        .padding(.horizontal, CoderMetrics.space12)
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: ChatPinDrag.self) { items, _ in
                let local = items.filter { $0.list == list }
                for item in local { pin(item.id) }
                return !local.isEmpty
            } isTargeted: { targeted = $0 }
    }
}
