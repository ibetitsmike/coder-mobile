import DesignKit
import SwiftUI

struct FileNewFolderSheet: View {
    @Bindable var model: FilesModel
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            if let folder = model.editing.newFolder {
                let message = folder.error.map { changeFailureMessage($0, name: name, all: false) }
                List {
                    Section {
                        TextField(L10n.string("files.folderName"), text: $name)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($isFocused)
                            .onSubmit {
                                if !name.isEmpty {
                                    model.editing.createFolder(name)
                                }
                                isFocused = true
                            }
                            .surfaceListRow()
                        if let message {
                            Text(verbatim: message)
                                .foregroundStyle(CoderColor.destructive)
                                .surfaceListRow()
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 0)
                .background(CoderColor.surfacePrimary.ignoresSafeArea())
                .navigationTitle(L10n.string("files.newFolder"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.string("files.cancel"), role: .cancel) {
                            model.editing.dismissFolder()
                        }
                        .disabled(folder.isRunning)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if folder.isRunning {
                            ProgressView()
                        } else {
                            Button(L10n.string("files.create")) {
                                model.editing.createFolder(name)
                            }
                            .disabled(name.isEmpty)
                        }
                    }
                }
                .onAppear { isFocused = true }
                .onChange(of: message, initial: true) { _, message in
                    if let message {
                        AccessibilityNotification.Announcement(message).post()
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .interactiveDismissDisabled(model.editing.newFolder?.isRunning == true)
    }
}
