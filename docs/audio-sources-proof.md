# Audiobook sources — live proof (2027-01-01)

Proven live on 2027-01-01 before building v1.6.0 audiobooks. This file
records what was verified and the catalogue design that follows from it.

## LibriVox API

- The LibriVox API **language filter does not work**: filtering by
  language still returns English results. It therefore cannot drive an
  Arabic catalogue.
- **Title / id search works**, and book sections carry a `listen_url`
  pointing at an archive.org mp3.
- Design consequence: LibriVox is a **secondary, labelled** source used
  for title search only (`librivox.org/api/feed/audiobooks/?title=…`,
  sections from the extended response or
  `librivox.org/api/feed/audiotracks/?project_id=…`). Results are
  language-filtered client-side by the book's own language field.

## Archive.org (primary catalogue)

- `advancedsearch.php` works with collection + language clauses:
  - `collection:librivoxaudio` + `language:ara` returns Arabic books
    (7+ also in `audio_bookspoetry`), e.g.
    `kalilawadimna_2608_librivox` (كليلة ودمنة),
    `kitab_adab_dunya_1107_librivox`,
    `tabai_al-istibdad…1903` (طبائع الاستبداد).
  - `language:eng` returns ~19,271 English books.
- Metadata API `https://archive.org/metadata/<identifier>` lists the
  mp3 files with `length` (duration). Sections often exist in several
  encodings; the app dedupes by section and prefers the **`_64kb`**
  mp3 for size (limited-internet friendly), then the plain file.
- Cover art: `https://archive.org/services/img/<identifier>`.
- Chapter stream URL: `https://archive.org/download/<identifier>/<file>`.
- Design consequence: the catalogue searches
  `(collection:librivoxaudio OR collection:audio_bookspoetry)` with a
  real language filter — Arabic `ara`, English `eng`, or all — plus an
  optional `title:(…)` clause, sorted by downloads.

## RSS podcasts

- User adds any podcast RSS feed URL; the app parses channel
  title/cover and `<item>` audio enclosures (`enclosure url/type`,
  `itunes:duration`) with its own small XML reader — no heavy
  dependency. Episodes become chapters in feed order.

## Local files

- Picked with the existing `file_picker` (mp3/m4a/aac/ogg/opus/wav/flac);
  played from their on-device path. Nothing is uploaded.

## Account sources (no DRM bypass)

- **Arabcast** (مكتبة المنارة, `https://arabcast.org`): listed with a
  credential window. Credentials the user saves go **only** to
  `flutter_secure_storage` (Keystore-backed), are never logged or sent
  anywhere, and sign-in happens by the user on the official site opened
  in the in-app browser (`url_launcher` `inAppBrowserView`; the app has
  no internal webview).
- **Storytel / Audible / Iqraaly**: listed as official web-player links
  opening in the in-app browser. They are DRM-protected: the app
  downloads nothing from them and does not bypass their protection.
  The UI says so in Arabic and English.

## Player

- `just_audio` 0.10.6 + `audio_service` 0.18.19 +
  `flutter_secure_storage` 11.2.0 resolve and analyse clean on
  Flutter 3.50.4 / Dart 3.14.4.
- Background playback + media notification via the audio_service
  foreground service (`mediaPlayback` type, `FOREGROUND_SERVICE` +
  `FOREGROUND_SERVICE_MEDIA_PLAYBACK` + `WAKE_LOCK` permissions,
  `MainActivity : AudioServiceActivity`).
- APK size impact is an estimate until CI builds it: just_audio /
  audio_service / secure-storage are mostly Kotlin/Java + Dart with no
  large native libraries (ExoPlayer/media3 is the bulk, roughly
  1.5–3 MB per split APK). R8 stays **off** (extension host rule), so
  no shrinking offsets this.
- Honest unproven: background playback, notification controls and
  headset buttons on a real device; Arabcast sign-in inside the in-app
  browser; archive.org streaming speed on Ahmed's network.
