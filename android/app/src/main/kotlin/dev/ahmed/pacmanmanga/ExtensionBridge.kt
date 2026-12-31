package dev.ahmed.pacmanmanga

import android.app.Application
import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import androidx.preference.CheckBoxPreference
import androidx.preference.DropDownPreference
import androidx.preference.EditTextPreference
import androidx.preference.ListPreference
import androidx.preference.MultiSelectListPreference
import androidx.preference.Preference
import androidx.preference.PreferenceCategory
import androidx.preference.PreferenceGroup
import androidx.preference.PreferenceManager
import androidx.preference.SeekBarPreference
import androidx.preference.SwitchPreference
import androidx.preference.TwoStatePreference
import dalvik.system.DelegateLastClassLoader
import dalvik.system.PathClassLoader
import eu.kanade.tachiyomi.network.JavaScriptEngine
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.source.ConfigurableSource
import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.SourceFactory
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.preferenceKey
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.Collections
import java.util.Enumeration
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.json.Json
import kotlinx.serialization.protobuf.ProtoBuf
import nl.adaptivity.xmlutil.XmlDeclMode
import nl.adaptivity.xmlutil.core.XmlVersion
import nl.adaptivity.xmlutil.serialization.XML
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.FullTypeReference
import uy.kohesive.injekt.api.InjektModule
import uy.kohesive.injekt.api.InjektRegistrar

/**
 * Hosts real extension APKs inside this Flutter app.
 *
 * Mirrors upstream ExtensionLoader: read manifest metadata
 * (tachiyomi.extension.class, tachiyomix.extensionLib), verify lib version
 * and signature presence, load classes with a delegate-last class loader
 * whose parent is the app class loader (which provides source-api and the
 * host layer), instantiate Source/SourceFactory, and expose calls to Dart
 * over a MethodChannel. Full contract: docs/EXTENSIONS.md.
 *
 * Trust model: every loaded/downloaded extension reports its signing
 * certificate SHA-256 fingerprint. Dart may pass the repo index's
 * `signingKey` as `expectedFingerprint` to download/load (mismatch is
 * refused), and may pin trusted fingerprints with `setTrustedSigningKey`;
 * `requireTrusted: true` on load then refuses anything not pinned.
 * Without those arguments loading is permissive (spike behaviour) but the
 * fingerprint/trusted flags are still returned so Dart can prompt.
 */
class ExtensionBridge(private val context: Context) : MethodChannel.MethodCallHandler {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val sources = mutableMapOf<Long, Source>()
    private val sourcePathById = mutableMapOf<Long, String>()
    private val loadedByPath = mutableMapOf<String, Pair<String, Map<String, Any?>>>()
    private val mangaCache = mutableMapOf<String, SManga>()
    private val chapterCache = mutableMapOf<String, SChapter>()
    private var injektReady = false

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        scope.launch {
            try {
                val value = withContext(Dispatchers.IO) { handle(call) }
                result.success(value)
            } catch (e: Throwable) {
                result.error("extension-error", e.message ?: e.javaClass.simpleName, e.stackTraceToString())
            }
        }
    }

    private suspend fun handle(call: MethodCall): Any? = when (call.method) {
        "downloadExtension" -> downloadExtension(
            call.argument<String>("url")!!,
            call.argument<String>("expectedFingerprint"),
        )
        "loadExtension" -> loadExtension(
            call.argument<String>("path")!!,
            call.argument<String>("expectedFingerprint"),
            call.argument<Boolean>("requireTrusted") ?: false,
        )
        "listInstalled" -> listInstalled()
        "uninstallExtension" -> uninstallExtension(
            call.argument<String>("path"),
            call.argument<String>("pkg"),
        )
        "setTrustedSigningKey" -> setTrustedSigningKey(
            call.argument<String>("fingerprint")!!,
            call.argument<Boolean>("trusted") ?: true,
        )
        "checkExtensionSignature" -> checkExtensionSignature(
            call.argument<String>("path")!!,
            call.argument<String>("expectedFingerprint"),
        )
        "sourcePreferences" -> sourcePreferences(call.argument<Number>("sourceId")!!.toLong())
        "setSourcePreference" -> setSourcePreference(
            call.argument<Number>("sourceId")!!.toLong(),
            call.argument<String>("key")!!,
            call.argument<Any>("value"),
        )
        "popular" -> popular(call.argument<Number>("sourceId")!!.toLong(), call.argument<Int>("page") ?: 1)
        "latest" -> latest(call.argument<Number>("sourceId")!!.toLong(), call.argument<Int>("page") ?: 1)
        "search" -> search(
            call.argument<Number>("sourceId")!!.toLong(),
            call.argument<String>("query") ?: "",
            call.argument<Int>("page") ?: 1,
        )
        "mangaUpdate" -> mangaUpdate(
            call.argument<Number>("sourceId")!!.toLong(),
            call.argument<String>("mangaUrl")!!,
            call.argument<String>("title"),
        )
        "pages" -> pages(
            call.argument<Number>("sourceId")!!.toLong(),
            call.argument<String>("chapterUrl")!!,
            call.argument<String>("name") ?: call.argument<String>("chapterName"),
        )
        else -> throw IllegalArgumentException("Unknown method ${call.method}")
    }

    @OptIn(ExperimentalSerializationApi::class)
    private fun ensureInjekt() {
        if (injektReady) return
        val app = context.applicationContext as Application
        // Same binding set upstream exposes to extensions
        // (same configurations as upstream).
        val network = NetworkHelper(context = app)
        val json = Json {
            ignoreUnknownKeys = true
            explicitNulls = false
        }
        val xml = XML.v1 {
            policy {
                ignoreUnknownChildren()
                autoPolymorphic = true
            }
            xmlDeclMode = XmlDeclMode.Charset
            xmlVersion = XmlVersion.XML10
            setIndent(2)
        }
        val javaScriptEngine = JavaScriptEngine(app)
        Injekt.importModule(object : InjektModule {
            override fun InjektRegistrar.registerInjectables() {
                addSingleton(object : FullTypeReference<Application>() {}, app)
                addSingleton(object : FullTypeReference<Context>() {}, app)
                addSingleton(object : FullTypeReference<NetworkHelper>() {}, network)
                addSingleton(object : FullTypeReference<Json>() {}, json)
                addSingleton(object : FullTypeReference<ProtoBuf>() {}, ProtoBuf)
                addSingleton(object : FullTypeReference<XML>() {}, xml)
                addSingleton(object : FullTypeReference<JavaScriptEngine>() {}, javaScriptEngine)
            }
        })
        injektReady = true
    }

    // -- Trust ---------------------------------------------------------------

    private val trustPreferences
        get() = context.getSharedPreferences(TRUST_PREFS, Context.MODE_PRIVATE)

    private fun trustedFingerprints(): Set<String> =
        trustPreferences.getStringSet(KEY_TRUSTED, emptySet()).orEmpty()

    private fun normalizeFingerprint(fingerprint: String): String =
        fingerprint.lowercase().replace(":", "").replace(" ", "").trim()

    private fun isTrusted(fingerprint: String?): Boolean =
        fingerprint != null && normalizeFingerprint(fingerprint) in trustedFingerprints()

    private fun setTrustedSigningKey(fingerprint: String, trusted: Boolean): Map<String, Any?> {
        val normalized = normalizeFingerprint(fingerprint)
        require(normalized.isNotEmpty()) { "Empty signing-key fingerprint" }
        val updated = trustedFingerprints().toMutableSet()
        if (trusted) updated += normalized else updated -= normalized
        trustPreferences.edit().putStringSet(KEY_TRUSTED, updated).apply()
        return mapOf(
            "fingerprint" to normalized,
            "trusted" to trusted,
            "trustedFingerprints" to updated.sorted(),
        )
    }

    /** SHA-256 of the first signing certificate, lowercase hex, or null if unsigned/unreadable. */
    private fun signingFingerprint(pkgInfo: PackageInfo): String? {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            pkgInfo.signingInfo?.apkContentsSigners
        } else {
            @Suppress("DEPRECATION") pkgInfo.signatures
        }
        val first = signatures?.firstOrNull() ?: return null
        return MessageDigest.getInstance("SHA-256").digest(first.toByteArray())
            .joinToString("") { "%02x".format(it) }
    }

    private fun checkExtensionSignature(path: String, expectedFingerprint: String?): Map<String, Any?> {
        val pkgInfo = archiveInfo(path)
        val fingerprint = signingFingerprint(pkgInfo)
        return mapOf(
            "path" to path,
            "pkg" to pkgInfo.packageName,
            "fingerprint" to fingerprint,
            "trusted" to isTrusted(fingerprint),
            "matches" to expectedFingerprint?.let {
                fingerprint != null && normalizeFingerprint(it) == fingerprint
            },
        )
    }

    private fun verifyFingerprint(path: String, fingerprint: String?, expectedFingerprint: String?) {
        if (expectedFingerprint == null) return
        if (fingerprint == null || normalizeFingerprint(expectedFingerprint) != fingerprint) {
            throw SecurityException(
                "Signing-key mismatch for $path: expected " +
                    "${normalizeFingerprint(expectedFingerprint)}, got ${fingerprint ?: "unsigned"}",
            )
        }
    }

    // -- Extension files -----------------------------------------------------

    private fun extensionsDir(): File = File(context.filesDir, "exts").apply { mkdirs() }

    private fun archiveInfo(path: String): PackageInfo {
        @Suppress("DEPRECATION")
        val flags = PackageManager.GET_CONFIGURATIONS or
            PackageManager.GET_META_DATA or
            PackageManager.GET_SIGNATURES or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                PackageManager.GET_SIGNING_CERTIFICATES
            } else {
                0
            }
        return context.packageManager.getPackageArchiveInfo(path, flags)
            ?: throw IllegalArgumentException("Not a valid APK: $path")
    }

    /** Download an extension APK into private storage (read-only, Android 14+). */
    private fun downloadExtension(url: String, expectedFingerprint: String?): Map<String, Any?> {
        val dir = extensionsDir()
        val name = url.substringAfterLast('/').substringBefore('?')
            .ifBlank { "extension.apk" }
        val target = File(dir, name)
        // Download to a .part file with explicit timeouts/UA and an
        // HTTP status check, then rename: a failed download must never
        // leave a truncated APK that later fails to load mysteriously.
        val part = File(dir, "$name.part")
        if (part.exists()) { part.setWritable(true); part.delete() }
        val connection = URL(url).openConnection() as HttpURLConnection
        connection.connectTimeout = 30_000
        connection.readTimeout = 60_000
        connection.instanceFollowRedirects = true
        connection.setRequestProperty("User-Agent", "PacManManga/1.1")
        val code = connection.responseCode
        if (code !in 200..299) {
            throw IllegalStateException("Extension download HTTP $code: $url")
        }
        connection.inputStream.use { input ->
            part.outputStream().use { input.copyTo(it) }
        }
        if (part.length() == 0L) {
            part.delete()
            throw IllegalStateException("Extension download empty: $url")
        }
        if (target.exists()) { target.setWritable(true); target.delete() }
        if (!part.renameTo(target)) {
            part.copyTo(target, overwrite = true)
            part.delete()
        }
        target.setReadOnly()
        // A re-download replaces whatever was loaded from this path before.
        loadedByPath.remove(target.absolutePath)

        val pkgInfo = runCatching { archiveInfo(target.absolutePath) }.getOrNull()
            ?: throw IllegalArgumentException(
                "Downloaded file is not a valid extension APK (${target.length()} bytes): $url",
            )
        val fingerprint = pkgInfo?.let { signingFingerprint(it) }
        try {
            verifyFingerprint(target.absolutePath, fingerprint, expectedFingerprint)
        } catch (e: SecurityException) {
            target.setWritable(true)
            target.delete()
            throw e
        }
        return mapOf(
            "path" to target.absolutePath,
            "bytes" to target.length(),
            "pkg" to pkgInfo?.packageName,
            "name" to pkgInfo?.applicationInfo?.metaData?.getString("tachiyomix.name"),
            "fingerprint" to fingerprint,
            "trusted" to isTrusted(fingerprint),
        )
    }

    private fun loadExtension(
        path: String,
        expectedFingerprint: String? = null,
        requireTrusted: Boolean = false,
    ): Map<String, Any?> {
        ensureInjekt()
        val file = File(path)
        require(file.exists()) { "Extension file not found: $path" }
        if (file.canWrite()) file.setReadOnly()

        val pkgInfo = archiveInfo(path)
        val fingerprint = signingFingerprint(pkgInfo)
        verifyFingerprint(path, fingerprint, expectedFingerprint)
        if (requireTrusted && !isTrusted(fingerprint)) {
            throw SecurityException(
                "Extension ${pkgInfo.packageName} is not trusted " +
                    "(fingerprint ${fingerprint ?: "unsigned"}); pin it with setTrustedSigningKey first",
            )
        }

        val stamp = "${file.length()}:${file.lastModified()}"
        loadedByPath[path]?.let { (cachedStamp, cached) ->
            if (cachedStamp == stamp) return cached
        }

        val appInfo = pkgInfo.applicationInfo
            ?: throw IllegalArgumentException("Missing application info")
        if (appInfo.sourceDir == null) appInfo.sourceDir = path
        if (appInfo.publicSourceDir == null) appInfo.publicSourceDir = path
        val meta = appInfo.metaData
            ?: throw IllegalArgumentException("Missing extension metadata")

        val isExtension = pkgInfo.reqFeatures.orEmpty().any { it.name == "tachiyomi.extension" }
        require(isExtension) { "Package ${pkgInfo.packageName} is not an extension" }

        val libVersion = meta.getFloat("tachiyomix.extensionLib")
            .takeUnless { it == 0.0f }?.toString()?.toDouble()
        require(libVersion == 1.6) { "Unsupported extension lib version: $libVersion (supported: 1.6)" }

        require(fingerprint != null) { "Extension is not signed" }

        val sourceClasses = meta.getString("tachiyomi.extension.class")
        require(!sourceClasses.isNullOrBlank()) { "Missing tachiyomi.extension.class metadata" }

        val classLoader = delegateLastClassLoader(path, context.classLoader)
        val loaded = mutableListOf<Source>()
        for (raw in sourceClasses.split(";")) {
            val className = raw.trim().let {
                if (it.startsWith(".")) pkgInfo.packageName + it else it
            }
            val obj = Class.forName(className, false, classLoader)
                .getDeclaredConstructor().newInstance()
            when (obj) {
                is Source -> loaded += obj
                is SourceFactory -> loaded += obj.createSources()
                else -> throw IllegalArgumentException("Unknown source class type: ${obj.javaClass}")
            }
        }
        loaded.forEach {
            sources[it.id] = it
            sourcePathById[it.id] = path
        }
        val result = mapOf(
            "name" to (meta.getString("tachiyomix.name") ?: pkgInfo.packageName),
            "pkg" to pkgInfo.packageName,
            "versionName" to (pkgInfo.versionName ?: ""),
            "versionCode" to versionCodeOf(pkgInfo),
            "libVersion" to libVersion,
            "path" to path,
            "fingerprint" to fingerprint,
            "trusted" to isTrusted(fingerprint),
            "sources" to loaded.map { sourceMap(it) },
        )
        loadedByPath[path] = stamp to result
        return result
    }

    private fun versionCodeOf(pkgInfo: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            pkgInfo.longVersionCode
        } else {
            @Suppress("DEPRECATION") pkgInfo.versionCode.toLong()
        }

    private fun sourceMap(source: Source): Map<String, Any?> = mapOf(
        "id" to source.id,
        "name" to source.name,
        "lang" to source.lang,
        "supportsLatest" to source.supportsLatest,
        "configurable" to (source is ConfigurableSource),
    )

    /**
     * Scan private extension storage. Each file is actually loaded (cached
     * after the first load) so `sources` is real; files that fail to load
     * are still listed with `loadable: false` and the error.
     */
    private fun listInstalled(): List<Map<String, Any?>> {
        val files = extensionsDir().listFiles { file -> file.isFile && file.name.endsWith(".apk") }
            .orEmpty()
            .sortedBy { it.name.lowercase() }
        return files.map { file ->
            val pkgInfo = runCatching { archiveInfo(file.absolutePath) }.getOrNull()
            val fingerprint = pkgInfo?.let { signingFingerprint(it) }
            val base = mutableMapOf<String, Any?>(
                "path" to file.absolutePath,
                "fileName" to file.name,
                "pkg" to pkgInfo?.packageName,
                "name" to (
                    pkgInfo?.applicationInfo?.metaData?.getString("tachiyomix.name")
                        ?: pkgInfo?.packageName
                        ?: file.name
                    ),
                "versionName" to (pkgInfo?.versionName ?: ""),
                "versionCode" to pkgInfo?.let { versionCodeOf(it) },
                "fingerprint" to fingerprint,
                "trusted" to isTrusted(fingerprint),
            )
            try {
                val loaded = loadExtension(file.absolutePath)
                base["loadable"] = true
                base["libVersion"] = loaded["libVersion"]
                base["sources"] = loaded["sources"]
                base["error"] = null
            } catch (e: Throwable) {
                base["loadable"] = false
                base["libVersion"] = null
                base["sources"] = emptyList<Any>()
                base["error"] = e.message ?: e.javaClass.simpleName
            }
            base
        }
    }

    private fun uninstallExtension(path: String?, pkg: String?): Map<String, Any?> {
        require(path != null || pkg != null) { "uninstallExtension needs a path or a pkg" }
        val file = if (path != null) {
            File(path)
        } else {
            extensionsDir().listFiles { it.isFile && it.name.endsWith(".apk") }.orEmpty()
                .firstOrNull { candidate ->
                    runCatching { archiveInfo(candidate.absolutePath).packageName }.getOrNull() == pkg
                }
        }
        if (file == null || !file.exists()) {
            return mapOf(
                "removed" to false,
                "path" to path,
                "pkg" to pkg,
                "removedSourceIds" to emptyList<Long>(),
            )
        }
        val absolutePath = file.absolutePath
        val removedSourceIds = sourcePathById.filterValues { it == absolutePath }.keys.toList()
        removedSourceIds.forEach {
            sources.remove(it)
            sourcePathById.remove(it)
        }
        loadedByPath.remove(absolutePath)
        // Cached manga/chapters may belong to the removed sources; dropping
        // the whole cache is safe because mangaUpdate/pages can rebuild
        // their inputs from URLs.
        mangaCache.clear()
        chapterCache.clear()
        val removedPkg = runCatching { archiveInfo(absolutePath).packageName }.getOrNull() ?: pkg
        file.setWritable(true)
        val removed = file.delete()
        return mapOf(
            "removed" to removed,
            "path" to absolutePath,
            "pkg" to removedPkg,
            "removedSourceIds" to removedSourceIds,
        )
    }

    // -- Source preferences ----------------------------------------------------

    /**
     * Preference descriptors for a [ConfigurableSource], flattened in screen
     * order (categories included, with `depth`). Values come from the
     * source's own SharedPreferences (`source_<id>`), falling back to the
     * preference's declared default.
     */
    private suspend fun sourcePreferences(sourceId: Long): Map<String, Any?> {
        val source = source(sourceId)
        if (source !is ConfigurableSource) {
            return mapOf(
                "sourceId" to sourceId,
                "configurable" to false,
                "preferences" to emptyList<Any>(),
            )
        }
        ensureInjekt()
        // Preference objects are Android UI classes; build them on the main
        // thread like upstream's preference screen does.
        val descriptors = withContext(Dispatchers.Main) {
            val manager = PreferenceManager(context)
            manager.setSharedPreferencesName(source.preferenceKey())
            val screen = manager.createPreferenceScreen(context)
            source.setupPreferenceScreen(screen)
            // Attaching dispatches initial values (persisted or default)
            // into each preference, same as showing the upstream screen.
            manager.setPreferences(screen)
            val prefs = source.getSourcePreferences()
            buildList { collectPreferences(screen, 0, prefs.all, this) }
        }
        return mapOf(
            "sourceId" to sourceId,
            "configurable" to true,
            "preferences" to descriptors,
        )
    }

    private fun collectPreferences(
        group: PreferenceGroup,
        depth: Int,
        stored: Map<String, *>,
        out: MutableList<Map<String, Any?>>,
    ) {
        for (index in 0 until group.preferenceCount) {
            val preference = group.getPreference(index)
            out += preferenceDescriptor(preference, depth, stored)
            if (preference is PreferenceGroup) {
                collectPreferences(preference, depth + 1, stored, out)
            }
        }
    }

    private fun preferenceDescriptor(
        preference: Preference,
        depth: Int,
        stored: Map<String, *>,
    ): Map<String, Any?> {
        val defaultValue = defaultValueOf(preference)
        val key = preference.key
        val value = if (key != null && stored.containsKey(key)) stored[key] else defaultValue
        return mapOf(
            "key" to key,
            "title" to preference.title?.toString(),
            "summary" to preference.summary?.toString(),
            "type" to preferenceType(preference),
            "depth" to depth,
            "enabled" to preference.isEnabled,
            "visible" to preference.isVisible,
            "defaultValue" to channelValue(defaultValue),
            "value" to channelValue(value),
            "entries" to when (preference) {
                is ListPreference -> preference.entries?.map { it.toString() }
                is MultiSelectListPreference -> preference.entries?.map { it.toString() }
                else -> null
            },
            "entryValues" to when (preference) {
                is ListPreference -> preference.entryValues?.map { it.toString() }
                is MultiSelectListPreference -> preference.entryValues?.map { it.toString() }
                else -> null
            },
            "min" to (preference as? SeekBarPreference)?.min,
            "max" to (preference as? SeekBarPreference)?.max,
        )
    }

    private fun preferenceType(preference: Preference): String = when (preference) {
        is PreferenceCategory -> "category"
        is DropDownPreference -> "dropdown"
        is ListPreference -> "list"
        is MultiSelectListPreference -> "multiselect"
        is SwitchPreference -> "switch"
        is CheckBoxPreference -> "checkbox"
        is TwoStatePreference -> "switch"
        is EditTextPreference -> "edittext"
        is SeekBarPreference -> "seekbar"
        is PreferenceGroup -> "group"
        else -> "preference"
    }

    /** AndroidX keeps the declared default in a private field; there is no getter. */
    private fun defaultValueOf(preference: Preference): Any? = runCatching {
        val field = Preference::class.java.getDeclaredField("mDefaultValue")
        field.isAccessible = true
        field.get(preference)
    }.getOrNull()

    private fun channelValue(value: Any?): Any? = when (value) {
        is Set<*> -> value.map { it.toString() }
        is Float -> value.toDouble()
        else -> value
    }

    /**
     * Write one value into the source's SharedPreferences (`source_<id>`),
     * typed by the Dart value: Boolean/String/Int/Long/Double as-is,
     * List as a string set (multi-select), null removes the key.
     */
    private fun setSourcePreference(sourceId: Long, key: String, value: Any?): Map<String, Any?> {
        val source = source(sourceId)
        ensureInjekt()
        val prefs = if (source is ConfigurableSource) {
            source.getSourcePreferences()
        } else {
            context.getSharedPreferences("source_$sourceId", Context.MODE_PRIVATE)
        }
        val editor = prefs.edit()
        when (value) {
            null -> editor.remove(key)
            is Boolean -> editor.putBoolean(key, value)
            is String -> editor.putString(key, value)
            is Int -> editor.putInt(key, value)
            is Long -> editor.putLong(key, value)
            is Double -> editor.putFloat(key, value.toFloat())
            is List<*> -> editor.putStringSet(key, value.map { it.toString() }.toSet())
            else -> throw IllegalArgumentException(
                "Unsupported preference value type: ${value.javaClass.simpleName}",
            )
        }
        editor.apply()
        return mapOf(
            "sourceId" to sourceId,
            "key" to key,
            "value" to channelValue(prefs.all[key]),
        )
    }

    // -- Source calls ----------------------------------------------------------

    private fun source(id: Long): Source =
        sources[id] ?: throw IllegalStateException("Source $id not loaded; load the extension first")

    private fun cacheKey(sourceId: Long, url: String): String = "$sourceId\n$url"

    private fun mangaMap(sourceId: Long, manga: SManga): Map<String, Any?> {
        mangaCache[cacheKey(sourceId, manga.url)] = manga
        return mapOf(
            "title" to manga.title,
            "url" to manga.url,
            "thumbnailUrl" to manga.thumbnail_url,
            "author" to manga.author,
            "artist" to manga.artist,
            "description" to manga.description,
            "genre" to manga.genre,
            "status" to manga.status,
            "initialized" to manga.initialized,
        )
    }

    private suspend fun popular(sourceId: Long, page: Int): Map<String, Any?> {
        val result = source(sourceId).getPopularManga(page)
        return mapOf(
            "mangas" to result.mangas.map { mangaMap(sourceId, it) },
            "hasNextPage" to result.hasNextPage,
        )
    }

    private suspend fun latest(sourceId: Long, page: Int): Map<String, Any?> {
        val result = source(sourceId).getLatestUpdates(page)
        return mapOf(
            "mangas" to result.mangas.map { mangaMap(sourceId, it) },
            "hasNextPage" to result.hasNextPage,
        )
    }

    private suspend fun search(sourceId: Long, query: String, page: Int): Map<String, Any?> {
        val result = source(sourceId).getSearchManga(page, query, FilterList())
        return mapOf(
            "mangas" to result.mangas.map { mangaMap(sourceId, it) },
            "hasNextPage" to result.hasNextPage,
        )
    }

    private suspend fun mangaUpdate(sourceId: Long, mangaUrl: String, title: String?): Map<String, Any?> {
        // After an app restart the cache is empty; rebuild the SManga from
        // the URL Dart persisted instead of failing. Sources key their
        // detail/chapter requests off url (title is a fallback some use).
        val manga = mangaCache[cacheKey(sourceId, mangaUrl)] ?: SManga.create().apply {
            url = mangaUrl
            this.title = title ?: ""
        }
        val update = source(sourceId).getMangaUpdate(
            manga,
            emptyList(),
            fetchDetails = true,
            fetchChapters = true,
        )
        val details = update.manga()
        val chapters = update.chapters()
        chapters.forEach { chapterCache[cacheKey(sourceId, it.url)] = it }
        return mapOf(
            "manga" to mangaMap(sourceId, details),
            "chapters" to chapters.map {
                mapOf(
                    "name" to it.name,
                    "url" to it.url,
                    "number" to it.chapter_number.toDouble(),
                    "scanlator" to it.scanlator,
                    "dateUpload" to it.date_upload,
                    "language" to it.language,
                )
            },
        )
    }

    private suspend fun pages(sourceId: Long, chapterUrl: String, name: String?): List<Map<String, Any?>> {
        // Same restart story as mangaUpdate: rebuild the SChapter from URL.
        val chapter = chapterCache[cacheKey(sourceId, chapterUrl)] ?: SChapter.create().apply {
            url = chapterUrl
            this.name = name ?: ""
        }
        return source(sourceId).getPageList(chapter).map { page ->
            val imageUrl = page.imageUrl
            val resolved = if (imageUrl?.startsWith("/") == true) {
                page.url.substringBefore(",") + imageUrl
            } else {
                imageUrl
            }
            mapOf("url" to page.url, "imageUrl" to resolved)
        }
    }

    companion object {
        const val CHANNEL = "dev.ahmed.pacmanmanga/extensions"
        private const val TRUST_PREFS = "extension_trust"
        private const val KEY_TRUSTED = "trusted_fingerprints"
    }
}

/** Delegate-last: boot loader, then extension dex, then host (parent). */
private fun delegateLastClassLoader(dexPath: String, parent: ClassLoader): ClassLoader =
    if (Build.VERSION.SDK_INT >= 36) {
        DelegateLastClassLoader(dexPath, null, parent)
    } else {
        DelegateLastPathClassLoader(dexPath, null, parent)
    }

private class DelegateLastPathClassLoader(
    dexPath: String,
    librarySearchPath: String?,
    parent: ClassLoader,
) : PathClassLoader(dexPath, librarySearchPath, parent) {

    private val bootClassLoader: ClassLoader? = Any::class.java.classLoader

    override fun loadClass(name: String?, resolve: Boolean): Class<*> {
        findLoadedClass(name)?.let { return it }
        if (bootClassLoader != null) {
            try {
                return bootClassLoader.loadClass(name)
            } catch (_: ClassNotFoundException) {
            }
        }
        val fromOwn = try {
            return findClass(name)
        } catch (e: ClassNotFoundException) {
            e
        }
        return try {
            parent.loadClass(name)
        } catch (_: ClassNotFoundException) {
            throw fromOwn
        }
    }

    override fun getResource(name: String?): URL? =
        bootClassLoader?.getResource(name) ?: findResource(name) ?: parent?.getResource(name)

    override fun getResources(name: String?): Enumeration<URL> {
        val resources = buildList {
            bootClassLoader?.getResources(name)?.let { addAll(it.toList()) }
            findResources(name)?.let { addAll(it.toList()) }
            parent?.getResources(name)?.let { addAll(it.toList()) }
        }
        return Collections.enumeration(resources)
    }
}
