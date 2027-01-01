//! Pac-Man Manga Rust core.
//!
//! Scope is deliberately narrow: only CPU-bound local work where Rust
//! measurably beats Dart — BSDIFF40 patch application (bzip2 inflate +
//! byte loop over ~66 MB) and SHA-256 of update/download files.
//! Extension dex execution (JVM) and cover loading (network/cache)
//! cannot be sped up from here and stay untouched.
//!
//! C ABI, called from Dart via dart:ffi (no codegen dependency):
//! - `pm_core_version() -> *const c_char`
//! - `pm_bsdiff_apply(old, old_len, patch, patch_len, out, out_cap) -> i64`
//!   returns new length, or a negative error code. Corrupt patches are
//!   refused; the caller still hash-verifies the reconstruction.
//! - `pm_sha256_new/update/final/free` streaming SHA-256.

use std::ffi::{c_char, c_void};
use std::io::Read;
use std::slice;

use bzip2::read::BzDecoder;
use sha2::{Digest, Sha256};

static VERSION: &[u8] = b"2.0.0\0";

pub mod accel;

#[no_mangle]
pub extern "C" fn pm_core_version() -> *const c_char {
    VERSION.as_ptr() as *const c_char
}

/// bsdiff offtin: little-endian sign-magnitude 64-bit.
fn offtin(b: &[u8]) -> i64 {
    let mut value: i64 = (b[7] & 0x7f) as i64;
    for i in (0..7).rev() {
        value = value * 256 + b[i] as i64;
    }
    if b[7] & 0x80 != 0 {
        -value
    } else {
        value
    }
}

fn bunzip(data: &[u8]) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    BzDecoder::new(data).read_to_end(&mut out).ok()?;
    Some(out)
}

/// Pure-Rust BSDIFF40 apply. Err(()) on any structural corruption.
pub fn bsdiff_apply(old: &[u8], patch: &[u8]) -> Result<Vec<u8>, ()> {
    if patch.len() < 32 || &patch[0..8] != b"BSDIFF40" {
        return Err(());
    }
    let ctrl_len = offtin(&patch[8..16]);
    let diff_len = offtin(&patch[16..24]);
    let new_size = offtin(&patch[24..32]);
    if ctrl_len < 0 || diff_len < 0 || new_size < 0 {
        return Err(());
    }
    let (ctrl_len, diff_len, new_size) =
        (ctrl_len as usize, diff_len as usize, new_size as usize);
    if 32usize
        .checked_add(ctrl_len)
        .and_then(|v| v.checked_add(diff_len))
        .map_or(true, |end| end > patch.len())
    {
        return Err(());
    }
    // The three bzip2 blocks inflate independently; run them in
    // parallel (diff block dominates, so this is a modest win).
    let (ctrl, diff, extra) = std::thread::scope(|scope| {
        let c = scope.spawn(|| bunzip(&patch[32..32 + ctrl_len]));
        let d = scope.spawn(|| {
            bunzip(&patch[32 + ctrl_len..32 + ctrl_len + diff_len])
        });
        let e = scope.spawn(|| bunzip(&patch[32 + ctrl_len + diff_len..]));
        (
            c.join().ok().flatten(),
            d.join().ok().flatten(),
            e.join().ok().flatten(),
        )
    });
    let ctrl = ctrl.ok_or(())?;
    let diff = diff.ok_or(())?;
    let extra = extra.ok_or(())?;
    if ctrl.len() % 24 != 0 {
        return Err(());
    }
    let mut out = vec![0u8; new_size];
    let mut old_pos: i64 = 0;
    let mut new_pos: usize = 0;
    let mut diff_pos: usize = 0;
    let mut extra_pos: usize = 0;
    for c in ctrl.chunks_exact(24) {
        let x = offtin(&c[0..8]);
        let y = offtin(&c[8..16]);
        let z = offtin(&c[16..24]);
        if x < 0 || y < 0 {
            return Err(());
        }
        let (x, y) = (x as usize, y as usize);
        if new_pos + x > new_size || diff_pos + x > diff.len() {
            return Err(());
        }
        for i in 0..x {
            let oi = old_pos + i as i64;
            let old_byte = if oi >= 0 && (oi as usize) < old.len() {
                old[oi as usize]
            } else {
                0
            };
            out[new_pos + i] = old_byte.wrapping_add(diff[diff_pos + i]);
        }
        new_pos += x;
        old_pos += x as i64;
        diff_pos += x;
        if new_pos + y > new_size || extra_pos + y > extra.len() {
            return Err(());
        }
        out[new_pos..new_pos + y].copy_from_slice(&extra[extra_pos..extra_pos + y]);
        new_pos += y;
        extra_pos += y;
        old_pos += z;
    }
    if new_pos != new_size {
        return Err(());
    }
    Ok(out)
}

/// # Safety
/// All pointers must be valid for their lengths; `out` writable for
/// `out_cap` bytes. Returns bytes written or -1 on any failure.
#[no_mangle]
pub unsafe extern "C" fn pm_bsdiff_apply(
    old: *const u8,
    old_len: usize,
    patch: *const u8,
    patch_len: usize,
    out: *mut u8,
    out_cap: usize,
) -> i64 {
    if old.is_null() || patch.is_null() || out.is_null() {
        return -1;
    }
    let old = slice::from_raw_parts(old, old_len);
    let patch = slice::from_raw_parts(patch, patch_len);
    match bsdiff_apply(old, patch) {
        Ok(bytes) if bytes.len() <= out_cap => {
            std::ptr::copy_nonoverlapping(bytes.as_ptr(), out, bytes.len());
            bytes.len() as i64
        }
        _ => -1,
    }
}

#[no_mangle]
pub extern "C" fn pm_sha256_new() -> *mut c_void {
    Box::into_raw(Box::new(Sha256::new())) as *mut c_void
}

/// # Safety
/// `ctx` from `pm_sha256_new`, not yet finalized/freed.
#[no_mangle]
pub unsafe extern "C" fn pm_sha256_update(ctx: *mut c_void, data: *const u8, len: usize) {
    if ctx.is_null() || data.is_null() {
        return;
    }
    let hasher = &mut *(ctx as *mut Sha256);
    hasher.update(slice::from_raw_parts(data, len));
}

/// Writes 32 digest bytes to `out` and frees `ctx`.
/// # Safety
/// `ctx` from `pm_sha256_new`; `out` writable for 32 bytes.
#[no_mangle]
pub unsafe extern "C" fn pm_sha256_final(ctx: *mut c_void, out: *mut u8) {
    if ctx.is_null() || out.is_null() {
        return;
    }
    let hasher = Box::from_raw(ctx as *mut Sha256);
    let digest = hasher.finalize();
    std::ptr::copy_nonoverlapping(digest.as_ptr(), out, 32);
}

/// # Safety
/// `ctx` from `pm_sha256_new`, not yet finalized/freed.
#[no_mangle]
pub unsafe extern "C" fn pm_sha256_free(ctx: *mut c_void) {
    if !ctx.is_null() {
        drop(Box::from_raw(ctx as *mut Sha256));
    }
}


// ---------- v1.10.0 acceleration ABI ----------
// Each pm_* accel call returns a heap buffer via out-params
// (ptr/len/cap) that Dart copies then releases with pm_buffer_free.
// Return 0 on success, -1 when the Dart fallback should run.

fn emit(out_ptr: *mut *mut u8, out_len: *mut usize, out_cap: *mut usize, mut buf: Vec<u8>) -> i32 {
    if out_ptr.is_null() || out_len.is_null() || out_cap.is_null() {
        return -1;
    }
    buf.shrink_to_fit();
    let (ptr, len, cap) = (buf.as_mut_ptr(), buf.len(), buf.capacity());
    std::mem::forget(buf);
    unsafe {
        *out_ptr = ptr;
        *out_len = len;
        *out_cap = cap;
    }
    0
}

/// # Safety
/// ptr/len/cap must come from an accel call, freed exactly once.
#[no_mangle]
pub unsafe extern "C" fn pm_buffer_free(ptr: *mut u8, len: usize, cap: usize) {
    if !ptr.is_null() && cap > 0 {
        drop(Vec::from_raw_parts(ptr, len, cap));
    }
}

macro_rules! accel_fn {
    ($name:ident, $body:expr) => {
        /// # Safety
        /// data valid for len; out-params writable.
        #[no_mangle]
        pub unsafe extern "C" fn $name(
            data: *const u8,
            len: usize,
            arg: u32,
            out_ptr: *mut *mut u8,
            out_len: *mut usize,
            out_cap: *mut usize,
        ) -> i32 {
            if data.is_null() {
                return -1;
            }
            let bytes = slice::from_raw_parts(data, len);
            let result: Option<Vec<u8>> = $body(bytes, arg);
            match result {
                Some(buf) => emit(out_ptr, out_len, out_cap, buf),
                None => -1,
            }
        }
    };
}

accel_fn!(pm_cover_thumbnail, |b: &[u8], max_w: u32| accel::cover_thumbnail(b, max_w));
accel_fn!(pm_epub_unpack, |b: &[u8], _arg: u32| accel::epub_unpack(b));
accel_fn!(pm_audio_metadata, |b: &[u8], _arg: u32| Some(accel::audio_metadata(b)));
accel_fn!(pm_subtitle_parse, |b: &[u8], _arg: u32| {
    std::str::from_utf8(b).ok().map(accel::subtitle_parse)
});

/// Search needs two strings, so it gets its own signature.
/// # Safety
/// Both buffers valid for their lengths; out-params writable.
#[no_mangle]
pub unsafe extern "C" fn pm_search_titles(
    titles: *const u8,
    titles_len: usize,
    query: *const u8,
    query_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
    out_cap: *mut usize,
) -> i32 {
    if titles.is_null() || query.is_null() {
        return -1;
    }
    let titles = match std::str::from_utf8(slice::from_raw_parts(titles, titles_len)) {
        Ok(v) => v,
        Err(_) => return -1,
    };
    let query = match std::str::from_utf8(slice::from_raw_parts(query, query_len)) {
        Ok(v) => v,
        Err(_) => return -1,
    };
    emit(out_ptr, out_len, out_cap, accel::search_titles(titles, query))
}

#[cfg(test)]
mod tests {
    use super::*;
    use bzip2::write::BzEncoder;
    use bzip2::Compression;
    use std::io::Write;

    fn offtout(v: i64) -> [u8; 8] {
        let mut b = [0u8; 8];
        let mut mag = v.unsigned_abs();
        for i in 0..7 {
            b[i] = (mag & 0xff) as u8;
            mag >>= 8;
        }
        b[7] = (mag & 0x7f) as u8;
        if v < 0 {
            b[7] |= 0x80;
        }
        b
    }

    fn bz(data: &[u8]) -> Vec<u8> {
        let mut e = BzEncoder::new(Vec::new(), Compression::best());
        e.write_all(data).unwrap();
        e.finish().unwrap()
    }

    /// Hand-built BSDIFF40: diff-add first 5 bytes, copy 3 extra bytes.
    fn sample_patch() -> (Vec<u8>, Vec<u8>) {
        let old = b"hello world".to_vec();
        let diff: Vec<u8> = b"HELLO"
            .iter()
            .zip(b"hello")
            .map(|(n, o)| n.wrapping_sub(*o))
            .collect();
        let extra = b"!!!".to_vec();
        let mut ctrl = Vec::new();
        ctrl.extend(offtout(5));
        ctrl.extend(offtout(3));
        ctrl.extend(offtout(0));
        let (c, d, e) = (bz(&ctrl), bz(&diff), bz(&extra));
        let mut patch = b"BSDIFF40".to_vec();
        patch.extend(offtout(c.len() as i64));
        patch.extend(offtout(d.len() as i64));
        patch.extend(offtout(8));
        patch.extend(c);
        patch.extend(d);
        patch.extend(e);
        (old, patch)
    }

    #[test]
    fn applies_patch_byte_exact() {
        let (old, patch) = sample_patch();
        assert_eq!(bsdiff_apply(&old, &patch).unwrap(), b"HELLO!!!");
    }

    #[test]
    fn refuses_corrupt_patch() {
        let (old, mut patch) = sample_patch();
        patch[40] ^= 0xff;
        assert!(bsdiff_apply(&old, &patch).is_err());
        assert!(bsdiff_apply(&old, b"not a patch").is_err());
        assert!(bsdiff_apply(&old, &[]).is_err());
    }

    #[test]
    fn sha256_known_vector() {
        unsafe {
            let ctx = pm_sha256_new();
            pm_sha256_update(ctx, b"abc".as_ptr(), 3);
            let mut out = [0u8; 32];
            pm_sha256_final(ctx, out.as_mut_ptr());
            assert_eq!(
                out.iter().map(|b| format!("{b:02x}")).collect::<String>(),
                "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
            );
        }
    }
}
