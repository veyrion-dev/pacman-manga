//! v1.10.0 Rust acceleration: cover thumbnails, EPUB unpack,
//! local search. Pure functions;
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

}
