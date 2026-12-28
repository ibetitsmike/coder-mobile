import Foundation

func fileNameText(_ text: String) -> String {
    var result = ""
    result.reserveCapacity(text.count)
    for scalar in text.unicodeScalars {
        let value = scalar.value
        let isControl = value <= 0x1F || (0x7F...0x9F).contains(value)
        let isFormatting = (0x2028...0x2029).contains(value)
            || (0x202A...0x202E).contains(value)
            || (0x2066...0x2069).contains(value)
        if isControl || isFormatting {
            result.append("\u{FFFD}")
        } else {
            result.append(String(scalar))
        }
    }
    return result
}

func fileSizeText(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    formatter.allowsNonnumericFormatting = false
    return formatter.string(fromByteCount: bytes)
}

func fileMessage(_ error: any Error) -> String {
    if let workspaceError = error as? WorkspaceFilesError, workspaceError == .tooLarge {
        return L10n.string("files.fileTooLarge")
    }
    if let failure = error as? FileFailure {
        switch failure.end {
        case .gone:
            return L10n.string("files.fileGone")
        case .denied:
            return L10n.string("files.fileDenied")
        default:
            break
        }
    }
    return L10n.string("files.unreachable")
}

func transferBlockMessage(_ block: TransferBlock) -> String {
    switch block {
    case .agent:
        return L10n.string("files.transferBlockedAgent")
    case .deployment:
        return L10n.string("files.transferBlockedDeployment")
    case .template:
        return L10n.string("files.transferBlockedTemplate")
    }
}

func transferFailureMessage(_ error: any Error) -> String {
    if let workspaceError = error as? WorkspaceFilesError {
        switch workspaceError {
        case .changed:
            return L10n.string("files.transferChanged")
        case .notSaved:
            return L10n.string("files.transferNotSaved")
        default:
            break
        }
    }
    if let failure = error as? FileFailure {
        switch failure.end {
        case .gone:
            return L10n.string("files.fileGone")
        case .denied:
            return L10n.string("files.fileDenied")
        default:
            break
        }
    }
    return L10n.string("files.transferStopped")
}

func filesMessage(_ error: any Error) -> String {
    if let sessionError = error as? FileSessionError,
       case .unavailable(let tool) = sessionError {
        if let tool, !tool.isEmpty {
            return L10n.format("files.unavailableTool", tool)
        }
        return L10n.string("files.unavailableShell")
    }
    if let failure = error as? FileFailure {
        switch failure.end {
        case .gone:
            return L10n.string("files.folderGone")
        case .denied:
            return L10n.string("files.folderDenied")
        default:
            let detail = fileNameText(failure.detail)
            if !detail.isEmpty { return detail }
        }
    }
    return L10n.string("files.unreachable")
}
