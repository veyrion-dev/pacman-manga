# Rust acceleration proof — v1.10.0 (2027-01-01)

Measured locally on this machine, real fixture files, release builds.
Dart = the existing fallback implementation; Rust = pacman_core 2.0.

| Path | Fixture | Dart | Rust | Speedup |
|---|---|---|---|---|
| EPUB unpack | 200 chapters, 400 KB epub | 25.14 ms | 11.73 ms | 2.1x |
| Local search | 10,000 ar/en titles | 50.09 ms | 5.86 ms | 8.5x |
| Audio metadata + art | ID3 + 323 KB artwork | 1.37 ms | 0.13 ms | 10x |
| Subtitle parse | 2,000 SRT cues | 9.67 ms | 1.08 ms | 9x |
| Cover thumbnail | 720x1080 JPEG 323 KB -> 360px | 7.52 ms (Flutter codec decode only) | 13.33 ms (decode+resize+JPEG encode) | slower first time |

Cover honesty: Rust thumbnailing is slower than the Flutter codec for
a single decode. Its win is the cached 360px JPEG (~71 KB vs 323 KB
original) reused on every scroll/restart instead of re-decoding the
full cover. It only runs for covers over 512 KB; smaller covers and
WebP stay on the Flutter codec. Every path falls back to Dart when
the .so is missing or refuses.

Size: local x86_64 libpacman_core.so 878 KB (was ~372 KB arm64 for
bsdiff+SHA only); APK delta to confirm from the CI release assets.
