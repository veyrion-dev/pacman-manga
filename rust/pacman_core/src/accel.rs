//! v1.10.0 Rust acceleration: cover thumbnails, EPUB unpack,
//! local search, audio metadata + subtitle parsing. Pure functions;
//! every Dart caller falls back to the Dart implementation on None.

use std::io::Read;

// ---------- cover thumbnail: JPEG/PNG decode -> box resize -> JPEG ----------
pub fn cover_thumbnail(bytes: &[u8], max_w: u32) -> Option<Vec<u8>> {
    if max_w == 0 || bytes.len() < 8 {
        return None;
    }
    let (w, h, rgb): (u32, u32, Vec<u8>) = if bytes.starts_with(&[0xff, 0xd8]) {
        let mut dec = jpeg_decoder::Decoder::new(bytes);
        let pixels = dec.decode().ok()?;
        let info = dec.info()?;
        let (w, h) = (info.width as u32, info.height as u32);
        let rgb = match info.pixel_format {
            jpeg_decoder::PixelFormat::RGB24 => pixels,
            jpeg_decoder::PixelFormat::L8 => {
                pixels.iter().flat_map(|&g| [g, g, g]).collect()
            }
            jpeg_decoder::PixelFormat::CMYK32 => pixels
                .chunks_exact(4)
                .flat_map(|c| {
                    let k = c[3] as u32;
                    [
                        ((255 - c[0] as u32) * (255 - k) / 255) as u8,
                        ((255 - c[1] as u32) * (255 - k) / 255) as u8,
                        ((255 - c[2] as u32) * (255 - k) / 255) as u8,
                    ]
                })
                .collect(),
            _ => return None,
        };
        (w, h, rgb)
    } else if bytes.starts_with(b"\x89PNG") {
        let dec = png::Decoder::new(std::io::Cursor::new(bytes));
        let mut reader = dec.read_info().ok()?;
        let mut buf = vec![0u8; reader.output_buffer_size()?];
        let info = reader.next_frame(&mut buf).ok()?;
        buf.truncate(info.buffer_size());
        let (w, h) = (info.width, info.height);
        let rgb = match info.color_type {
            png::ColorType::Rgb => buf,
            png::ColorType::Rgba => buf
                .chunks_exact(4)
                .flat_map(|c| {
                    let a = c[3] as u32;
                    [
                        ((c[0] as u32 * a + 255 * (255 - a)) / 255) as u8,
                        ((c[1] as u32 * a + 255 * (255 - a)) / 255) as u8,
                        ((c[2] as u32 * a + 255 * (255 - a)) / 255) as u8,
                    ]
                })
                .collect(),
            png::ColorType::Grayscale => buf.iter().flat_map(|&g| [g, g, g]).collect(),
            png::ColorType::GrayscaleAlpha => {
                buf.chunks_exact(2).flat_map(|c| [c[0], c[0], c[0]]).collect()
            }
            _ => return None,
        };
        // 16-bit PNGs report bit depth 16; buffer is 2 bytes/sample.
        if info.bit_depth == png::BitDepth::Sixteen {
            return None;
        }
        (w, h, rgb)
    } else {
        return None; // WebP etc: Dart/Flutter codec fallback.
    };
    if w == 0 || h == 0 || rgb.len() < (w * h * 3) as usize {
        return None;
    }
    let (tw, th) = if w > max_w {
        (max_w, ((h as u64 * max_w as u64) / w as u64).max(1) as u32)
    } else {
        (w, h)
    };
    // Box-average downscale (fast, no ringing on covers).
    let mut out_rgb = vec![0u8; (tw * th * 3) as usize];
    for y in 0..th {
        let y0 = (y as u64 * h as u64 / th as u64) as u32;
        let y1 = (((y as u64 + 1) * h as u64 / th as u64) as u32).max(y0 + 1).min(h);
        for x in 0..tw {
            let x0 = (x as u64 * w as u64 / tw as u64) as u32;
            let x1 = (((x as u64 + 1) * w as u64 / tw as u64) as u32).max(x0 + 1).min(w);
            let mut sum = [0u64; 3];
            for sy in y0..y1 {
                let row = (sy * w * 3) as usize;
                for sx in x0..x1 {
                    let i = row + (sx * 3) as usize;
                    sum[0] += rgb[i] as u64;
                    sum[1] += rgb[i + 1] as u64;
                    sum[2] += rgb[i + 2] as u64;
                }
            }
            let n = ((x1 - x0) * (y1 - y0)) as u64;
            let o = ((y * tw + x) * 3) as usize;
            for c in 0..3 {
                out_rgb[o + c] = (sum[c] / n) as u8;
            }
        }
    }
    let mut jpeg = Vec::new();
    let enc = jpeg_encoder::Encoder::new(&mut jpeg, 82);
    enc.encode(&out_rgb, tw as u16, th as u16, jpeg_encoder::ColorType::Rgb)
        .ok()?;
    Some(jpeg)
}

// ---------- EPUB/zip unpack: text entries only ----------
fn u16le(b: &[u8], o: usize) -> Option<usize> {
    Some(u16::from_le_bytes([*b.get(o)?, *b.get(o + 1)?]) as usize)
}
fn u32le(b: &[u8], o: usize) -> Option<usize> {
    Some(u32::from_le_bytes([*b.get(o)?, *b.get(o + 1)?, *b.get(o + 2)?, *b.get(o + 3)?]) as usize)
}

/// Returns packed entries: u32 count, then per entry u32 name_len,
/// name, u32 data_len, data. Only text-ish entries (OPF/NCX/XHTML/
/// HTML/TXT/XML/CSS) are inflated; images are skipped entirely.
pub fn epub_unpack(bytes: &[u8]) -> Option<Vec<u8>> {
    // Find End Of Central Directory.
    if bytes.len() < 22 {
        return None;
    }
    let mut eocd = None;
    let start = bytes.len().saturating_sub(22 + 65536);
    for i in (start..=bytes.len() - 22).rev() {
        if &bytes[i..i + 4] == b"PK\x05\x06" {
            eocd = Some(i);
            break;
        }
    }
    let eocd = eocd?;
    let count = u16le(bytes, eocd + 10)?;
    let mut cd = u32le(bytes, eocd + 16)?;
    let mut entries: Vec<(String, Vec<u8>)> = Vec::new();
    for _ in 0..count {
        if bytes.get(cd..cd + 4)? != b"PK\x01\x02" {
            return None;
        }
        let method = u16le(bytes, cd + 10)?;
        let comp_size = u32le(bytes, cd + 20)?;
        let name_len = u16le(bytes, cd + 28)?;
        let extra_len = u16le(bytes, cd + 30)?;
        let comment_len = u16le(bytes, cd + 32)?;
        let local_off = u32le(bytes, cd + 42)?;
        let name = String::from_utf8_lossy(bytes.get(cd + 46..cd + 46 + name_len)?)
            .replace('\\', "/");
        cd += 46 + name_len + extra_len + comment_len;
        let lower = name.to_lowercase();
        let textish = [".opf", ".ncx", ".xhtml", ".html", ".htm", ".txt", ".xml", ".css"]
            .iter()
            .any(|e| lower.ends_with(e));
        if !textish || name.ends_with('/') {
            continue;
        }
        if bytes.get(local_off..local_off + 4)? != b"PK\x03\x04" {
            return None;
        }
        let lname = u16le(bytes, local_off + 26)?;
        let lextra = u16le(bytes, local_off + 28)?;
        let data_off = local_off + 30 + lname + lextra;
        let comp = bytes.get(data_off..data_off + comp_size)?;
        let data = match method {
            0 => comp.to_vec(),
            8 => {
                let mut out = Vec::new();
                flate2::read::DeflateDecoder::new(comp)
                    .read_to_end(&mut out)
                    .ok()?;
                out
            }
            _ => return None,
        };
        if data.len() > 64 * 1024 * 1024 {
            return None;
        }
        entries.push((name, data));
    }
    if entries.is_empty() {
        return None;
    }
    let mut out = Vec::new();
    out.extend((entries.len() as u32).to_le_bytes());
    for (name, data) in entries {
        out.extend((name.len() as u32).to_le_bytes());
        out.extend(name.as_bytes());
        out.extend((data.len() as u32).to_le_bytes());
        out.extend(data);
    }
    Some(out)
}

// ---------- local search: normalized ar/en ranking ----------
fn normalize(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '\u{0640}' | '\u{064b}'..='\u{0652}' | '\u{0670}' => {} // tatweel/diacritics
            'إ' | 'أ' | 'آ' | 'ٱ' => out.push('ا'),
            'ة' => out.push('ه'),
            'ى' | 'ئ' => out.push('ي'),
            'ؤ' => out.push('و'),
            c => out.extend(c.to_lowercase()),
        }
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// titles: '\n'-joined UTF-8. Returns u32 indices ranked:
/// exact, prefix, word-prefix, substring; stable within rank.
pub fn search_titles(titles: &str, query: &str) -> Vec<u8> {
    let q = normalize(query);
    let mut scored: Vec<(u8, u32)> = Vec::new();
    if q.is_empty() {
        return Vec::new();
    }
    for (i, title) in titles.split('\n').enumerate() {
        let t = normalize(title);
        let rank = if t == q {
            0
        } else if t.starts_with(&q) {
            1
        } else if t.split(' ').any(|w| w.starts_with(&q)) {
            2
        } else if t.contains(&q) {
            3
        } else {
            continue;
        };
        scored.push((rank, i as u32));
    }
    scored.sort_by_key(|&(r, i)| (r, i));
    scored.iter().flat_map(|&(_, i)| i.to_le_bytes()).collect()
}

// ---------- audio metadata: ID3v2 / FLAC / OGG / MP4 covr ----------
#[derive(Default)]
pub struct AudioMeta {
    pub title: String,
    pub artist: String,
    pub album: String,
    pub duration_seconds: u32,
    pub artwork: Vec<u8>,
    pub artwork_mime: String,
}

fn decode_id3_text(b: &[u8]) -> String {
    if b.is_empty() {
        return String::new();
    }
    let (enc, body) = (b[0], &b[1..]);
    let s = match enc {
        1 | 2 => {
            let be = enc == 2
                || (body.len() >= 2 && body[0] == 0xfe && body[1] == 0xff);
            let start = if body.len() >= 2
                && ((body[0] == 0xff && body[1] == 0xfe)
                    || (body[0] == 0xfe && body[1] == 0xff))
            {
                2
            } else {
                0
            };
            let units: Vec<u16> = body[start..]
                .chunks_exact(2)
                .map(|c| {
                    if be {
                        u16::from_be_bytes([c[0], c[1]])
                    } else {
                        u16::from_le_bytes([c[0], c[1]])
                    }
                })
                .collect();
            String::from_utf16_lossy(&units)
        }
        3 => String::from_utf8_lossy(body).into_owned(),
        _ => body.iter().map(|&c| c as char).collect(),
    };
    s.replace('\0', "").trim().to_string()
}

fn parse_id3(b: &[u8]) -> AudioMeta {
    let mut m = AudioMeta::default();
    if b.len() < 10 || &b[0..3] != b"ID3" {
        return m;
    }
    let major = b[3];
    let tag_size = ((b[6] as usize & 0x7f) << 21)
        | ((b[7] as usize & 0x7f) << 14)
        | ((b[8] as usize & 0x7f) << 7)
        | (b[9] as usize & 0x7f);
    let end = (10 + tag_size).min(b.len());
    let mut o = 10;
    while o + 10 <= end {
        let id = &b[o..o + 4];
        if id[0] == 0 {
            break;
        }
        let size = if major >= 4 {
            ((b[o + 4] as usize & 0x7f) << 21)
                | ((b[o + 5] as usize & 0x7f) << 14)
                | ((b[o + 6] as usize & 0x7f) << 7)
                | (b[o + 7] as usize & 0x7f)
        } else {
            u32::from_be_bytes([b[o + 4], b[o + 5], b[o + 6], b[o + 7]]) as usize
        };
        let frame = match b.get(o + 10..(o + 10 + size).min(end)) {
            Some(f) => f,
            None => break,
        };
        match id {
            b"TIT2" => m.title = decode_id3_text(frame),
            b"TPE1" => m.artist = decode_id3_text(frame),
            b"TALB" => m.album = decode_id3_text(frame),
            b"TLEN" => {
                m.duration_seconds =
                    decode_id3_text(frame).parse::<u32>().unwrap_or(0) / 1000
            }
            b"APIC" if !frame.is_empty() => {
                let enc = frame[0];
                if let Some(z) = frame[1..].iter().position(|&c| c == 0) {
                    let mime =
                        String::from_utf8_lossy(&frame[1..1 + z]).into_owned();
                    let rest = &frame[1 + z + 1..];
                    if !rest.is_empty() {
                        let desc = &rest[1..];
                        let skip = if enc == 1 || enc == 2 {
                            desc.windows(2)
                                .position(|w| w == [0, 0])
                                .map(|p| p + 2)
                        } else {
                            desc.iter().position(|&c| c == 0).map(|p| p + 1)
                        };
                        if let Some(skip) = skip {
                            let art = &desc[skip.min(desc.len())..];
                            // Linked APIC (URL) is not artwork.
                            if art.len() > 8 && !art.starts_with(b"http") {
                                m.artwork = art.to_vec();
                                m.artwork_mime = if mime.is_empty() {
                                    "image/jpeg".into()
                                } else {
                                    mime
                                };
                            }
                        }
                    }
                }
            }
            _ => {}
        }
        o += 10 + size;
    }
    m
}

fn vorbis_comment(b: &[u8], m: &mut AudioMeta) {
    // vendor_len u32le, vendor, count u32le, entries len+text.
    let mut o = 0usize;
    let rd = |b: &[u8], o: &mut usize| -> Option<usize> {
        let v = u32le(b, *o)?;
        *o += 4;
        Some(v)
    };
    let Some(vlen) = rd(b, &mut o) else { return };
    o += vlen;
    let Some(count) = rd(b, &mut o) else { return };
    for _ in 0..count.min(512) {
        let Some(len) = rd(b, &mut o) else { return };
        let Some(entry) = b.get(o..o + len) else { return };
        o += len;
        let text = String::from_utf8_lossy(entry);
        if let Some((k, v)) = text.split_once('=') {
            match k.to_ascii_lowercase().as_str() {
                "title" => m.title = v.trim().into(),
                "artist" => m.artist = v.trim().into(),
                "album" => m.album = v.trim().into(),
                "metadata_block_picture" => {
                    use std::io::Read as _;
                    let raw = base64_decode(v.trim());
                    if let Some(art) = raw.and_then(|r| flac_picture(&r)) {
                        m.artwork = art.0;
                        m.artwork_mime = art.1;
                    }
                    let _ = std::io::empty().read(&mut []);
                }
                _ => {}
            }
        }
    }
}

fn base64_decode(s: &str) -> Option<Vec<u8>> {
    fn val(c: u8) -> Option<u32> {
        match c {
            b'A'..=b'Z' => Some((c - b'A') as u32),
            b'a'..=b'z' => Some((c - b'a' + 26) as u32),
            b'0'..=b'9' => Some((c - b'0' + 52) as u32),
            b'+' => Some(62),
            b'/' => Some(63),
            _ => None,
        }
    }
    let bytes: Vec<u8> = s.bytes().filter(|c| !c.is_ascii_whitespace()).collect();
    let mut out = Vec::new();
    for chunk in bytes.chunks(4) {
        let mut acc = 0u32;
        let mut n = 0;
        for &c in chunk {
            if c == b'=' {
                break;
            }
            acc = (acc << 6) | val(c)?;
            n += 1;
        }
        if n >= 2 {
            out.push((acc >> (6 * (n - 2) + 4)) as u8);
        }
        if n >= 3 {
            out.push((acc >> (6 * (n - 3) + 2)) as u8);
        }
        if n == 4 {
            out.push(acc as u8);
        }
    }
    Some(out)
}

/// FLAC PICTURE block body -> (artwork, mime).
fn flac_picture(b: &[u8]) -> Option<(Vec<u8>, String)> {
    let be32 = |o: usize| -> Option<usize> {
        Some(u32::from_be_bytes([*b.get(o)?, *b.get(o + 1)?, *b.get(o + 2)?, *b.get(o + 3)?]) as usize)
    };
    let mut o = 4; // picture type
    let mime_len = be32(o)?;
    o += 4;
    let mime = String::from_utf8_lossy(b.get(o..o + mime_len)?).into_owned();
    o += mime_len;
    let desc_len = be32(o)?;
    o += 4 + desc_len + 16; // desc + w/h/depth/colors
    let data_len = be32(o)?;
    o += 4;
    let art = b.get(o..o + data_len)?.to_vec();
    Some((art, if mime.is_empty() { "image/jpeg".into() } else { mime }))
}

fn parse_flac(b: &[u8]) -> AudioMeta {
    let mut m = AudioMeta::default();
    let mut o = 4;
    while o + 4 <= b.len() {
        let last = b[o] & 0x80 != 0;
        let kind = b[o] & 0x7f;
        let len = ((b[o + 1] as usize) << 16) | ((b[o + 2] as usize) << 8) | b[o + 3] as usize;
        let body = match b.get(o + 4..o + 4 + len) {
            Some(v) => v,
            None => break,
        };
        match kind {
            4 => vorbis_comment(body, &mut m),
            6 => {
                if let Some((art, mime)) = flac_picture(body) {
                    m.artwork = art;
                    m.artwork_mime = mime;
                }
            }
            _ => {}
        }
        o += 4 + len;
        if last {
            break;
        }
    }
    m
}

fn parse_ogg(b: &[u8]) -> AudioMeta {
    // Scan for Vorbis/Opus comment packet headers.
    let mut m = AudioMeta::default();
    for marker in [&b"\x03vorbis"[..], &b"OpusTags"[..]] {
        if let Some(pos) = b.windows(marker.len()).position(|w| w == marker) {
            vorbis_comment(&b[pos + marker.len()..], &mut m);
            break;
        }
    }
    m
}

fn parse_mp4(b: &[u8]) -> AudioMeta {
    let mut m = AudioMeta::default();
    if let Some(pos) = b.windows(4).position(|w| w == b"covr") {
        // data atom follows: size(4) 'data' type(4) locale(4) payload.
        let after = &b[pos + 4..];
        if after.len() > 16 && &after[4..8] == b"data" {
            let size = u32::from_be_bytes([after[0], after[1], after[2], after[3]]) as usize;
            let kind = u32::from_be_bytes([after[8], after[9], after[10], after[11]]);
            if size > 16 && after.len() >= size {
                m.artwork = after[16..size].to_vec();
                m.artwork_mime = if kind == 14 { "image/png".into() } else { "image/jpeg".into() };
            }
        }
    }
    m
}

pub fn audio_metadata(bytes: &[u8]) -> Vec<u8> {
    let m = if bytes.starts_with(b"ID3") {
        parse_id3(bytes)
    } else if bytes.starts_with(b"fLaC") {
        parse_flac(bytes)
    } else if bytes.starts_with(b"OggS") {
        parse_ogg(bytes)
    } else {
        parse_mp4(bytes)
    };
    let mut out = Vec::new();
    for s in [&m.title, &m.artist, &m.album, &m.artwork_mime] {
        out.extend((s.len() as u32).to_le_bytes());
        out.extend(s.as_bytes());
    }
    out.extend(m.duration_seconds.to_le_bytes());
    out.extend((m.artwork.len() as u32).to_le_bytes());
    out.extend(&m.artwork);
    out
}

// ---------- subtitle parse: SRT/VTT -> packed cues ----------
fn cue_time_ms(s: &str) -> Option<u32> {
    let s = s.trim().replace(',', ".");
    let (hms, ms) = s.split_once('.')?;
    let parts: Vec<&str> = hms.split(':').collect();
    let (h, mi, sec) = match parts.len() {
        3 => (parts[0].parse::<u32>().ok()?, parts[1].parse::<u32>().ok()?, parts[2].parse::<u32>().ok()?),
        2 => (0, parts[0].parse::<u32>().ok()?, parts[1].parse::<u32>().ok()?),
        _ => return None,
    };
    let mut ms_str = ms.to_string();
    while ms_str.len() < 3 {
        ms_str.push('0');
    }
    Some(((h * 60 + mi) * 60 + sec) * 1000 + ms_str[..3].parse::<u32>().ok()?)
}

/// Packed: u32 count, per cue u32 start, u32 end, u32 len, text.
pub fn subtitle_parse(text: &str) -> Vec<u8> {
    let mut cues: Vec<(u32, u32, String)> = Vec::new();
    for block in text.replace("\r\n", "\n").split("\n\n") {
        let lines: Vec<&str> = block.trim().lines().collect();
        let Some(ti) = lines.iter().position(|l| l.contains("-->")) else {
            continue;
        };
        let mut parts = lines[ti].splitn(2, "-->");
        let (Some(start), Some(end)) = (
            parts.next().and_then(cue_time_ms),
            parts.next().and_then(|p| cue_time_ms(p.split_whitespace().next().unwrap_or(""))),
        ) else {
            continue;
        };
        let body = lines[ti + 1..].join("\n");
        let mut clean = String::new();
        let mut in_tag = false;
        for ch in body.chars() {
            match ch {
                '<' => in_tag = true,
                '>' => in_tag = false,
                c if !in_tag => clean.push(c),
                _ => {}
            }
        }
        let clean = clean.trim().to_string();
        if !clean.is_empty() {
            cues.push((start, end, clean));
        }
    }
    cues.sort_by_key(|c| c.0);
    let mut out = Vec::new();
    out.extend((cues.len() as u32).to_le_bytes());
    for (start, end, text) in cues {
        out.extend(start.to_le_bytes());
        out.extend(end.to_le_bytes());
        out.extend((text.len() as u32).to_le_bytes());
        out.extend(text.as_bytes());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_jpeg(w: u16, h: u16) -> Vec<u8> {
        let rgb: Vec<u8> = (0..w as usize * h as usize)
            .flat_map(|i| [(i % 251) as u8, 120, 200])
            .collect();
        let mut out = Vec::new();
        jpeg_encoder::Encoder::new(&mut out, 90)
            .encode(&rgb, w, h, jpeg_encoder::ColorType::Rgb)
            .unwrap();
        out
    }

    #[test]
    fn thumbnail_downscales_jpeg() {
        let src = test_jpeg(720, 1080);
        let thumb = cover_thumbnail(&src, 360).unwrap();
        let mut dec = jpeg_decoder::Decoder::new(&thumb[..]);
        dec.decode().unwrap();
        let info = dec.info().unwrap();
        assert_eq!((info.width, info.height), (360, 540));
        assert!(cover_thumbnail(b"not an image", 360).is_none());
    }

    #[test]
    fn epub_unpack_text_only() {
        // Stored-method zip built by hand: one xhtml + one png entry.
        fn entry(name: &str, data: &[u8], offset: usize) -> (Vec<u8>, Vec<u8>) {
            let mut local = Vec::new();
            local.extend(b"PK\x03\x04");
            local.extend(20u16.to_le_bytes());
            local.extend(0u16.to_le_bytes());
            local.extend(0u16.to_le_bytes()); // stored
            local.extend([0u8; 4]);
            local.extend([0u8; 4]); // crc (unchecked)
            local.extend((data.len() as u32).to_le_bytes());
            local.extend((data.len() as u32).to_le_bytes());
            local.extend((name.len() as u16).to_le_bytes());
            local.extend(0u16.to_le_bytes());
            local.extend(name.as_bytes());
            local.extend(data);
            let mut central = Vec::new();
            central.extend(b"PK\x01\x02");
            central.extend([0u8; 6]);
            central.extend(0u16.to_le_bytes()); // method at +10
            central.extend([0u8; 8]);
            central.extend((data.len() as u32).to_le_bytes()); // comp +20
            central.extend((data.len() as u32).to_le_bytes());
            central.extend((name.len() as u16).to_le_bytes()); // +28
            central.extend(0u16.to_le_bytes());
            central.extend(0u16.to_le_bytes());
            central.extend([0u8; 8]);
            central.extend((offset as u32).to_le_bytes()); // +42
            central.extend(name.as_bytes());
            (local, central)
        }
        let (l1, c1) = entry("OEBPS/ch1.xhtml", b"<p>hello</p>", 0);
        let (l2, c2) = entry("OEBPS/cover.png", &[0x89, 0x50, 1, 2, 3], l1.len());
        let cd_off = l1.len() + l2.len();
        let mut zip = Vec::new();
        zip.extend(&l1);
        zip.extend(&l2);
        zip.extend(&c1);
        zip.extend(&c2);
        zip.extend(b"PK\x05\x06");
        zip.extend([0u8; 4]);
        zip.extend(2u16.to_le_bytes());
        zip.extend(2u16.to_le_bytes());
        zip.extend(((c1.len() + c2.len()) as u32).to_le_bytes());
        zip.extend((cd_off as u32).to_le_bytes());
        zip.extend(0u16.to_le_bytes());
        let out = epub_unpack(&zip).unwrap();
        assert_eq!(u32::from_le_bytes(out[0..4].try_into().unwrap()), 1);
        assert!(String::from_utf8_lossy(&out).contains("hello"));
        assert!(epub_unpack(b"junk").is_none());
    }

    #[test]
    fn search_ranks_and_normalizes_arabic() {
        let titles = "Solo Leveling\nمانجا المدرسة\nLeveling Up\nالمدرسه الكبيرة";
        let out = search_titles(titles, "المدرسة");
        let idx: Vec<u32> = out
            .chunks_exact(4)
            .map(|c| u32::from_le_bytes(c.try_into().unwrap()))
            .collect();
        assert_eq!(idx, vec![3, 1]); // prefix before substring, ة=ه
        let out = search_titles(titles, "leveling");
        let idx: Vec<u32> = out
            .chunks_exact(4)
            .map(|c| u32::from_le_bytes(c.try_into().unwrap()))
            .collect();
        assert_eq!(idx, vec![2, 0]);
    }

    #[test]
    fn id3_and_subtitles_parse() {
        // Minimal ID3v2.3 with TIT2 utf8 + APIC.
        fn frame(id: &[u8; 4], body: &[u8]) -> Vec<u8> {
            let mut f = Vec::new();
            f.extend(id);
            f.extend((body.len() as u32).to_be_bytes());
            f.extend([0u8; 2]);
            f.extend(body);
            f
        }
        let mut apic = vec![3u8];
        apic.extend(b"image/jpeg\0");
        apic.push(3);
        apic.push(0);
        apic.extend([0xff, 0xd8, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
        let frames = [
            frame(b"TIT2", &[&[3u8], "كلام في البرمجة".as_bytes()].concat()),
            frame(b"APIC", &apic),
        ]
        .concat();
        let mut tag = b"ID3".to_vec();
        tag.extend([3, 0, 0]);
        let n = frames.len();
        tag.extend([
            ((n >> 21) & 0x7f) as u8,
            ((n >> 14) & 0x7f) as u8,
            ((n >> 7) & 0x7f) as u8,
            (n & 0x7f) as u8,
        ]);
        tag.extend(frames);
        let out = audio_metadata(&tag);
        let text = String::from_utf8_lossy(&out);
        assert!(text.contains("كلام في البرمجة"));
        assert!(text.contains("image/jpeg"));

        let srt = "1\n00:00:01,000 --> 00:00:03,500\n<b>مرحبا</b>\n\n2\n00:00:04.000 --> 00:00:05.000\nworld\n";
        let out = subtitle_parse(srt);
        assert_eq!(u32::from_le_bytes(out[0..4].try_into().unwrap()), 2);
        assert!(String::from_utf8_lossy(&out).contains("مرحبا"));
    }
}
