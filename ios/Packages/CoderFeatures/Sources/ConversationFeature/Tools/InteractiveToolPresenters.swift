import CoderModels
import Foundation

// Question, plan, advisor, computer and web search cards.

let interactiveToolPresenters: [String: ToolPresenter] = [
    "ask_user_question": presentAskUserQuestion,
    "propose_plan": presentProposePlan,
    "advisor": presentAdvisor,
    "computer": presentComputer,
    "web_search": presentWebSearch,
]

// MARK: ask_user_question

/// `parseAskUserQuestionOptions` and `parseAskUserQuestions`
/// (`Tool.tsx:155-201`).
func parseAskUserQuestions(_ value: JSONValue?) -> [QuestionPrompt]? {
    guard let items = value?.arrayValue else { return nil }
    var questions: [QuestionPrompt] = []
    for item in items {
        guard let record = item.objectValue else { continue }
        var options: [QuestionOption] = []
        for option in record["options"]?.arrayValue ?? [] {
            guard let optionRecord = option.objectValue else { continue }
            options.append(QuestionOption(
                label: trimmed(asString(optionRecord["label"])),
                description: trimmed(asString(optionRecord["description"]))
            ))
        }
        questions.append(QuestionPrompt(
            header: trimmed(asString(record["header"])),
            question: trimmed(asString(record["question"])),
            options: options
        ))
    }
    return questions
}

private func questionRecord(_ result: JSONValue?) -> [String: JSONValue]? {
    if let record = result?.objectValue {
        if record["questions"]?.arrayValue != nil {
            return record
        }
        for key in ["output", "content", "text"] {
            if let nested = parseArgs(record[key]), nested["questions"]?.arrayValue != nil {
                return nested
            }
        }
        return nil
    }
    guard let record = parseArgs(result), record["questions"]?.arrayValue != nil else { return nil }
    return record
}

func isAsyncQuestion(_ result: JSONValue?) -> Bool {
    questionRecord(result)?["async"] == .bool(true)
}

/// `parseAskUserQuestionResult` (`Tool.tsx:211-246`): the questions may sit
/// on the result record itself, or inside its `output`, `content` or `text`.
private func parseAskUserQuestionResult(_ result: JSONValue?) -> [QuestionPrompt]? {
    parseAskUserQuestions(questionRecord(result)?["questions"])
}

private func asksForSecret(_ questions: JSONValue?) -> Bool {
    for question in questions?.arrayValue ?? [] {
        guard let record = question.objectValue else { continue }
        // The server can store the marker in place of the flag.
        if record["secret"] == .bool(true) || record["secret"] == .string("[REDACTED]") {
            return true
        }
    }
    return false
}

/// `filterQuestionOptions` (`AskUserQuestionTool.tsx:53-58`): an option the
/// model labelled "other" is dropped because the UI provides one.
func filterOtherOptions(_ question: QuestionPrompt) -> QuestionPrompt {
    var filtered = question
    filtered.options = question.options.filter { $0.label.trimmingCharacters(in: .whitespaces).lowercased() != "other" }
    return filtered
}

/// `AskUserQuestionRenderer` (`Tool.tsx:689-722`). The form itself is drawn
/// by the question card from `interaction`.
@Sendable
func presentAskUserQuestion(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let args = parseArgs(tool.args)
    let resultRecord = questionRecord(tool.result)
    let fromArgs = parseAskUserQuestions(args?["questions"])
    let fromResult = parseAskUserQuestionResult(tool.result)
    let questions: [QuestionPrompt]
    if let fromArgs, !fromArgs.isEmpty {
        questions = fromArgs
    } else if let fromResult, !fromResult.isEmpty {
        questions = fromResult
    } else {
        questions = fromArgs ?? fromResult ?? []
    }

    let record = tool.result?.objectValue
    let recordError = record.map { asString($0["error"]).isEmpty ? asString($0["message"]) : asString($0["error"]) } ?? ""
    let error = recordError.isEmpty ? (tool.isError ? tool.result?.stringValue ?? "" : "") : recordError
    let icon = toolIconNames["ask_user_question"] ?? "questionmark.bubble"

    if tool.isError {
        // `AskUserQuestionTool.tsx:533-549`: the error text becomes the label.
        let message = error.isEmpty ? L10n.string("tool.askUserQuestion.failed") : error
        return ToolPresentation(icon: icon, label: message, errorMessage: message, status: tool.status, isError: true)
    }

    guard !questions.isEmpty else {
        // `AskUserQuestionTool.tsx:551-573`.
        if tool.status == .running {
            return ToolPresentation(
                icon: icon,
                label: L10n.string("tool.askUserQuestion.asking"),
                errorMessage: L10n.string("tool.askUserQuestion.failed"),
                status: tool.status,
                isError: false
            )
        }
        return ToolPresentation(
            icon: icon,
            label: L10n.string("tool.askUserQuestion.none"),
            body: .text(L10n.string("tool.askUserQuestion.none"), isError: false),
            defaultState: .expanded,
            errorMessage: L10n.string("tool.askUserQuestion.failed"),
            status: tool.status,
            isError: false
        )
    }

    var form = QuestionForm(
        toolID: tool.id,
        questions: questions.map(filterOtherOptions),
        status: tool.status,
        isOpen: context.askUserQuestions.openToolIDs.contains(tool.id),
        previousResponseText: context.askUserQuestions.responseTextByToolID[tool.id]
    )
    form.isSecret = asksForSecret(args?["questions"]) || asksForSecret(resultRecord?["questions"])
    form.isAsync = isAsyncQuestion(tool.result)
    return ToolPresentation(
        icon: icon,
        label: L10n.string("tool.askUserQuestion.asking"),
        errorMessage: L10n.string("tool.askUserQuestion.failed"),
        status: tool.status,
        isError: false,
        interaction: .question(form)
    )
}

// MARK: propose_plan

/// `ProposePlanRenderer` (`Tool.tsx:731-759`). On the phone the plan is a
/// collapsed card that opens the plan as a sheet (docs/10 screen 11).
@Sendable
func presentProposePlan(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let args = parseArgs(tool.args)
    let argPath = asString(args?["path"])
    let path = argPath.isEmpty ? "PLAN.md" : argPath
    let filename = pathBasename(path).isEmpty ? "PLAN.md" : pathBasename(path)

    let record = tool.result?.objectValue
    let content = record?.keys.contains("content") == true ? asString(record?["content"]) : ""
    let fileID = record?.keys.contains("file_id") == true ? asString(record?["file_id"]) : ""

    let recordError = record.map { asString($0["error"]).isEmpty ? asString($0["message"]) : asString($0["error"]) } ?? ""
    let error = tool.isError ? (recordError.isEmpty ? tool.result?.stringValue ?? "" : recordError) : ""

    let isRunning = tool.status == .running
    let label = isRunning
        ? L10n.format("tool.proposePlan.proposing", filename)
        : L10n.format("tool.proposePlan.proposed", filename)

    return ToolPresentation(
        icon: toolIconNames["propose_plan"] ?? "doc.text",
        label: label,
        errorMessage: error.isEmpty ? L10n.string("tool.proposePlan.failed") : error,
        status: tool.status,
        isError: tool.isError,
        interaction: .plan(PlanDocument(
            filename: filename,
            content: content,
            fileID: fileID.isEmpty ? nil : fileID,
            status: tool.status,
            isError: tool.isError
        ))
    )
}

// MARK: advisor

/// `AdvisorRenderer` (`Tool.tsx:761-804`) and `AdvisorTool.tsx`.
@Sendable
func presentAdvisor(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let args = parseArgs(tool.args)
    let question = trimmed(asString(args?["question"]))
    let record = tool.result?.objectValue
    let rawResultType = asString(record?["type"])
    let hasError = tool.status == .error || tool.isError
    var advice = record != nil ? asString(record?["advice"]) : ""
    if record == nil, !hasError, let text = tool.result?.stringValue {
        advice = text
    }
    let adviceText = trimmed(advice)
    let isLimitReached = rawResultType == "limit_reached"
    let resolvedIsError = hasError || rawResultType == "error"
    let error = resultErrorText(tool.result).isEmpty
        ? (resolvedIsError && record == nil ? tool.result?.stringValue ?? "" : "")
        : resultErrorText(tool.result)
    let reasoning = trimmed(tool.reasoning ?? "")

    let isRunning = tool.status == .running
    let label: String
    if isLimitReached {
        label = L10n.string("tool.advisor.limitReached")
    } else if isRunning {
        label = L10n.string("tool.advisor.consulting")
    } else if resolvedIsError {
        label = L10n.string("tool.advisor.failed")
    } else {
        label = L10n.string("tool.advisor.consulted")
    }

    let questionText = question.isEmpty ? L10n.string("tool.advisor.noQuestion") : question
    var sections: [ToolBody] = [.markdown(questionText)]
    if resolvedIsError {
        sections.append(.text(L10n.string("tool.advisor.requestFailed"), isError: false))
        sections.append(.text(
            trimmed(error).isEmpty ? L10n.string("tool.advisor.noGuidance") : trimmed(error),
            isError: true
        ))
    } else if isLimitReached {
        sections.append(.text(L10n.string("tool.advisor.limitBody"), isError: false))
        sections.append(.text(L10n.string("tool.advisor.limitDetail"), isError: false))
    } else if isRunning {
        let showThinking = !reasoning.isEmpty
        let showAdvice = !adviceText.isEmpty
        if showThinking {
            sections.append(.text(L10n.string("tool.advisor.thinking"), isError: false))
            sections.append(.markdown(reasoning))
        } else if !showAdvice {
            sections.append(.text(L10n.string("tool.advisor.preparing"), isError: false))
        }
        if showAdvice {
            sections.append(.text(L10n.string("tool.advisor.advice"), isError: false))
            sections.append(.markdown(adviceText))
        }
    } else if adviceText.isEmpty {
        sections.append(.text(L10n.string("tool.advisor.noAdvice"), isError: false))
    } else {
        sections.append(.markdown(adviceText))
    }

    return ToolPresentation(
        icon: toolIconNames["advisor"] ?? "safari",
        label: label,
        body: .stack(sections),
        defaultState: isRunning ? .expanded : .collapsed,
        errorMessage: trimmed(error).isEmpty ? L10n.string("tool.advisor.noGuidance") : trimmed(error),
        status: tool.status,
        isError: resolvedIsError
    )
}

// MARK: computer

/// `ComputerRenderer` (`Tool.tsx:806-874`) and `ComputerTool.tsx`. The
/// screenshot renders inline; the web's lightbox is skipped.
@Sendable
func presentComputer(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    let action = asString(parseArgs(tool.args)?["action"])
    let isScreenshot = action.isEmpty || action == "screenshot"
    let record = tool.result?.objectValue
    let resultError = asString(record?["error"])

    var imageData = ""
    var mediaType = "image/png"
    var text = ""
    var attachmentFileID = ""
    var attachmentName = ""
    if let blocks = tool.result?.arrayValue {
        for block in blocks {
            guard let blockRecord = block.objectValue else { continue }
            if blockRecord["type"]?.stringValue == "image" || !asString(blockRecord["data"]).isEmpty {
                imageData = asString(blockRecord["data"])
                mediaType = nonEmpty(asString(blockRecord["mime_type"])) ?? "image/png"
            }
            if blockRecord["type"]?.stringValue == "text" || (imageData.isEmpty && !asString(blockRecord["text"]).isEmpty) {
                text = asString(blockRecord["text"])
            }
            if attachmentFileID.isEmpty {
                attachmentFileID = asString(blockRecord["attachment_file_id"])
            }
            if attachmentName.isEmpty {
                attachmentName = asString(blockRecord["attachment_name"])
            }
        }
    } else if let record {
        imageData = asString(record["data"])
        mediaType = nonEmpty(asString(record["mime_type"])) ?? "image/png"
        text = asString(record["text"]).isEmpty ? asString(record["output"]) : asString(record["text"])
        attachmentFileID = asString(record["attachment_file_id"])
        attachmentName = asString(record["attachment_name"])
    }

    // `Tool.tsx:852-857`: an attached file suppresses the inline image.
    if !attachmentFileID.isEmpty {
        imageData = ""
        if text.isEmpty {
            text = attachmentName.isEmpty
                ? L10n.string("tool.computer.attachedScreenshot")
                : L10n.format("tool.computer.attached", attachmentName)
        }
    }

    let isRunning = tool.status == .running
    let label: String
    if isRunning {
        label = isScreenshot
            ? L10n.string("tool.computer.takingScreenshot")
            : L10n.string("tool.computer.usingComputer")
    } else if action == "key" {
        label = L10n.string("tool.computer.pressKey")
    } else if isScreenshot {
        label = L10n.string("tool.computer.screenshot")
    } else {
        label = humanizeMCPToolName(slug: "", action)
    }

    let hasImage = !imageData.isEmpty
    let hasText = !text.isEmpty
    let body: ToolBody?
    if hasImage, let image = toolImage(
        base64: imageData, mediaType: mediaType, label: L10n.string("tool.computer.imageLabel"),
        fileName: attachmentDownloadName(mediaType: mediaType, name: L10n.string("tool.computer.fileName")), key: tool.id
    ) {
        body = .image(image)
    } else if hasText {
        body = .text(text, isError: false)
    } else {
        body = nil
    }

    let fallbackError = isScreenshot
        ? L10n.string("tool.computer.screenshotFailed")
        : L10n.string("tool.computer.actionFailed")
    return ToolPresentation(
        icon: toolIconNames["computer"] ?? "display",
        label: label,
        body: body,
        defaultState: hasImage ? .expanded : .collapsed,
        errorMessage: resultError.isEmpty ? fallbackError : resultError,
        status: tool.status,
        isError: tool.isError
    )
}

// MARK: web_search

/// `WebSearchRenderer` (`Tool.tsx:1155-1167`), `WebSearchTool.tsx` and
/// `getWebSearchAction` / `getWebSearchState`. A client dynamic tool that
/// happens to be named `web_search` falls back to the generic card.
@Sendable
func presentWebSearch(_ tool: MergedTool, _ context: ToolPresentationContext) -> ToolPresentation? {
    guard tool.providerExecuted == true else {
        return presentGenericTool(tool, context: context)
    }

    let args = parseArgs(tool.args)
    let url = trimmed(asString(args?["url"]))
    let type = asString(args?["type"])

    enum WebSearchAction {
        case search(queries: [String])
        case openPage(url: String)
        case findInPage(url: String, pattern: String)
    }
    var action: WebSearchAction
    if type == "open_page", !url.isEmpty {
        action = .openPage(url: url)
    } else if type == "find_in_page", !url.isEmpty {
        action = .findInPage(url: url, pattern: trimmed(asString(args?["pattern"])))
    } else {
        var queries = args?["queries"]?.arrayValue?.map { trimmed(asString($0)) } ?? []
        if args?["queries"]?.arrayValue == nil {
            queries = [trimmed(asString(args?["query"]))]
        }
        var seen = Set<String>()
        queries = queries.filter { !$0.isEmpty && seen.insert($0).inserted }
        action = .search(queries: queries)
    }

    let state: String
    if tool.isError {
        state = "failed"
    } else if tool.status == .running {
        state = "running"
    } else if tool.result == nil {
        state = "unfinished"
    } else {
        state = "finished"
    }

    let label: String
    switch (action, state) {
    case let (.search(queries), verb):
        let hasQueries = !queries.isEmpty
        switch verb {
        case "running":
            label = hasQueries
                ? L10n.format("tool.webSearch.searchingFor", queries.joined(separator: ", "))
                : L10n.string("tool.webSearch.searchingWeb")
        case "finished":
            label = hasQueries
                ? L10n.format("tool.webSearch.searchedFor", queries.joined(separator: ", "))
                : L10n.string("tool.webSearch.searchedWeb")
        case "failed":
            label = hasQueries
                ? L10n.format("tool.webSearch.failedSearchFor", queries.joined(separator: ", "))
                : L10n.string("tool.webSearch.failedSearchWeb")
        default:
            label = hasQueries
                ? L10n.format("tool.webSearch.unfinishedSearchFor", queries.joined(separator: ", "))
                : L10n.string("tool.webSearch.unfinishedSearchWeb")
        }
    case (.openPage(let url), let verb):
        switch verb {
        case "running": label = L10n.format("tool.webSearch.opening", url)
        case "finished": label = L10n.format("tool.webSearch.opened", url)
        case "failed": label = L10n.format("tool.webSearch.failedOpen", url)
        default: label = L10n.format("tool.webSearch.unfinishedOpen", url)
        }
    case (.findInPage(let url, let pattern), let verb):
        let hasPattern = !pattern.isEmpty
        switch verb {
        case "running":
            label = hasPattern
                ? L10n.format("tool.webSearch.searchingPageFor", url, pattern)
                : L10n.format("tool.webSearch.searchingPage", url)
        case "finished":
            label = hasPattern
                ? L10n.format("tool.webSearch.searchedPageFor", url, pattern)
                : L10n.format("tool.webSearch.searchedPage", url)
        case "failed":
            label = hasPattern
                ? L10n.format("tool.webSearch.failedSearchPageFor", url, pattern)
                : L10n.format("tool.webSearch.failedSearchPage", url)
        default:
            label = hasPattern
                ? L10n.format("tool.webSearch.unfinishedSearchPageFor", url, pattern)
                : L10n.format("tool.webSearch.unfinishedSearchPage", url)
        }
    }

    let foundPages = tool.foundPages ?? []
    var rows: [ToolRow] = []
    if case .search(let queries) = action {
        rows.append(contentsOf: queries.map { ToolRow(title: $0) })
    }
    // `SourcePill` (`WebSearchSources.tsx:132-180`).
    rows.append(contentsOf: foundPages.map { page in
        let display = SourceDisplay(page)
        return ToolRow(title: display.label, detail: display.subtitle, link: display.link.map(ToolRowLink.page))
    })

    let errorMessage = asString(tool.result?.objectValue?["error"])
    let trailing: ToolTrailing? = foundPages.isEmpty
        ? nil
        : .meta(foundPages.count == 1
            ? L10n.string("tool.webSearch.onePage")
            : L10n.format("tool.webSearch.pages", foundPages.count))

    return ToolPresentation(
        icon: toolIconNames["web_search"] ?? "globe",
        label: label,
        trailing: trailing,
        body: rows.isEmpty ? nil : .rows(rows),
        errorMessage: errorMessage.isEmpty ? L10n.string("tool.webSearch.failed") : errorMessage,
        status: state == "running" ? .running : (state == "failed" ? .error : .completed),
        isError: state == "failed"
    )
}
