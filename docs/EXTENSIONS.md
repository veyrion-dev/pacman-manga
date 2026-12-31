# Extension hosting — how source extensions run inside Pac-Man Manga

Real source-extension APKs (Keiyoushi and other repos, extension-lib
1.6) run inside this app through a Kotlin host; the UI around them is
Flutter.

## Pieces

| Piece | Path | Role |
| --- | --- | --- |
| Vendored `source-api` | `android/source-api/` | Bundled source API (Apache-2.0, licence in `spike/host/LICENSE-source-api.txt`) plus our host layer, as a Gradle library module. |
| Host network layer | `android/source-api/.../eu/kanade/tachiyomi/network/` | `NetworkHelper`, `GET`/`POST`, `awaitSuccess`, interceptors, `AndroidCookieJar`, `JavaScriptEngine` — the FQCNs/signatures extensions link against. Original minimal implementations. |
| Bridge | `android/app/.../ExtensionBridge.kt` | Loads extension APKs, owns loaded sources, exposes everything to Dart over one MethodChannel. |
| Channel | `dev.ahmed.pacmanmanga/extensions` | The only Dart ↔ Kotlin contract (below). |

## How loading works

1. Extension APKs live in private storage, `filesDir/exts/*.apk`, made
   read-only after download (Android 14+ refuses to load writable dex).
2. `loadExtension` reads the archive manifest and enforces the upstream
   contract: `uses-feature tachiyomi.extension`, meta-data
   `tachiyomi.extension.class` (semicolon-separated class names) and
   `tachiyomix.extensionLib == 1.6` (the only supported lib version), and a present signing
   certificate.
3. Classes load through a delegate-last class loader (boot → extension dex
   → host parent), so the extension gets its own bundled code but the
   host's `source-api`, OkHttp, serialization, etc. Each listed class is
   instantiated; a `Source` is registered directly, a `SourceFactory`
   contributes all of `createSources()`. Sources are keyed by `Source.id`.
4. Before any extension code runs, the Injekt bindings extensions expect
   are registered (same set and configuration):

   | Binding | Value |
   | --- | --- |
   | `Application`, `Context` | the app |
   | `eu.kanade.tachiyomi.network.NetworkHelper` | OkHttp client (below) |
   | `kotlinx.serialization.json.Json` | `ignoreUnknownKeys`, `explicitNulls = false` |
   | `kotlinx.serialization.protobuf.ProtoBuf` | default instance |
   | `nl.adaptivity.xmlutil.serialization.XML` | `XML.v1`, ignore unknown children, auto-polymorphic |
   | `eu.kanade.tachiyomi.network.JavaScriptEngine` | QuickJS-backed (below) |

   Dependency versions for everything extensions link against match
   upstream's version catalog (kotlinx-serialization 1.13.0, xmlutil
   1.0.2, QuickJS `547f5b1597` from JitPack, OkHttp 5.5.1, …). Bump them
   together with upstream; an ABI mismatch breaks extension classes at
   load time.

## Network, cookies, JavaScript

- `NetworkHelper.client` is OkHttp with `UncaughtExceptionInterceptor`,
  `UserAgentInterceptor` and `CloudflareInterceptor` (Keiyoushi's base
  source refuses to run without the first and third), 30 s connect/read
  timeouts, and `cloudflareClient` aliasing `client` (deprecated
  since ext-lib 1.5).
- Cookies persist: `AndroidCookieJar` (same FQCN/`get`/`remove`/
  `removeAll` surface as upstream) stores persistent cookies in
  SharedPreferences (`network_cookies`) across restarts; session cookies
  stay in memory; expired cookies are pruned. The reference host delegates to the
  WebView `CookieManager` instead — we have no WebView cookie store to
  share with, so the store is ours.
- `JavaScriptEngine.evaluate(script)` is the real thing, not a stub: the
  same QuickJS Android artifact upstream uses, a fresh runtime per call.
  Scripts get plain ECMAScript — no DOM, timers, or state between calls.
- **Partial — Cloudflare:** `CloudflareInterceptor` is pass-through.
  The reference host detects a challenge and solves it in a WebView, then replays
  the request with the clearance cookie. Sources behind a Cloudflare
  challenge will fail here until a WebView solver is added; everything
  else (including sources that only need the interceptor to exist) works.
- **Partial — no DoH, no HTTP cache, no verbose logging** (host
  network-preference features). Plain system DNS.

## Trust model

Every extension reports its signing certificate fingerprint: SHA-256 of
the first signer, lowercase hex, no separators — the same value a repo
index publishes as `signingKey` (comparison ignores case/colons/spaces).

- `downloadExtension` / `loadExtension` accept `expectedFingerprint`
  (pass the repo's `signingKey`). Mismatch ⇒ refused; on download the
  file is deleted.
- `setTrustedSigningKey {fingerprint, trusted}` pins/unpins a fingerprint
  in SharedPreferences (`extension_trust`). `loadExtension` with
  `requireTrusted: true` refuses anything not pinned.
- Without those arguments loading is permissive, but every result carries
  `fingerprint` and `trusted` so Dart can prompt the user (upstream's
  untrusted-extension dialog) and then pin via `setTrustedSigningKey`.
- `checkExtensionSignature {path, expectedFingerprint?}` inspects a file
  without loading it.

## Repo index format (`index.pb`)

Extension repos publish an index at e.g. `https://…/index.pb`: a
**gzip-compressed protobuf** message (the old `index.min.json` is gone
from Keiyoushi; upstream also accepts JSON variants of the same schema).
Decoding, upstream-style: gunzip if the first two bytes are `1f 8b`, then
protobuf-decode (or JSON if it starts with `{`). The schema
(`NetworkExtensionStore`, field numbers are the protobuf tags):

```
NetworkExtensionStore
  1  name: String
  2  badgeLabel: String
  3  signingKey: String          // SHA-256 fingerprint, see trust model
  4  contact: { 1 website: String }
  5  iconUrl: String?
  101 extensionList: ExtensionList?     // inline, or…
  102 extensionListUrl: String?         // …fetch this (same gzip+protobuf)

ExtensionList
  1  extensions: [Extension]

Extension
  1  name: String
  2  packageName: String
  3  resources: { 1 apkUrl: String, 2 iconUrl: String }
  4  extensionLib: String        // e.g. "1.6"
  5  versionCode: Long
  6  versionName: String
  7  contentWarning: enum        // 0 unspecified, 1 safe, 2 mixed, 3 nsfw
  8  sources: [Source]

Source
  1  id: Long
  2  name: String
  3  language: String
  4  homeUrl: String
  5  mirrorUrls: [String]
  7  message: String?
```

`apkUrl`/`iconUrl` may be relative to the index URL. The Dart side owns
fetching/parsing the index; the bridge only downloads and loads APKs.
Pin the index's `signingKey` with `setTrustedSigningKey` (or pass it as
`expectedFingerprint`) before trusting its extensions.

## Dart contract

Channel: `MethodChannel('dev.ahmed.pacmanmanga/extensions')`.
All calls are async; failures come back as `PlatformException` with code
`extension-error`, the Kotlin exception message, and a stack trace in
`details`. `sourceId` values are the extension's own `Source.id` (Dart
`int`; pass back exactly what `loadExtension`/`listInstalled` returned).

### Extension management

`downloadExtension {url: String, expectedFingerprint?: String}`
→ `{path, bytes, pkg, name, fingerprint, trusted}` (`pkg`/`name`/
`fingerprint` may be null if the file is not a readable APK and no
fingerprint was expected). Downloads into `filesDir/exts`, read-only.

`loadExtension {path: String, expectedFingerprint?: String, requireTrusted?: bool}`
→ `{name, pkg, versionName, versionCode, libVersion, path, fingerprint,
trusted, sources: [{id, name, lang, supportsLatest, configurable}]}`.
Loading the same unchanged file twice returns the cached result.

`listInstalled {}`
→ list of `{path, fileName, pkg, name, versionName, versionCode,
fingerprint, trusted, loadable, libVersion, sources, error}` for every
`filesDir/exts/*.apk`, sorted by file name. Each file is really loaded
(cached), so `sources` matches `loadExtension`; unloadable files have
`loadable: false`, `sources: []`, and `error` set. Call this on startup
to restore installed extensions.

`uninstallExtension {path?: String, pkg?: String}` (one required)
→ `{removed, path, pkg, removedSourceIds}`. Deletes the file and drops
its sources; source preferences and cookies are kept.

`setTrustedSigningKey {fingerprint: String, trusted?: bool = true}`
→ `{fingerprint, trusted, trustedFingerprints: [String]}` (normalized).

`checkExtensionSignature {path: String, expectedFingerprint?: String}`
→ `{path, pkg, fingerprint, trusted, matches}` (`matches` is null when no
expected fingerprint was passed).

### Source preferences

`sourcePreferences {sourceId: int}`
→ `{sourceId, configurable, preferences: [descriptor]}`. For a
non-configurable source: `configurable: false`, empty list. Descriptors
are flattened in screen order (categories included):

```
{key: String?, title: String?, summary: String?,
 type: "switch"|"checkbox"|"list"|"dropdown"|"multiselect"|"edittext"
       |"seekbar"|"category"|"group"|"preference",
 depth: int, enabled: bool, visible: bool,
 defaultValue: dynamic, value: dynamic,       // value = stored ?? default
 entries: [String]?, entryValues: [String]?,  // list/dropdown/multiselect
 min: int?, max: int?}                        // seekbar
```

Values are `bool`/`String`/`int`/`double`/`List<String>` (multi-select).
A list summary may contain `%s` where upstream substitutes the selected
entry label. Note: building the screen attaches it like upstream does, so
declared defaults may be written into the source's preferences.

`setSourcePreference {sourceId: int, key: String, value: dynamic}`
→ `{sourceId, key, value}` (value read back; null after removal). Writes
to the source's SharedPreferences (`source_<id>`), typed by the Dart
value: `bool`/`String`/`int` as-is, `double` stored as float,
`List` stored as a string set, `null` removes the key.

### Browsing / reading

`popular {sourceId, page = 1}`, `latest {sourceId, page = 1}`,
`search {sourceId, query = "", page = 1}` (no filters yet)
→ `{mangas: [manga], hasNextPage: bool}` where manga is
`{title, url, thumbnailUrl, author, artist, description, genre, status,
initialized}`. `status`: 0 unknown, 1 ongoing, 2 completed, 3 licensed,
4 publishing finished, 5 cancelled, 6 on hiatus, 7 dropped, 8 upcoming.

`mangaUpdate {sourceId, mangaUrl: String, title?: String}`
→ `{manga, chapters: [{name, url, number: double, scanlator, dateUpload
(epoch ms), language}]}`. Works after an app restart: if the manga is not
in the in-memory cache it is rebuilt from `mangaUrl` (+ optional `title`)
instead of failing. Persist `mangaUrl` (and title) in the library and
pass them back.

`pages {sourceId, chapterUrl: String, name?: String}` (`chapterName`
accepted as an alias)
→ `[{url, imageUrl}]` in reading order; `imageUrl` may be null for pages
the source resolves lazily. Same restart behaviour: rebuilt from
`chapterUrl` (+ optional `name`) when not cached.

## Proven evidence, and what is not proven

From `spike/RESULTS.md` (2026-12-31), the gate Ahmed set before building
on this: the real Keiyoushi MangaDex extension v1.6.9 (lib 1.6) loaded
through this host and returned live data — 62 sources, popular page,
details, chapters, page list, resolved image URL, search. That proof ran
on a JVM harness with the same class-loading contract as Android (socket
transport substituted with curl because the sandbox blocks direct Java
TCP; all extension code ran for real).

The Android bridge compiles cleanly (`kotlinc` over `source-api` + bridge
+ `MainActivity` against android.jar API 36, flutter.jar and the real
dependency jars). What is **not** proven yet: an actual APK build and
on-device run (local Gradle is blocked by the sandbox proxy; CI workflow
`.github/workflows/build-apk.yml` is prepared but not pushed), the new
ProtoBuf/XML/QuickJS bindings and cookie persistence on device, and
Cloudflare-protected sources (pass-through interceptor, above).

## Known partials (summary)

- Cloudflare challenge solving (WebView) — pass-through only.
- Search filters (`FilterList`) not exposed to Dart yet; search runs with
  an empty filter list.
- Lazy page image resolution (`getImageUrl`) not exposed; `pages` returns
  whatever `imageUrl` the source set, with relative URLs absolutized
  against the page URL as before.
- No DoH / HTTP cache / network preferences.
- Extension updates (comparing installed vs repo versions) are a Dart-side
  concern using `listInstalled` + the repo index; the bridge has no
  update checker.
- Only extension-lib 1.6 loads (same as upstream).
