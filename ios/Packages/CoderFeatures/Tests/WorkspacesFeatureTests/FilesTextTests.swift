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
}
