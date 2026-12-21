import CoderModels

extension QueryCache {
    /// `useFeatureVisibility()[name]`. False until the entitlements load,
    /// and after they fail to.
    public func isFeatureVisible(_ name: FeatureName) -> Bool {
        data(.entitlements, as: Entitlements.self)?.isVisible(name) ?? false
    }

    /// The entitlements query has data or an error.
    public var areEntitlementsSettled: Bool {
        data(.entitlements, as: Entitlements.self) != nil || state(.entitlements).error != nil
    }
}
