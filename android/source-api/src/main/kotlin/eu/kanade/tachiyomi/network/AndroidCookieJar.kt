package eu.kanade.tachiyomi.network

import android.content.Context
import android.content.SharedPreferences
import java.net.URLDecoder
import java.net.URLEncoder
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl

/**
 * Persistent cookie jar for extension network traffic.
 *
 * Same FQCN and `get`/`remove`/`removeAll` surface as upstream Mihon's
 * `AndroidCookieJar` (which delegates to the WebView `CookieManager`).
 * This host has no WebView cookie store to share with (the Cloudflare
 * interceptor is pass-through, see docs/EXTENSIONS.md), so instead:
 *
 * - persistent cookies (with an expiry) are stored in SharedPreferences
 *   (`network_cookies`) and survive app restarts;
 * - session cookies are kept in memory only, per cookie semantics;
 * - expired cookies are pruned on load and on save.
 *
 * Constructed without a [Context] it degrades to in-memory only (used by
 * tests / the JVM spike harness); [NetworkHelper] passes the application
 * context so the real app always persists.
 */
class AndroidCookieJar(context: Context? = null) : CookieJar {

    private val preferences: SharedPreferences? =
        context?.applicationContext?.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private val lock = Any()
    private val cookies = mutableListOf<Cookie>()

    init {
        preferences?.getString(KEY_COOKIES, null)?.let { stored ->
            val now = System.currentTimeMillis()
            synchronized(lock) {
                stored.lineSequence()
                    .mapNotNull { decode(it) }
                    .filter { it.expiresAt > now }
                    .forEach { cookies += it }
            }
        }
    }

    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        synchronized(lock) {
            val now = System.currentTimeMillis()
            for (cookie in cookies) {
                this.cookies.removeAll {
                    it.name == cookie.name && it.domain == cookie.domain && it.path == cookie.path
                }
                if (cookie.expiresAt > now) {
                    this.cookies += cookie
                }
            }
            pruneExpiredLocked(now)
            persistLocked()
        }
    }

    override fun loadForRequest(url: HttpUrl): List<Cookie> = get(url)

    fun get(url: HttpUrl): List<Cookie> {
        val now = System.currentTimeMillis()
        return synchronized(lock) {
            cookies.filter { it.expiresAt > now && it.matches(url) }
        }
    }

    /** Remove cookies for [url], optionally only [cookieNames]. Returns how many were removed. */
    fun remove(url: HttpUrl, cookieNames: List<String>? = null): Int {
        return synchronized(lock) {
            val before = cookies.size
            cookies.removeAll { cookie ->
                cookie.matches(url) && (cookieNames == null || cookie.name in cookieNames)
            }
            persistLocked()
            before - cookies.size
        }
    }

    fun removeAll() {
        synchronized(lock) {
            cookies.clear()
            persistLocked()
        }
    }

    private fun pruneExpiredLocked(now: Long) {
        cookies.removeAll { it.expiresAt <= now }
    }

    /** Only persistent cookies are written out; session cookies stay in memory. */
    private fun persistLocked() {
        val prefs = preferences ?: return
        val stored = cookies
            .filter { it.persistent }
            .joinToString("\n") { encode(it) }
        prefs.edit().putString(KEY_COOKIES, stored).apply()
    }

    private fun encode(cookie: Cookie): String = listOf(
        cookie.name,
        cookie.value,
        cookie.expiresAt.toString(),
        cookie.domain,
        cookie.path,
        cookie.secure.toString(),
        cookie.httpOnly.toString(),
        cookie.hostOnly.toString(),
    ).joinToString("\t") { URLEncoder.encode(it, Charsets.UTF_8.name()) }

    private fun decode(line: String): Cookie? {
        val parts = line.split("\t").map {
            runCatching { URLDecoder.decode(it, Charsets.UTF_8.name()) }.getOrNull() ?: return null
        }
        if (parts.size != 8) return null
        val expiresAt = parts[2].toLongOrNull() ?: return null
        return runCatching {
            Cookie.Builder()
                .name(parts[0])
                .value(parts[1])
                .expiresAt(expiresAt)
                .apply {
                    if (parts[7].toBoolean()) hostOnlyDomain(parts[3]) else domain(parts[3])
                }
                .path(parts[4])
                .apply {
                    if (parts[5].toBoolean()) secure()
                    if (parts[6].toBoolean()) httpOnly()
                }
                .build()
        }.getOrNull()
    }

    private companion object {
        const val PREFS_NAME = "network_cookies"
        const val KEY_COOKIES = "cookies_v1"
    }
}
