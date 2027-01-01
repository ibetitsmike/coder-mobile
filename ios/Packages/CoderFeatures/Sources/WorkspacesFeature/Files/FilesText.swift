import CoderModels
import Foundation

func fileNameText(_ text: String) -> String {
    var result = ""
    result.reserveCapacity(text.count)
    for scalar in HiddenCharacters.shown(text, isFile: false).unicodeScalars {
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

func deleteText(_ question: FileEditing.DeleteQuestion) -> String {
    if question.isLink { return L10n.string("files.deleteLink") }
    guard question.kind == .folder else { return L10n.string("files.deleteIrreversible") }
    switch question.content {
    case .none:
        return L10n.string("files.deleteIrreversible")
    case .counting:
        return L10n.string("files.deleteCounting")
    case .counted(let count):
        if count.hasMore { return L10n.string("files.deleteMore") }
        switch count.value {
        case 0: return L10n.string("files.deleteEmpty")
        case 1: return L10n.string("files.deleteOne")
        default: return L10n.format("files.deleteMany", count.value)
        }
    case .failed(let error):
        return changeFailureMessage(
            error, name: String(decoding: question.name, as: UTF8.self), all: false
        )
    }
}

func changeFailureMessage(_ error: any Error, name: String, all: Bool) -> String {
    if error is ChangeUnknown { return L10n.string("files.deleteUnknown") }
    if let failure = error as? FileFailure {
        let cleanName = fileNameText(name)
        let detail = failure.detail
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { fileNameText(String($0)) }
            .joined(separator: "\n")
        switch failure.end {
        case .home:
            return L10n.string("files.deleteHome")
        case .mount:
            return L10n.string("files.deleteMount")
        case .moved:
            return L10n.string("files.deleteMoved")
        case .gone:
            return L10n.format("files.deleteGone", cleanName)
        case .denied:
            return L10n.string("files.deleteDenied")
        case .exists:
            return L10n.format("files.deleteExists", cleanName)
        case .name:
            return L10n.string("files.deleteName")
        default:
            if all {
                let partial = L10n.string("files.deletePartial")
                return detail.isEmpty ? partial : partial + "\n" + detail
            }
            return detail.isEmpty ? L10n.string("files.deleteFailed") : detail
        }
    }
    if error is FileSessionError { return L10n.string("files.unreachable") }
    return L10n.string("files.deleteFailed")
}

func uploadFailureMessage(_ error: any Error, name: String) -> String {
    if error is SourceFailed { return L10n.string("files.uploadSourceFailed") }
    if let workspaceError = error as? WorkspaceFilesError, workspaceError == .changed {
        return L10n.string("files.uploadChanged")
    }
    if error is ChangeUnknown {
        return L10n.format("files.uploadUnknown", fileNameText(name))
    }
    if error is FileFailure {
        return changeFailureMessage(error, name: name, all: false)
    }
    return L10n.string("files.uploadStopped")
}
