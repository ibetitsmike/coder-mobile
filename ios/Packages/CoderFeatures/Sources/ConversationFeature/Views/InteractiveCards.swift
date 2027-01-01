import CoderAPI
import CoderModels
import DesignKit
import MarkdownKit
import SwiftUI
import UIKit

/// Draws a tool card, or the card the user acts on when it has one.
struct ToolCardSlot: View {
    let presentation: ToolPresentation
    @Environment(\.insideReceipt) private var insideReceipt

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch presentation.interaction {
            case .question(let form)?:
                AskUserQuestionCard(presentation: presentation, form: form)
                    .policyBadge(presentation.hookRewritten, isSpokenByCard: false)
            case .plan(let plan)?:
                PlanCard(presentation: presentation, plan: plan)
                    .policyBadge(presentation.hookRewritten)
            case nil:
                if insideReceipt {
                    ToolCardView(presentation: presentation)
                } else {
                    ToolCardView(presentation: presentation)
                        .policyBadge(presentation.hookRewritten)
                }
                if presentation.waitsForClient { ClientWaitNote() }
            }
        }
        .environment(\.markdownPortForward, nil)
    }
}

/// Below a running `bash` call while the chat waits for a client.
struct ClientWaitNote: View {
    @Environment(\.insideReceipt) private var insideReceipt

    var body: some View {
        InnerNoteText(text: L10n.string("tool.bash.waitingForClient"))
            .padding(.leading, insideReceipt ? StepRowMetrics.iconWidth + StepRowMetrics.iconSpacing : 0)
            .padding(.bottom, insideReceipt ? CoderMetrics.space8 : 0)
    }
}

// MARK: ask_user_question

/// `AskUserQuestionTool` (docs/07 section 5.7, docs/10 screen 11).
struct AskUserQuestionCard: View {
    let presentation: ToolPresentation
    let form: QuestionForm
    let pinnedLimit: CGFloat?
    @RowState("collapsed") private var collapsed = false
    @State private var controlsHeight: CGFloat = 0
    @Environment(ComposerModel.self) private var composer: ComposerModel?
    /// What the user chose, by question, as a later question can join them.
    @RowState("answers") private var chosen: [QuestionPrompt: QuestionAnswer] = [:]
    @RowState("index") private var currentIndex = 0
    @RowState("submitted") private var submittedText: String? = nil
    @RowState("submitting") private var isSubmitting = false
    @RowState("error") private var submitError: String? = nil
    @FocusState private var focusedOtherIndex: Int?

    init(presentation: ToolPresentation, form: QuestionForm, pinnedLimit: CGFloat? = nil) {
        self.pinnedLimit = pinnedLimit
        self.presentation = presentation
        self.form = form
    }

    private var answers: [QuestionAnswer?] { form.questions.map { chosen[$0] ?? defaultAnswer($0) } }
    private var responseText: String? { form.previousResponseText ?? composer?.queuedAnswer(to: form) ?? submittedText }
    private var showsAnswered: Bool { form.status == .completed && responseText != nil }

    private var isInteractive: Bool {
        submittedText == nil && composer?.canEditAnswer(to: form) == true
    }

    private var isWizard: Bool { form.questions.count > 1 }
    private var activeIndex: Int { min(currentIndex, max(form.questions.count - 1, 0)) }
    private var isFinalQuestion: Bool { activeIndex >= form.questions.count - 1 }
    private var canSubmit: Bool {
        isInteractive && !isSubmitting && composer?.canSubmitChatTurn == true && answers.allSatisfy { $0?.isValid ?? false }
    }

    var body: some View {
        if let pinnedLimit {
            if isInteractive {
                pinnedForm(limit: pinnedLimit)
                    .padding(.bottom, 8)
                    // A question that arrives later should not go unseen.
                    .onChange(of: form.toolID) { collapsed = false }
            }
        } else if isInteractive {
            Label(L10n.string("tool.askUserQuestion.asking"), systemImage: presentation.icon)
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        } else {
            history
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 12) {
            if form.status == .running {
                ToolCardView(presentation: ToolPresentation(
                    icon: presentation.icon,
                    label: presentation.label,
                    errorMessage: presentation.errorMessage,
                    status: presentation.status,
                    isError: false
                ))
            }
            if showsAnswered {
                answered
            } else if form.isSecret, form.isOpen {
                secretCard
            } else {
                formCard
            }
        }
    }

    private var secretCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(form.questions.indices, id: \.self) { index in
                questionHeading(index)
            }
            Text(L10n.string("tool.askUserQuestion.secret"))
                .coderTextStyle(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(CoderColor.contentSecondary)
                .padding(EdgeInsets(top: 4, leading: 14, bottom: 14, trailing: 14))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .questionChrome()
    }

    private var answered: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(form.questions.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: presentation.icon)
                        .font(.footnote)
                        .accessibilityHidden(true)
                    Text(L10n.format("tool.askUserQuestion.asked", questionText(form.questions[index])))
                        .coderTextStyle(.caption)
                }
                .foregroundStyle(CoderColor.contentSecondary)
            }
            if form.isOpen {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.string("tool.askUserQuestion.submitted"))
                        .coderTextStyle(.meta)
                        .foregroundStyle(CoderColor.contentSecondary)
                    Text(verbatim: nonEmpty(responseText) ?? L10n.string("tool.askUserQuestion.noAnswer"))
                        .coderTextStyle(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(CoderColor.contentPrimary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(CoderColor.surfaceSecondary))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(CoderColor.border))
            }
        }
    }

    private func pinnedForm(limit: CGFloat) -> some View {
        let showsOther = if case .other? = answers[activeIndex] { true } else { false }
        let step = isWizard ? L10n.format("tool.askUserQuestion.progress", activeIndex + 1, form.questions.count) : header(activeIndex)
        let prompt = String(questionText(form.questions[activeIndex]).prefix { !$0.isNewline })
        let inline = !collapsed && limit < 152
        let layout = inline ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        return layout {
            Button {
                focusedOtherIndex = nil
                collapsed.toggle()
            } label: {
                HStack(spacing: 8) {
                    if inline {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: step).coderTextStyle(.caption)
                                .foregroundStyle(CoderColor.contentSecondary)
                            Text(verbatim: prompt).coderTextStyle(.rowTitle, size: 14).lineLimit(2)
                        }
                        .frame(width: 156, alignment: .leading)
                    } else {
                        Image(systemName: presentation.icon)
                        Text(verbatim: step).coderTextStyle(.rowTitle, size: 14)
                        if collapsed || showsOther {
                            Text(verbatim: prompt)
                                .coderTextStyle(.callout)
                                .foregroundStyle(CoderColor.contentSecondary)
                                .lineLimit(collapsed ? 1 : 2)
                                .layoutPriority(-1)
                        }
                        Spacer(minLength: 0)
                    }
                    Image(systemName: collapsed ? "chevron.up" : "chevron.down")
                }
                .lineLimit(1)
                .foregroundStyle(CoderColor.contentPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.string(collapsed ? "tool.askUserQuestion.expand" : "tool.askUserQuestion.collapse"))
            .accessibilityValue(step)
            .hoverEffect(.highlight)
            if !collapsed {
                let available = inline ? min(64, max(48, limit)) : max(72, limit - CoderMetrics.touchTarget - controlsHeight)
                VStack(alignment: .leading, spacing: 0) {
                    questionStep(activeIndex)
                    if let submitError {
                        Label(submitError, systemImage: "exclamationmark.triangle")
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.destructive)
                            .padding(.horizontal, 14)
                            .accessibilityAddTraits(.isStaticText)
                    }
                }
                .policyBadge(presentation.hookRewritten, isSpokenByCard: false)
                .id("question")
                .scrollsPast(available, keepingInView: showsOther ? "other" : "question")
                .id(activeIndex)
                .clipped()
                actions(inline: inline)
                    .fixedSize(horizontal: inline, vertical: false)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
            }
        }
        .questionChrome()
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(form.questions.indices, id: \.self) { index in
                questionStep(index)
            }
        }
        .questionChrome()
    }

    private func questionText(_ question: QuestionPrompt) -> String {
        question.question.isEmpty ? L10n.string("tool.askUserQuestion.noQuestion") : question.question
    }

    private func header(_ index: Int) -> String {
        let header = form.questions[index].header
        return header.isEmpty ? L10n.format("tool.askUserQuestion.questionHeader", index + 1) : header
    }

    @ViewBuilder
    private func questionHeading(_ index: Int) -> some View {
        let question = form.questions[index]
        let lines = questionText(question).split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let detail = lines.count > 1 ? lines[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        VStack(alignment: .leading, spacing: 6) {
            if pinnedLimit == nil {
                Text(verbatim: header(index))
                    .coderTextStyle(.label)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            Text(verbatim: String(lines.first ?? ""))
                .coderTextStyle(.rowTitle)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(CoderColor.contentPrimary)
            if !detail.isEmpty {
                Text(verbatim: detail)
                    .coderTextStyle(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .padding(EdgeInsets(top: pinnedLimit == nil ? 14 : 2, leading: 14, bottom: 4, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func questionStep(_ index: Int) -> some View {
        let question = form.questions[index]

        questionHeading(index)
        VStack(spacing: 0) {
            ForEach(question.options.indices, id: \.self) { optionIndex in
                let option = question.options[optionIndex]
                optionRow(
                    title: option.label.isEmpty ? L10n.format("tool.askUserQuestion.optionLabel", optionIndex + 1) : option.label,
                    detail: option.description,
                    isSelected: { if case .option(_, optionIndex)? = answers[index] { true } else { false } }(),
                    showsTopBorder: optionIndex > 0
                ) {
                    select(.option(label: option.label.isEmpty ? "Option \(optionIndex + 1)" : option.label, index: optionIndex), at: index)
                }
            }
            otherRow(index, showsTopBorder: !question.options.isEmpty)
        }
        .padding(.top, 6)
    }

    @ViewBuilder
    private func otherRow(_ index: Int, showsTopBorder: Bool) -> some View {
        let otherText: String? = if case .other(let text)? = answers[index] { text } else { nil }
        optionRow(
            title: L10n.string("tool.askUserQuestion.other"),
            detail: L10n.string("tool.askUserQuestion.otherDescription"),
            isSelected: otherText != nil,
            showsTopBorder: showsTopBorder
        ) {
            if otherText == nil { select(.other(text: ""), at: index) }
            focusedOtherIndex = index
        }
        if let otherText {
            TextField(
                L10n.string("tool.askUserQuestion.otherPlaceholder"),
                text: Binding(get: { otherText }, set: { select(.other(text: $0), at: index) }),
                axis: .vertical
            )
            .coderTextStyle(.body)
            .foregroundStyle(CoderColor.contentPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .tint(CoderColor.contentLink)
            .background(RoundedRectangle(cornerRadius: 10).fill(CoderColor.surfacePrimary))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(focusedOtherIndex == index ? CoderColor.contentLink : CoderColor.borderControl)
            )
            .padding(EdgeInsets(top: 0, leading: 48, bottom: 12, trailing: 14))
            .focused($focusedOtherIndex, equals: index)
            .lineLimit(1...4)
            .id("other")
            .disabled(!isInteractive || isSubmitting)
            .accessibilityLabel(L10n.format("tool.askUserQuestion.otherAccessibility", header(index)))
        }
    }

    private func optionRow(
        title: String,
        detail: String,
        isSelected: Bool,
        showsTopBorder: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isEnabled = isInteractive && !isSubmitting
        return Button(action: action) {
            HStack(alignment: .center, spacing: 12) {
                RadioIndicator(isSelected: isSelected)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    if !detail.isEmpty {
                        Text(verbatim: detail)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: CoderMetrics.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled || isSelected ? 1 : 0.6)
        .overlay(alignment: .top) {
            if showsTopBorder { Rectangle().fill(CoderColor.border).frame(height: 1) }
        }
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// The web's card has no fill, so its `border` outline stands out from
    /// the page; on this `surface-secondary` card the same contrast needs
    /// `border-secondary`.
    private let actionBorder = CoderColor.borderSecondary

    private func actions(inline: Bool) -> some View {
        HStack(spacing: 8) {
            if isWizard {
                Button {
                    currentIndex = max(activeIndex - 1, 0)
                    submitError = nil
                } label: {
                    ActionLabel(title: L10n.string("tool.askUserQuestion.back"))
                }
                .outlineActionStyle(border: actionBorder)
                .disabled(activeIndex == 0 || isSubmitting)
            }
            if isWizard && !isFinalQuestion {
                Button {
                    guard answers[activeIndex]?.isValid ?? false else { return }
                    currentIndex = min(activeIndex + 1, form.questions.count - 1)
                    submitError = nil
                } label: {
                    ActionLabel(title: L10n.string("tool.askUserQuestion.next"))
                }
                .outlineActionStyle(border: actionBorder)
                .disabled(!(answers[activeIndex]?.isValid ?? false) || isSubmitting)
            } else {
                Button(action: submit) {
                    ActionLabel(
                        title: L10n.string(isSubmitting ? "tool.askUserQuestion.submitting" : "tool.askUserQuestion.submit"),
                        isLoading: isSubmitting,
                        spinnerTint: CoderColor.contentPrimary
                    )
                }
                .outlineActionStyle(border: actionBorder)
                .disabled(!canSubmit)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, inline ? 0 : 8)
        .overlay(alignment: .top) {
            if !inline { Rectangle().fill(CoderColor.border).frame(height: 1) }
        }
    }

    private func select(_ answer: QuestionAnswer, at index: Int) {
        chosen[form.questions[index]] = answer
        submitError = nil
    }

    private func submit() {
        guard let composer, canSubmit else { return }
        focusedOtherIndex = nil
        let message = formatAnswerMessage(form.questions, answers.compactMap { $0 })
        let outgoing = answerMessage(message, toolID: form.toolID, isAsync: form.isAsync)
        submitError = nil
        isSubmitting = true
        Task {
            do {
                try await composer.submitAnswer(outgoing)
                // The store has the answer to an async question, and drops it if the queue does.
                if !form.isAsync { submittedText = message }
            } catch {
                submitError = errorMessage(error, fallback: L10n.string("tool.askUserQuestion.submitFailed"))
            }
            isSubmitting = false
        }
    }
}

extension View {
    func questionChrome() -> some View {
        let shape = RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous)
        return background(CoderColor.surfaceSecondary, in: shape)
            .overlay(shape.strokeBorder(CoderColor.border))
            .clipShape(shape)
    }
}

/// A radio control: a `border-control` ring with a
/// `surface-invert-primary` dot when selected (`RadioGroup.tsx`).
private struct RadioIndicator: View {
    let isSelected: Bool

    var body: some View {
        Circle()
            .fill(CoderColor.surfacePrimary)
            .overlay(Circle().strokeBorder(CoderColor.borderControl, lineWidth: 1))
            .frame(width: 20, height: 20)
            .overlay {
                if isSelected {
                    Circle().fill(CoderColor.surfaceInvertPrimary).frame(width: 10, height: 10)
                }
            }
            .frame(width: 22)
            .accessibilityHidden(true)
    }
}

// MARK: propose_plan

/// `ProposePlanTool` as a collapsed card that opens the plan as a sheet
/// (docs/07 section 5.8, docs/10 screen 11).
struct PlanCard: View {
    let presentation: ToolPresentation
    let plan: PlanDocument
    @Environment(ComposerModel.self) private var composer: ComposerModel?
    @State private var isShowingPlan = false

    var body: some View {
        if plan.isError || plan.status == .running {
            ToolCardView(presentation: presentationWithoutPlan)
        } else {
            Button {
                isShowingPlan = true
            } label: {
                ToolCardView(presentation: presentationWithoutPlan, showsDisclosure: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .sheet(isPresented: $isShowingPlan) {
                PlanSheet(plan: plan, composer: composer)
            }
        }
    }

    private var accessibilityLabel: String {
        guard presentation.hookRewritten else { return presentation.label }
        return [presentation.label, L10n.string("tool.policy.modifiedSpoken")].joined(separator: ", ")
    }

    private var presentationWithoutPlan: ToolPresentation {
        var copy = presentation
        copy.interaction = nil
        return copy
    }
}

private struct PlanSheet: View {
    let plan: PlanDocument
    let composer: ComposerModel?
    @Environment(\.dismiss) private var dismiss
    @State private var fetched: String?
    @State private var fetchError: String?
    @State private var isImplementing = false

    private var hasInline: Bool { !plan.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var content: String { hasInline ? plan.content : (fetched ?? "") }
    private var hasContent: Bool { !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isLoading: Bool { !hasInline && plan.fileID != nil && fetched == nil && fetchError == nil }

    /// `canImplementPlan` (`ProposePlanTool.tsx:66-71`).
    private var canImplement: Bool {
        guard let composer else { return false }
        return plan.status == .completed && fetchError == nil && !isLoading && hasContent
            && (composer.canSubmitChatTurn || isImplementing)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if hasContent {
                        MarkdownView(content, copiesAll: true)
                    } else if isLoading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L10n.string("tool.proposePlan.loading"))
                        }
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                    } else if let fetchError {
                        Text(verbatim: fetchError)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.destructive)
                    } else {
                        Text(L10n.string("tool.proposePlan.noContent"))
                            .coderTextStyle(.caption)
                            .italic()
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .navigationTitle(Text(verbatim: plan.filename))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .close) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = content
                    } label: {
                        Label(L10n.string("tool.proposePlan.copy"), systemImage: "doc.on.doc")
                    }
                    .disabled(!hasContent)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if canImplement {
                    Button(action: implement) {
                        ActionLabel(
                            title: L10n.string(isImplementing ? "tool.proposePlan.implementing" : "tool.proposePlan.implementPlan"),
                            systemImage: "play.fill",
                            isLoading: isImplementing
                        )
                    }
                    .primaryActionStyle()
                    .disabled(isImplementing)
                    .padding(16)
                }
            }
        }
        .task(id: plan.fileID) { await fetchPlan() }
    }

    private func fetchPlan() async {
        guard !hasInline, let fileID = plan.fileID, fetched == nil, let composer else { return }
        do {
            fetched = try await composer.service.fetchFileText(fileID)
        } catch {
            fetchError = errorMessage(error, fallback: L10n.string("tool.proposePlan.loadFailed"))
        }
    }

    private func implement() {
        guard let composer, canImplement, !isImplementing else { return }
        isImplementing = true
        Task {
            do {
                try await composer.implementPlan()
                dismiss()
            } catch {}
            isImplementing = false
        }
    }
}
