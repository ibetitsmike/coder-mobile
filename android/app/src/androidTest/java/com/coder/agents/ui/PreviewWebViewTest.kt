package com.coder.agents.ui

import androidx.test.platform.app.InstrumentationRegistry
import com.coder.agents.conversation.AppPreviewTarget
import com.coder.agents.conversation.PreviewModel
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assume.assumeTrue
import org.junit.Test

class PreviewWebViewTest {
    @Test fun aPreviewCanBeMadeWithTheInstalledWebView() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.runOnMainSync {
            assumeTrue(previewsSupported())
            val scope = MainScope()
            val model = PreviewModel(AppPreviewTarget("App", "work", "main", "app"),
                "https://coder.example.com/".toHttpUrl(), "preview-test", scope) { _, _ -> error("not asked") }
            PreviewWebView(instrumentation.targetContext, model).release()
            scope.cancel()
        }
    }
}
