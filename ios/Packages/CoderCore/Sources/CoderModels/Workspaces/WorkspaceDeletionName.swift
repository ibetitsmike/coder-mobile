extension Workspace {
    /// What the user types to delete the workspace (`WorkspaceDeleteDialog.tsx`,
    /// coder/coder#33446). Another user's workspace is `owner/name`, as it can
    /// have the name of one of the viewer's own.
    public func deletionName(viewerID: String) -> String {
        ownerID == viewerID ? name : "\(ownerName)/\(name)"
    }
}
