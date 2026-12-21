import CoderModels
import DesignKit
import SwiftUI

/// The icon field's picker (`IconField/EmojiPicker.tsx`): the category bar,
/// the search field with the skin-tone button, and the grid of emoji and
/// Coder's icons. Emoji draw from the system font; icons load through the
/// deployment's icon store.
public struct EmojiPickerView: View {
    @Bindable var model: EmojiPickerModel
    let onPick: (String) -> Void
    @State private var width: CGFloat = 0
    /// The smallest legible cell; larger Dynamic Type sizes drop columns
    /// below the web's nine.
    @ScaledMetric(relativeTo: .title2) private var minimumCell: CGFloat = 36
    @ScaledMetric(relativeTo: .title2) private var glyph: CGFloat = 26

    public init(model: EmojiPickerModel, onPick: @escaping (String) -> Void) {
        self.model = model
        self.onPick = onPick
    }

    static let categorySymbols: [Int: String] = [
        0: "face.smiling", 1: "person.2", 3: "leaf", 4: "fork.knife", 5: "car",
        6: "soccerball", 7: "lightbulb", 8: "number", 9: "flag", 100: "square.grid.2x2",
    ]

    /// Nine at the default size, as the web's grid (`EmojiPicker.tsx:70-74`).
    static func columns(width: CGFloat, minimumCell: CGFloat) -> Int {
        guard width > 0, minimumCell > 0 else { return 9 }
        return min(9, max(3, Int(width / minimumCell)))
    }

    public var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                categoryBar(proxy)
                Divider().overlay(CoderColor.border)
                searchRow
                grid
            }
            .onAppear { jump(proxy) }
        }
        .background(CoderColor.surfacePrimary)
    }

    /// Moves the grid to `topItem`, and again once the rows near it have
    /// laid out: a lazy grid places a far item by estimate.
    private func jump(_ proxy: ScrollViewProxy) {
        guard let id = model.topItem else { return }
        proxy.scrollTo(id, anchor: .top)
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            proxy.scrollTo(id, anchor: .top)
        }
    }

    private func categoryBar(_ proxy: ScrollViewProxy) -> some View {
        ViewThatFits(in: .horizontal) {
            categoryButtons(proxy).frame(maxWidth: .infinity)
            ScrollView(.horizontal, showsIndicators: false) { categoryButtons(proxy) }
        }
        .padding(.horizontal, CoderMetrics.space8)
        // Clear of the sheet's drag indicator.
        .padding(.top, CoderMetrics.space12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.string("picker.categories"))
    }

    private func categoryButtons(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 0) {
            ForEach(model.data.categories, id: \.index) { category in
                let isCurrent = model.currentCategory == category.index
                Button {
                    model.showCategory(category.index)
                    jump(proxy)
                } label: {
                    Image(systemName: Self.categorySymbols[category.index] ?? "circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isCurrent ? CoderColor.contentPrimary : CoderColor.contentSecondary)
                        .frame(minWidth: 32, minHeight: 36)
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .bottom) {
                            if isCurrent { Rectangle().fill(CoderColor.contentLink).frame(height: 2) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category.label)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
    }

    private var searchRow: some View {
        HStack(spacing: CoderMetrics.space8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
            TextField(L10n.string("picker.search"), text: $model.query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityLabel(L10n.string("picker.search"))
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(CoderColor.contentSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.string("picker.clearSearch"))
            }
            Button {
                model.cycleSkinTone()
            } label: {
                Text(verbatim: model.skinToneSample).font(.system(size: 18))
            }
            .buttonStyle(.plain)
            .frame(minWidth: 32, minHeight: 32)
            .accessibilityLabel(L10n.format(
                "picker.skinTone",
                model.skinTone == .none ? L10n.string("picker.skinTone.default") : model.skinTone.rawValue
            ))
            .accessibilityHint(L10n.string("picker.skinTone.hint"))
        }
        .padding(.horizontal, CoderMetrics.space12)
        .padding(.vertical, CoderMetrics.space8)
        .background(
            RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous)
                .stroke(CoderColor.border)
        )
        .padding(.horizontal, CoderMetrics.space8)
        .padding(.top, CoderMetrics.space8)
    }

    private var grid: some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 0),
            count: Self.columns(width: width, minimumCell: minimumCell)
        )
        return ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
                ForEach(model.sections) { section in
                    Section {
                        ForEach(section.items) { item in
                            EmojiCell(item: item, glyph: glyph) { onPick(item.value) }
                        }
                    } header: {
                        Text(verbatim: section.category.label)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, CoderMetrics.space12)
                            .padding(.bottom, CoderMetrics.space4)
                            .padding(.horizontal, CoderMetrics.space4)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, CoderMetrics.space8)
            .padding(.bottom, CoderMetrics.space8)
        }
        // Tracks the top item without driving the scroll: a scroll
        // position binding fought the category jumps.
        .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.1) { model.showVisibleItems($0) }
        .scrollDismissesKeyboard(.immediately)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width - CoderMetrics.space16 }) { width = $0 }
        .overlay {
            if model.sections.isEmpty {
                Text(L10n.string("picker.empty"))
                    .coderTextStyle(.body)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.string("picker.grid"))
    }
}

extension View {
    /// The picker as the icon field opens it: a popover beside this view on
    /// a wide screen, a sheet at medium and large heights on a phone.
    public func iconPicker(isPresented: Binding<Bool>, model: EmojiPickerModel?, onPick: @escaping (String) -> Void) -> some View {
        popover(isPresented: isPresented) {
            Group {
                if let model { EmojiPickerView(model: model, onPick: onPick) }
            }
            .frame(idealWidth: 352, idealHeight: 420)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationCompactAdaptation(.sheet)
        }
    }
}

/// One emoji or icon. An icon's SVG or image comes from the icon store and
/// is blank until it has loaded.
private struct EmojiCell: View {
    let item: EmojiPickerData.Item
    let glyph: CGFloat
    let action: () -> Void
    @Environment(\.remoteIcons) private var icons

    var body: some View {
        Button(action: action) {
            Group {
                if item.isIcon {
                    if let image = icons?.image(for: item.emoji) {
                        Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                    } else {
                        Color.clear
                    }
                } else {
                    Text(verbatim: item.emoji).font(.system(size: glyph))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                }
            }
            .frame(width: glyph, height: glyph)
            .frame(maxWidth: .infinity)
            .frame(height: glyph * 1.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
        .task(id: item.emoji) { if item.isIcon { icons?.load(item.emoji) } }
    }
}
