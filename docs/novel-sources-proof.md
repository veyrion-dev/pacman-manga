# Novel sources proof (v1.7.0, 2027-01-01)

Proven live from the build environment before UI work:

- **Project Gutenberg via Gutendex** — `GET https://gutendex.com/books?search=pride%20and%20prejudice`
  (follow redirects) returned 200 JSON: Pride and Prejudice id 1342,
  `en`, formats `application/epub+zip`
  (gutenberg.org/ebooks/1342.epub3.images), `text/plain; charset=utf-8`,
  cover jpeg. Direct text download
  `gutenberg.org/cache/epub/1342/pg1342.txt` returned 200, 772,479 bytes.
- **Safahat / Hindawi (Arabic)** — library now at safahat.org (~3,350 free
  Arabic EPUB/PDF books, Hindawi Foundation). Documented markup (confirmed
  by the open-source safahat.koplugin): book pages `/books/<id>/`,
  categories `/books/categories/<slug>/`, search POST `/layout/search/`
  field `keyword`, EPUB at `https://downloads.hindawi.org/books/<id>.epub`.
  From this build environment both safahat.org and downloads.hindawi.org
  answer Cloudflare 403 challenge, so live fetch is blocked *here*; the
  parser is fixture-tested against the documented markup and the source
  is expected to work on Ahmed's phone/network. Friendly localized error
  shown if blocked.
- **Archive.org texts** — advancedsearch `language:ara AND
  mediatype:texts AND format:"EPUB"` returned numFound 25,375; metadata
  API gives EPUB/TXT files per identifier (same route as audiobooks).
  Quality/rights mixed, so it is the third source, filtered by language.

## LNReader plugin host — not in this release (honest scope)

LNReader plugins are arbitrary JavaScript expecting a large host API
(fetch/cheerio-like DOM, storage, settings). A safe QuickJS host is a new
native dependency plus a big API surface, and most community novel
plugins scrape pirated-translation sites. Not feasible safely in this
release; curated built-in sources above ship instead. Revisit later as
its own release if Ahmed wants it.
