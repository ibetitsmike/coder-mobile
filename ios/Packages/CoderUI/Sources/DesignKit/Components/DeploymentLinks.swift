import SwiftUI

extension EnvironmentValues {
    /// False in the built-in demo, whose deployment and pull requests are
    /// sample data with no web pages behind them. Views hide the controls
    /// that would open one.
    @Entry public var showsDeploymentLinks = true
}
