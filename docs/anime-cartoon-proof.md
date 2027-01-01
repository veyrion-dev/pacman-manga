# Anime + Cartoon source proof — v1.9.0 (2027-01-01)

Foundation proven live before UI, from the build environment.

## Proven working (ship visible, bundled ready)

- Archive.org advancedsearch + metadata API:
  - `collection:classic_cartoons AND mediatype:movies` → 81 items;
    first item `superman_the_mechanical_monsters` metadata lists a
    playable `*_512kb.mp4`.
  - `collection:animationandcartoons AND mediatype:movies AND
    language:ara` → 24 Arabic items; first item metadata lists a
    playable `IMG_6900.mp4` (h.264).
  - Anime query over animationandcartoons/subject:anime returns
    items with playable MP4 files.
  - Episodes = MP4/M3U8 files in item metadata (smallest first for
    limited internet); SRT/VTT files attach as external subtitles.
- Local video files (mp4/mkv/webm/mov/m3u8 import) — device files,
  always available, saved straight into the partitioned library.
- Official YouTube dubbed channels (Spacetoon, Nickelodeon Arabia)
  open in the in-app browser only; no stream extraction (ToS).

## Researched but NOT proven playable here (hidden, restorable)

- Anime3rb — HTTP 403 from build environment.
- AnimeSlayer (animeslayers.org) — site responds 200; stream
  extraction not proven.
- StarDima / StarDima Kids — connection closed from build env.
- WCO family — needs the Aniyomi anime extension host (a second,
  separate source-api surface from manga); Yuzono index itself is
  reachable (267 extensions in research) but no anime host ships in
  this release.
- Carateen / DimaToon / Cartoony — Cloudstream providers; need that
  runtime or direct parsers, not proven.

Pornographic, torrent/debrid and paid-DRM sources excluded outright,
same policy as manga sources.

## Exact counts shipped

Working visible: Anime 2 (Archive.org en/original, Local),
Cartoon 5 (Archive.org en/original, Archive.org ar/dubbed, Local,
Spacetoon YouTube ar/dubbed, Nickelodeon Arabia YouTube ar/dubbed).
Hidden restorable: Anime 3 (ar subtitled 2, ar dubbed 1),
Cartoon 5 (ar dubbed 4, en dubbed 1).

Honest limit: modern Arabic-subtitled/dubbed catalogue depth depends
on the unproven sources above; they are one tap to restore and try
on Ahmed's network, and a future Aniyomi/Cloudstream host or direct
parsers can promote them to working.
