package eu.kanade.tachiyomi.network

import android.content.Context
import app.cash.quickjs.QuickJs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Util for evaluating JavaScript in sources.
 *
 * Same FQCN, constructor and [evaluate] signature upstream Mihon exposes to
 * extensions (bound in Injekt as `JavaScriptEngine`), backed by the same
 * QuickJS Android artifact upstream uses
 * (`com.github.zhanghai.quickjs-java:quickjs-android`, via JitPack).
 * A fresh QuickJS runtime is created per call, exactly like upstream, so
 * scripts get no DOM, no timers and no state shared between calls.
 * The [Context] is accepted for upstream constructor compatibility and is
 * not otherwise needed by QuickJS.
 */
@Suppress("UNUSED", "UNCHECKED_CAST")
class JavaScriptEngine(@Suppress("UNUSED_PARAMETER") context: Context) {

    /**
     * Evaluate arbitrary JavaScript code and get the result as a primitive
     * type (e.g., String, Int).
     *
     * @since extensions-lib 1.4
     * @param script JavaScript to execute.
     * @return Result of JavaScript code as a primitive type.
     */
    suspend fun <T> evaluate(script: String): T = withContext(Dispatchers.Default) {
        QuickJs.create().use {
            it.evaluate(script) as T
        }
    }
}
