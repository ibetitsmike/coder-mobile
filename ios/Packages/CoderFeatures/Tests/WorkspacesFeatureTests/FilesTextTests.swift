import Foundation
import Testing
@testable import WorkspacesFeature

@Suite("Files text")
struct FilesTextTests {
    @Test func fileNamesReplaceControlsAndFormattingCharacters() {
        #expect(fileNameText("one\ntwo\u{202E}three ☃") == "one\u{FFFD}two\u{FFFD}three ☃")
        #expect(fileNameText("\u{2028}\u{2029}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}") == String(repeating: "\u{FFFD}", count: 11))
        #expect(fileNameText("normal letters") == "normal letters")
    }

    @Test func unavailableSessionNamesToolOrShell() {
        #expect(filesMessage(FileSessionError.unavailable(tool: "stat")) == "This workspace has no stat, which the file list needs.")
        #expect(filesMessage(FileSessionError.unavailable(tool: nil)) == "This workspace has no shell for the file list.")
        #expect(filesMessage(FileSessionError.unavailable(tool: "")) == "This workspace has no shell for the file list.")
    }

    @Test func folderFailuresUseFolderMessages() {
        #expect(filesMessage(FileFailure(end: .gone, detail: "detail")) == "This folder is gone.")
        #expect(filesMessage(FileFailure(end: .denied, detail: "detail")) == "You have no permission to open this folder.")
    }

    @Test func otherFolderFailuresUseCleanDetail() {
        for end in [FileEnd.ok, .failed, .exists, .link, .name, .moved, .home, .mount] {
            #expect(filesMessage(FileFailure(end: end, detail: "bad\nname")) == "bad\u{FFFD}name")
            #expect(filesMessage(FileFailure(end: end, detail: "")) == "Could not reach the workspace.")
        }
    }

    @Test func otherErrorsAreUnreachable() {
        #expect(filesMessage(FileSessionError.connectionLost) == "Could not reach the workspace.")
        #expect(filesMessage(URLError(.notConnectedToInternet)) == "Could not reach the workspace.")
    }

    @Test func transferBlocksUseSpecificMessages() {
        #expect(transferBlockMessage(.agent) == "This workspace does not allow file transfers.")
        #expect(transferBlockMessage(.deployment) == "This deployment does not allow file transfers.")
        #expect(transferBlockMessage(.template) == "This workspace's template does not allow file transfers.")
    }

    @Test func transferFailuresUseSpecificMessages() {
        #expect(transferFailureMessage(WorkspaceFilesError.changed) == "The file changed while it was read. Try again.")
        #expect(transferFailureMessage(WorkspaceFilesError.notSaved) == "The file could not be saved.")
        #expect(transferFailureMessage(FileFailure(end: .gone, detail: "")) == "This file is gone.")
        #expect(transferFailureMessage(FileFailure(end: .denied, detail: "")) == "You have no permission to read this file.")
    }

    @Test func otherTransferFailuresUseStoppedMessage() {
        #expect(transferFailureMessage(WorkspaceFilesError.damaged) == "The download stopped. Try again.")
        #expect(transferFailureMessage(FileFailure(end: .failed, detail: "detail")) == "The download stopped. Try again.")
        #expect(transferFailureMessage(FileSessionError.connectionLost) == "The download stopped. Try again.")
        #expect(transferFailureMessage(URLError(.notConnectedToInternet)) == "The download stopped. Try again.")
    }

    private func question(
        _ content: FileEditing.DeleteQuestion.Content = .none,
        kind: FileKind = .folder,
        link: Bool = false,
        name: String = "folder"
    ) -> FileEditing.DeleteQuestion {
        var question = FileEditing.DeleteQuestion(
            folder: Data("/work".utf8), name: Data(name.utf8), kind: kind, isLink: link
        )
        question.content = content
        return question
    }

    @Test func deleteTextsCoverQuestionContent() {
        #expect(deleteText(question()) == "This cannot be undone.")
        #expect(deleteText(question(.none, kind: .file)) == "This cannot be undone.")
        #expect(deleteText(question(.none, link: true)) == "Only the link is deleted, not what it leads to.")
        #expect(deleteText(question(.counting)) == "Counting what is in it…")
        #expect(deleteText(question(.counted(FileCount(value: 0, hasMore: false)))) == "This folder is empty.")
        #expect(deleteText(question(.counted(FileCount(value: 1, hasMore: false)))) == "1 entry in it is deleted too. This cannot be undone.")
        #expect(deleteText(question(.counted(FileCount(value: 2, hasMore: false)))) == "2 entries in it are deleted too. This cannot be undone.")
        #expect(deleteText(question(.counted(FileCount(value: 1_000, hasMore: true)))) == "More than 1,000 entries in it are deleted too. This cannot be undone.")
        #expect(deleteText(question(.failed(FileFailure(end: .denied, detail: "")))) == "You have no permission to do this here.")
        #expect(deleteText(question(.failed(FileFailure(end: .gone, detail: "")), name: "old\n")) == "old\u{FFFD} is gone.")
    }

    @Test func changeTextsCoverFailureEndingsAndDetails() {
        let endings: [(FileEnd, String)] = [
            (.home, "This holds the home folder or the agent's folder and cannot be deleted."),
            (.mount, "This holds a mounted file system and cannot be deleted."),
            (.moved, "This folder has moved. The list is up to date now."),
            (.gone, "old is gone."),
            (.denied, "You have no permission to do this here."),
            (.exists, "old exists already."),
            (.name, "This name cannot be used."),
        ]
        for (ending, expected) in endings {
            #expect(changeFailureMessage(FileFailure(end: ending, detail: ""), name: "old", all: false) == expected)
        }
        #expect(changeFailureMessage(FileFailure(end: .failed, detail: "bad\nname"), name: "old", all: false) == "bad\nname")
        #expect(changeFailureMessage(FileFailure(end: .failed, detail: ""), name: "old", all: false) == "This did not work.")
        #expect(changeFailureMessage(FileFailure(end: .failed, detail: "bad\nname"), name: "old", all: true) == "Not everything could be deleted. Part of it may be gone.\nbad\nname")
        #expect(changeFailureMessage(FileFailure(end: .failed, detail: ""), name: "old", all: true) == "Not everything could be deleted. Part of it may be gone.")
        #expect(changeFailureMessage(ChangeUnknown(), name: "old", all: false) == "The connection was lost, so this may have happened. The list shows what is there now.")
        #expect(changeFailureMessage(FileSessionError.connectionLost, name: "old", all: false) == "Could not reach the workspace.")
        #expect(changeFailureMessage(URLError(.notConnectedToInternet), name: "old", all: false) == "This did not work.")
    }

    @Test func changeFailureMessagePreservesDetailLines() {
        let failure = FileFailure(
            end: .failed,
            detail: "rm: a: Permission denied\nrm: b: Directory not empty\n"
        )
        #expect(changeFailureMessage(failure, name: "old", all: true) == "Not everything could be deleted. Part of it may be gone.\nrm: a: Permission denied\nrm: b: Directory not empty")
    }

    @Test func uploadTextsCoverFailureKinds() {
        #expect(uploadFailureMessage(SourceFailed(), name: "file.txt") == "The file could not be read.")
        #expect(uploadFailureMessage(WorkspaceFilesError.changed, name: "file.txt") == "The upload did not arrive complete. Try again.")
        #expect(uploadFailureMessage(ChangeUnknown(), name: "file\n.txt") == "The connection was lost, so file\u{FFFD}.txt may be there already.")
        #expect(uploadFailureMessage(FileFailure(end: .denied, detail: ""), name: "file.txt") == "You have no permission to do this here.")
        #expect(uploadFailureMessage(FileFailure(end: .failed, detail: "detail"), name: "file.txt") == "detail")
        #expect(uploadFailureMessage(FileSessionError.connectionLost, name: "file.txt") == "The upload stopped. Try again.")
        #expect(uploadFailureMessage(URLError(.notConnectedToInternet), name: "file.txt") == "The upload stopped. Try again.")
    }

}
