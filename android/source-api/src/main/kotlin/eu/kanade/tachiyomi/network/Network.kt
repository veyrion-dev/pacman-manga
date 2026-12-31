package eu.kanade.tachiyomi.network

import android.content.Context
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor
import eu.kanade.tachiyomi.network.interceptor.UncaughtExceptionInterceptor
import eu.kanade.tachiyomi.network.interceptor.UserAgentInterceptor
import okhttp3.Call
import okhttp3.FormBody
import okhttp3.Headers
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.Response
import rx.Observable
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine

/**
 * Host network layer with the same FQCN/signatures extensions expect from
 * Mihon's core. Original minimal implementation for the Flutter host:
 * OkHttp client with a default User-Agent and a persistent cookie jar
 * (SharedPreferences-backed when a [Context] is given, as the bridge does);
 * no Cloudflare WebView challenge solving, no DoH (documented partials vs
 * upstream, see docs/EXTENSIONS.md).
 */
class NetworkHelper(
    context: Context? = null,
    private val extraInterceptors: List<okhttp3.Interceptor> = emptyList(),
) {

    /** Kept for callers/tests that built the helper without a context. */
    constructor(extraInterceptors: List<okhttp3.Interceptor>) : this(null, extraInterceptors)

    /** Persistent cookie jar, same property name/type upstream exposes. */
    val cookieJar = AndroidCookieJar(context)

    val client: OkHttpClient = OkHttpClient.Builder()
        .cookieJar(cookieJar)
        .addInterceptor(UncaughtExceptionInterceptor())
        .addInterceptor(UserAgentInterceptor { defaultUserAgentProvider() })
        .addInterceptor(CloudflareInterceptor())
        .apply { extraInterceptors.forEach { addInterceptor(it) } }
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .build()

    val cloudflareClient: OkHttpClient get() = client

    val defaultUserAgentProvider: () -> String = {
        "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36"
    }
}

class HttpException(val code: Int, message: String) : IOException(message) {
    // Extensions compiled against the original API call the one-arg form;
    // a Kotlin default argument alone does not create that constructor.
    constructor(code: Int) : this(code, "HTTP error $code")
}

interface ProgressListener {
    fun update(bytesRead: Long, contentLength: Long, done: Boolean)
}

fun GET(url: String, headers: Headers = Headers.headersOf(), cache: CacheControl = CacheControl.DEFAULT): Request =
    Request.Builder().url(url).headers(headers).build()

fun POST(
    url: String,
    headers: Headers = Headers.headersOf(),
    body: RequestBody = FormBody.Builder().build(),
    cache: CacheControl = CacheControl.DEFAULT,
): Request = Request.Builder().url(url).headers(headers).post(body).build()

enum class CacheControl { DEFAULT, NO_CACHE, ONLY_IF_CACHED, FORCE_NETWORK }

fun Call.asObservableSuccess(): Observable<Response> = Observable.fromCallable {
    val response = execute()
    if (!response.isSuccessful) {
        response.close()
        throw HttpException(response.code)
    }
    response
}

suspend fun Call.awaitSuccess(): Response = suspendCancellableCoroutine { cont ->
    cont.invokeOnCancellation { cancel() }
    enqueue(object : okhttp3.Callback {
        override fun onFailure(call: Call, e: IOException) {
            if (cont.isActive) cont.resumeWithException(e)
        }
        override fun onResponse(call: Call, response: Response) {
            if (!response.isSuccessful) {
                val code = response.code
                response.close()
                if (cont.isActive) cont.resumeWithException(HttpException(code))
            } else if (cont.isActive) {
                cont.resume(response)
            }
        }
    })
}

fun OkHttpClient.newCachelessCallWithProgress(
    request: Request,
    listener: ProgressListener,
    existingSize: Long = 0,
): Call = newCall(request)
