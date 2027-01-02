/// A form whose page or sheet can close before its input is saved, such as when a Duo folds.
@MainActor
public protocol DraftForm: AnyObject {
    /// It has input that is neither saved nor discarded, or is saving it.
    var keepsDraft: Bool { get }
}

/// The forms that closed with unsaved input, to show again when they open again. In memory, as long as
/// the account is signed in.
@MainActor
public final class FormDrafts {
    private var forms: [String: any DraftForm] = [:]

    public init() {}

    public func form<Form: DraftForm>(_ id: String, make: () -> Form) -> Form {
        if let kept = forms[id] as? Form, kept.keepsDraft { return kept }
        let form = make()
        forms[id] = form
        return form
    }
}
