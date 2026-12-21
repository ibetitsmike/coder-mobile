#if DEBUG
import CoderAuth
import SwiftUI

/// `Debug-Demo`: the app inside the built-in demo, as "Try the Demo" opens
/// it, with the Demo badge. "Exit Demo" in Settings returns to Welcome.
struct HarnessDemo: View {
    @State private var app: AppModel = {
        // Its own account directory, so the harness starts signed out
        // whatever the app has saved.
        let defaults = UserDefaults(suiteName: "com.coder.ios.harness.demo") ?? .standard
        let auth = AuthService(store: KeychainSecureStore(service: "com.coder.ios.harness"), accounts: AccountDirectory(defaults: defaults))
        let app = AppModel(auth: auth, defaults: defaults)
        app.enterDemo()
        return app
    }()

    var body: some View {
        AppRootView(model: app)
    }
}
#endif
