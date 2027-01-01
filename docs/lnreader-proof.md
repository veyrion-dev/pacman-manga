# LNReader foundation proof (2027-01-01)

Index: `https://raw.githubusercontent.com/LNReader/lnreader-plugins/plugins/v3.0.0/.dist/plugins.min.json`
— 394 plugins: 20 Arabic, 243 English, rest other languages.

Host libs plugins require: `@libs/fetch`, `cheerio`, `dayjs`,
`htmlparser2`, `@libs/novelStatus`, `@libs/storage`,
`@libs/filterInputs`, `@libs/isAbsoluteUrl`, `@libs/cookie`,
`@libs/pluginError`, etc. Plugins export a default instance;
`popularNovels(page, {showLatestNovels, filters: plugin.filters})`,
`searchNovels`, `parseNovel(path)`, `parseChapter(path)`.

Live full-chain proof (Node host identical in shape to the Dart
QuickJS host):
- Arabic `mknov` (مملكه الروايات): popular 50, details chapters 4,
  chapter text 3,958 chars.
- English `wuxiaworld`: popular 50, chapters 357, chapter 8,351 chars.
- Arabic `arnovel`: popular 12 + search 12 (site later 522).
- English `novelbin`: popular 10, chapters 44.

Health test: all 20 Arabic + first 60 English, popular only,
25s timeout each: **35/80 working (10 ar + 25 en)**. Those 35 are
bundled ready in `assets/lnreader/` (plugin JS + index.json) with
the 495KB esbuild host bundle (cheerio+dayjs+htmlparser2).
Dead/blocked plugins are not bundled; bundled ones can be hidden
and restored. Pornographic-by-name excluded.

Flutter host: flutter_js QuickJS, fresh isolated runtime per call,
Dart fetch bridge (UA, 25s), 45–60s call timeout, runtime always
disposed, plugin code capped 2MB, response body capped 8MB.
Device proof on Ahmed's Infinix still pending.
