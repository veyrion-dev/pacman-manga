package eu.kanade.tachiyomi.network.interceptor

import java.io.IOException
import okhttp3.Interceptor
import okhttp3.Response

/** Host interceptors with the FQCNs extensions check for. Original code. */
class UncaughtExceptionInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response =
        try {
            chain.proceed(chain.request())
        } catch (e: IOException) {
            throw e
        } catch (e: Exception) {
            throw IOException(e)
        }
}

class UserAgentInterceptor(private val userAgentProvider: () -> String) : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val ua = userAgentProvider()
        return if (ua.isNotEmpty() && request.header("User-Agent") == null) {
            chain.proceed(request.newBuilder().header("User-Agent", ua).build())
        } else {
            chain.proceed(request)
        }
    }
}

/**
 * Presence-checked by Keiyoushi's base source. Upstream solves Cloudflare
 * challenges in a WebView; this host version is pass-through for now
 * (documented partial: Cloudflare-protected sources may fail).
 */
class CloudflareInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response =
        chain.proceed(chain.request())
}
