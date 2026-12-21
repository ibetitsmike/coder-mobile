import CoderModels
import DesignKit
import SwiftUI

/// A skill chip (`SkillChip.tsx`): a bolt and the source-qualified alias,
/// with a remove button in the composer (`EditableSkillChip`).
struct SkillChip: View {
    let source: ChatSkillSource
    let name: String
    var onRemove: (() -> Void)?

    var body: some View {
        let alias = skillAlias(source: source, name: name)
        InlineChip(systemImage: "bolt", label: alias, removeLabel: L10n.format("composer.skill.remove", alias), onRemove: onRemove)
    }
}

/// A file reference chip in a sent message (`FileReferenceChip.tsx`): the
/// file's base name and its line range.
struct FileReferenceChip: View {
    let part: ChatFileReferencePart

    var body: some View {
        let lines = part.startLine == part.endLine ? "L\(part.startLine)" : "L\(part.startLine)-L\(part.endLine)"
        let name = (part.fileName as NSString).lastPathComponent
        InlineChip(systemImage: "doc", label: "\(name) \u{00B7} \(lines)", removeLabel: nil, onRemove: nil)
            .accessibilityLabel(fileReferenceTitle(fileName: part.fileName, startLine: part.startLine, endLine: part.endLine))
    }
}

/// `fileReferenceChipVariants`: a bordered, rounded chip on the primary
/// surface with 13 pt text.
private struct InlineChip: View {
    let systemImage: String
    let label: String
    let removeLabel: String?
    let onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
            Text(verbatim: label)
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            if let onRemove, let removeLabel {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 28, height: 28)
                }
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityLabel(removeLabel)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, onRemove == nil ? 8 : 0)
        .frame(minHeight: onRemove == nil ? 22 : 28)
        .background(RoundedRectangle(cornerRadius: 6).fill(CoderColor.surfacePrimary))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(CoderColor.border))
        .accessibilityElement(children: onRemove == nil ? .combine : .contain)
    }
}
