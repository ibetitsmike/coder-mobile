package com.coder.agents.ui

import android.content.Context
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.javascriptengine.IsolateStartupParameters
import androidx.javascriptengine.JavaScriptIsolate
import androidx.javascriptengine.JavaScriptSandbox
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONObject

internal val LocalMarkdownEngine = compositionLocalOf<MarkdownEngine?> { null }

@Composable
internal fun rememberMarkdownEngine(): MarkdownEngine? {
    val context = LocalContext.current.applicationContext
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val engine by produceState<MarkdownEngine?>(null, lifecycle, context) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            val sandbox = MarkdownEngine(context)
            value = sandbox
            try {
                awaitCancellation()
            } finally {
                value = null
                sandbox.close()
            }
        }
    }
    return engine
}

// Android allows only one sandbox connection. Serialize creation, evaluation and teardown off the main thread.
private val markdownDispatcher = Dispatchers.IO.limitedParallelism(1)
private const val maxScriptInput = 16 * 1024

// The other steps of remend read a finished block as the end of the text and would close it there.
private const val finishedRepair = "{htmlTags: false, setextHeadings: false, links: false, images: false, boldItalic: false, " +
    "bold: false, italic: false, inlineCode: false, strikethrough: false, katex: false, inlineKatex: false}"

internal class MarkdownEngine(private val context: Context) {
    private val manifest by lazy { JSONObject(asset("shiki/languages.json")) }
    private val fileTypes by lazy { JSONObject(asset("filetypes.json")).getJSONObject("types") }
    private val loaded = mutableSetOf<String>()
    private var sandbox: JavaScriptSandbox? = null
    private var isolate: JavaScriptIsolate? = null
    private var closed = false
    private var nextId = 0L
    private var shikiLoaded = false
    private var remendLoaded = false

    /** Closes what the end of [source] leaves open, unless it is [finished], and escapes comparisons and single tildes. */
    suspend fun repair(source: String, finished: Boolean = false): String = evaluate(source) {
        val js = engine() ?: return@evaluate null
        if (!remendLoaded) {
            js.eval(asset("remend/remend.js"))
            remendLoaded = true
        }
        ensureActive()
        js.applyTo(source, if (finished) "CoderRemend(s, $finishedRepair)" else "CoderRemend(s)")
    } ?: source

    suspend fun tokens(source: String, language: String?, dark: Boolean, path: String? = null): String? = evaluate(source) {
        val name = language ?: path?.let { fileTypes.fileLanguage(it) } ?: return@evaluate null
        val id = manifest.getJSONObject("aliases").optString(name).ifEmpty { return@evaluate null }
        val order = manifest.getJSONObject("languages").getJSONArray(id)
        val js = engine() ?: return@evaluate null
        if (!shikiLoaded) {
            js.eval(asset("shiki/shiki.js") + "\nCoderShiki.reset('ES2024')")
            shikiLoaded = true
        }
        for (i in 0 until order.length()) {
            ensureActive()
            val grammar = order.getString(i)
            if (grammar !in loaded) {
                val json = asset("shiki/grammars/$grammar.json")
                js.eval("CoderShiki.loadLanguage(${JSONObject.quote(json)})")
                loaded.add(grammar)
            }
        }
        ensureActive()
        val theme = if (dark) "github-dark-high-contrast" else "github-light"
        js.applyTo(source, "CoderShiki.tokens(s, ${JSONObject.quote(id)}, '$theme')")
    }

    private suspend fun evaluate(source: String, block: CoroutineScope.() -> String?): String? =
        withContext(markdownDispatcher) {
            if (closed || source.isEmpty() || source.length > maxScriptInput) return@withContext null
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                reset()
                null
            }
        }

    // Only bundled names enter the script. Pass untrusted source separately as UTF-16 data.
    private fun JavaScriptIsolate.applyTo(source: String, expression: String): String? {
        val connection = sandbox ?: return null
        val key = (++nextId).toString()
        if (connection.isFeatureSupported(JavaScriptSandbox.JS_FEATURE_PROVIDE_CONSUME_ARRAY_BUFFER)) {
            provideNamedData(key, source.toByteArray(Charsets.UTF_16LE))
        } else return unsupported()
        return eval("android.consumeNamedDataAsArrayBuffer('$key').then(b => {" +
            "const s = String.fromCharCode(...new Uint16Array(b)); return $expression; })")
    }

    private fun asset(path: String) = context.assets.open(path).bufferedReader().use { it.readText() }

    private fun connect(): JavaScriptSandbox? {
        if (!JavaScriptSandbox.isSupported()) return unsupported()
        val connection = JavaScriptSandbox.createConnectedInstanceAsync(context)
        return try {
            connection.get(3, TimeUnit.SECONDS)
        } catch (e: TimeoutException) {
            // A late bind would otherwise own the process's only connection indefinitely.
            connection.addListener({ val _ = runCatching { connection.get().close() } }, context.mainExecutor)
            throw e
        }
    }

    private fun engine(): JavaScriptIsolate? {
        isolate?.let { return it }
        val engine = connect() ?: return null
        sandbox = engine
        if (!engine.isFeatureSupported(JavaScriptSandbox.JS_FEATURE_PROMISE_RETURN)) return unsupported()
        val settings = IsolateStartupParameters()
        if (engine.isFeatureSupported(JavaScriptSandbox.JS_FEATURE_EVALUATE_WITHOUT_TRANSACTION_LIMIT)) {
            settings.maxEvaluationReturnSizeBytes = 512 * 1024
        } else return unsupported()
        if (engine.isFeatureSupported(JavaScriptSandbox.JS_FEATURE_ISOLATE_MAX_HEAP_SIZE)) {
            settings.maxHeapSizeBytes = 64L * 1024 * 1024
        }
        return engine.createIsolate(settings).also { isolate = it }
    }

    private fun JavaScriptIsolate.eval(script: String) = evaluateJavaScriptAsync(script).get(3, TimeUnit.SECONDS)

    private fun unsupported(): Nothing? {
        closed = true
        reset()
        return null
    }

    private fun reset() {
        isolate?.close()
        sandbox?.close()
        sandbox = null
        isolate = null
        loaded.clear()
        shikiLoaded = false
        remendLoaded = false
    }

    suspend fun close() = withContext(NonCancellable + markdownDispatcher) {
        closed = true
        reset()
    }
}

// @pierre/diffs getFiletypeFromFileName: exact name, compound suffix, then final extension.
internal fun JSONObject.fileLanguage(path: String): String? {
    val name = path.substringAfterLast('/').substringAfterLast('\\')
    return optString(path).ifEmpty { optString(name.substringAfter('.', "")) }
        .ifEmpty { optString(name.substringAfterLast('.', "")) }.ifEmpty { null }
}
