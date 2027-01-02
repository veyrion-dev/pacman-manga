# Translation system proof (v2.2.0)

Ahmed's design: first time the small local model or the linked AI API
translates; the app accumulates words/phrases with meanings and
context in a translation-memory file; later the local path recognises
the word, pulls its meaning from the file and orders the sentence, so
the API is only needed for hard/new misses. Corrections override
machine output forever.

## What ships

- ML Kit on-device OCR (latin script) + en->ar translation
  (`google_mlkit_text_recognition` / `google_mlkit_translation`
  1.0.3; their Android builds target AGP 9.1.0, checked before
  adding — the flutter_js lesson). Language models download once
  (~30 MB pair, wifi not forced) and then work offline.
- Manga reader: Translate button, Arabic RTL bubbles over the
  recognised speech blocks, tap a bubble to correct it. Auto mode
  translates each page as it opens; on-demand is the default.
- Novel reader: translate one paragraph (long-press) or the whole
  chapter, original / both / translation toggle, tap the Arabic to
  correct it.
- Optional AI API: OpenAI-compatible endpoint + model in settings,
  the user's key only in secure storage (never settings, backups,
  logs or repo), explicit consent switch, used only for hard text
  (long/dense) or forced misses — short plain lines stay local.
- Translation memory file: words, phrases, names, corrections with
  context, per-work and global; glossary protection replaces known
  names/phrases with placeholders before the engine runs and pulls
  the meanings back after; sentence pairs and capitalised names are
  learned from every translation; export/share and import JSON;
  persisted in the store and in app backups.
- Modes off / on-demand / auto and translation font size in
  Settings -> Translation (Arabic + English).

## Proven here

- `test/v220_translation_test.dart` (9 tests): correction override
  and per-work-over-global precedence; export/import merge with
  corrections winning; engine memory hit skips both engines and
  glossary names survive translation; API called only for hard text
  with consent; OpenAI-compatible request shape and response parse
  against a mock client; OCR bubble noise filtering and reading
  order; Arabic punctuation ordering; settings round-trip with no
  key in settings JSON; store/backup persistence of the memory.
- Fixture quality sample (fake local engine + seeded memory):
  "Seo Eun-hyun, I will protect you." -> the pinned name
  «سيو أون هيون» is pulled from the file and the rest is translated
  and ordered around it; the second identical line is served from
  memory with zero engine calls.
- Screenshots inspected: manga bubble overlay, novel reader and
  translation settings under `build-evidence/noun-translation-*.png`
  (Arabic tofu is the known test-font issue, not the device).

## Not proven yet

- ML Kit OCR/translation quality and model download on Ahmed's
  Infinix HOT 50 and network; real manga bubble placement on a live
  chapter page; a real AI API account call. Device proof pending
  after publish.
