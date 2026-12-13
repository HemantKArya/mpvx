// SPDX-License-Identifier: LGPL-2.1-or-later
//! Input slices are borrowed only for the duration of one synchronous call.
mod dsp;
use regex::bytes::{Regex, RegexBuilder};
use std::{
    ffi::{c_char, CStr},
    slice,
};

unsafe fn bytes<'a>(p: *const u8, n: usize) -> &'a [u8] {
    if p.is_null() || n > isize::MAX as usize {
        &[]
    } else {
        slice::from_raw_parts(p, n)
    }
}

#[no_mangle]
pub unsafe extern "C" fn mpvx_dot(a: *const f32, b: *const f32, n: i32) -> f32 {
    if n <= 0 || a.is_null() || b.is_null() {
        return 0.;
    }
    dsp::dot_product_f32(
        slice::from_raw_parts(a, n as usize),
        slice::from_raw_parts(b, n as usize),
    )
}

#[no_mangle]
pub unsafe extern "C" fn mpvx_vint(p: *const u8, n: usize) -> u64 {
    let s = bytes(p, n);
    if s.is_empty() || s[0] == 0 || s[0].leading_zeros() as usize + 1 != n {
        return u64::MAX;
    }
    let start = (s[0] as u64) & (255u64 >> n);
    s[1..].iter().fold(start, |v, &b| (v << 8) | b as u64)
}

#[no_mangle]
pub unsafe extern "C" fn mpvx_edl_len(p: *const u8, n: usize, skip: *mut usize) -> i32 {
    let s = bytes(p, n);
    let Some(i) = s.iter().position(|&b| b == b'%') else {
        return -1;
    };
    if i == 0 || skip.is_null() {
        return -1;
    }
    let Ok(num) = std::str::from_utf8(&s[..i]) else {
        return -1;
    };
    let Ok(len) = num.parse::<usize>() else {
        return -1;
    };
    if len > s.len() - i - 1 || len >= i32::MAX as usize {
        return -1;
    }
    *skip = i;
    len as i32
}

// Consume a line ending, but leave the C string terminator for the caller.
#[no_mangle]
pub unsafe extern "C" fn mpvx_cookie(p: *const u8, n: usize, cols: *mut *const u8) -> usize {
    let s = bytes(p, n);
    let end = s
        .iter()
        .position(|&b| matches!(b, 0 | 10 | 13))
        .unwrap_or(s.len());
    let used = end + usize::from(matches!(s.get(end), Some(b'\r' | b'\n')));
    let line = s[..end].strip_prefix(b"#HttpOnly_").unwrap_or(&s[..end]);
    if cols.is_null() || line.starts_with(b"#") {
        return used;
    }
    let mut parts = line.split(|&b| b == 9);
    let mut fields = [std::ptr::null(); 7];
    for (i, field) in fields.iter_mut().enumerate() {
        let Some(v) = parts.next() else { return used };
        if v.iter().any(|b| *b < 32) || (i == 4 && !v.iter().all(u8::is_ascii_digit)) {
            return used;
        }
        *field = v.as_ptr();
    }
    if parts.next().is_none() {
        std::ptr::copy_nonoverlapping(fields.as_ptr(), cols, 7);
    }
    used
}

#[no_mangle]
pub unsafe extern "C" fn mpvx_extinf_title(p: *const u8, n: usize) -> usize {
    // IPTV attributes may contain commas. Stop at the first unquoted comma
    // so quotes and additional commas in the actual title remain untouched.
    let line = bytes(p, n);
    let mut quoted = false;
    let mut escaped = false;
    let mut first = None;
    for (i, &b) in line.iter().enumerate() {
        if escaped {
            escaped = false;
        } else if quoted && b == b'\\' {
            escaped = true;
        } else if b == b'"' {
            quoted = !quoted;
        } else if b == b',' {
            if !quoted {
                return i + 1;
            }
            first.get_or_insert(i + 1);
        }
    }
    // Preserve mpv's first-comma behavior for unterminated attributes.
    if quoted {
        first.unwrap_or(n)
    } else {
        n
    }
}

#[test]
fn iptv_titles() {
    for (line, title) in [
        ("12.5,Artist, Song", "Artist, Song"),
        (
            r#"-1 tvg-name="News, HD" group-title="A, B",News, HD"#,
            "News, HD",
        ),
        (r#"-1 tvg-name="A\", B",Channel"#, "Channel"),
        (r#"-1 tvg-name="A, B""#, ""),
        (r#"-1 tvg-name="broken,Legacy"#, "Legacy"),
        ("", ""),
    ] {
        let offset = unsafe { mpvx_extinf_title(line.as_ptr(), line.len()) };
        assert_eq!(&line[offset..], title);
    }
}

#[no_mangle]
pub unsafe extern "C" fn mpvx_playlist_uri(p: *const u8, n: usize) -> bool {
    let line = bytes(p, n);
    !line.is_empty() && !line.starts_with(b"#") && !line.iter().any(|&b| matches!(b, 0 | 10 | 13))
}

#[no_mangle]
pub unsafe extern "C" fn mpvx_re_new(pattern: *const c_char) -> *mut Regex {
    if !pattern.is_null() {
        if let Ok(s) = CStr::from_ptr(pattern).to_str() {
            if let Ok(re) = RegexBuilder::new(s)
                .case_insensitive(true)
                .multi_line(true)
                .size_limit(4 << 20)
                .dfa_size_limit(4 << 20)
                .build()
            {
                return Box::into_raw(Box::new(re));
            }
        }
    }
    std::ptr::null_mut()
}
#[no_mangle]
pub unsafe extern "C" fn mpvx_re_match(re: *const Regex, text: *const c_char) -> bool {
    !re.is_null() && !text.is_null() && (*re).is_match(CStr::from_ptr(text).to_bytes())
}
#[no_mangle]
pub unsafe extern "C" fn mpvx_re_free(re: *mut Regex) {
    if !re.is_null() {
        drop(Box::from_raw(re));
    }
}

#[test]
fn kernels() {
    for n in 0..130 {
        let a = vec![0.5; n];
        assert_eq!(dsp::dot_product_f32(&a, &a), n as f32 * 0.25);
    }
    unsafe {
        assert_eq!(mpvx_vint([0x40, 127].as_ptr(), 2), 127);
        assert_eq!(mpvx_vint([0x40].as_ptr(), 1), u64::MAX);
        let mut skip = 0;
        assert_eq!(mpvx_edl_len(b"2%xy".as_ptr(), 4, &mut skip), 2);
        assert_eq!(mpvx_edl_len(b"3%xy".as_ptr(), 4, &mut skip), -1);
        assert!(!mpvx_playlist_uri(b"a\0b".as_ptr(), 3));
        let re = mpvx_re_new(c"^hello$".as_ptr());
        assert!(mpvx_re_match(re, c"a\nHELLO".as_ptr()));
        mpvx_re_free(re);
        let line = b"#HttpOnly_.test\tTRUE\t/\tTRUE\t0\tname\tvalue\n";
        let mut cols = [std::ptr::null(); 7];
        assert_eq!(
            mpvx_cookie(line.as_ptr(), line.len(), cols.as_mut_ptr()),
            line.len()
        );
        assert_eq!(slice::from_raw_parts(cols[0], 5), b".test");
        assert_eq!(slice::from_raw_parts(cols[6], 5), b"value");
        let no_newline = b".test\tTRUE\t/\tFALSE\t0\tname\tvalue\0";
        assert_eq!(
            mpvx_cookie(no_newline.as_ptr(), no_newline.len(), cols.as_mut_ptr()),
            no_newline.len() - 1
        );
        assert_eq!(slice::from_raw_parts(cols[6], 5), b"value");
    }
}
