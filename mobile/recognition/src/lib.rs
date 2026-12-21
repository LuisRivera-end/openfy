// SPDX-License-Identifier: GPL-3.0-only
// The fingerprinting module comes from SongRec via shazam-signature-jni. See ../NOTICE.
mod fingerprinting {
    pub mod algorithm;
    mod hanning;
    pub mod signature_format;
}
use fingerprinting::algorithm::SignatureGenerator;
use std::ffi::{c_char, CString};
use std::ptr;

const MAX_SAMPLES: usize = 12 * 16000;

pub fn signature(samples: &[i16]) -> Option<String> {
    if !(32000..=MAX_SAMPLES).contains(&samples.len()) {
        return None;
    }
    std::panic::catch_unwind(|| {
        SignatureGenerator::make_signature_from_buffer(samples)
            .encode_to_uri()
            .ok()
    })
    .ok()
    .flatten()
}

/// # Safety
/// The caller owns an aligned buffer of count mono 16 kHz samples for this call.
/// Release the returned string exactly once with openfy_signature_free.
#[no_mangle]
pub unsafe extern "C" fn openfy_signature(samples: *const i16, count: usize) -> *mut c_char {
    if samples.is_null() || count > MAX_SAMPLES {
        return ptr::null_mut();
    }
    signature(std::slice::from_raw_parts(samples, count))
        .and_then(|s| CString::new(s).ok())
        .map_or(ptr::null_mut(), CString::into_raw)
}

/// # Safety
/// The pointer must be null or a live result of openfy_signature.
#[no_mangle]
pub unsafe extern "C" fn openfy_signature_free(uri: *mut c_char) {
    if !uri.is_null() {
        drop(CString::from_raw(uri));
    }
}

#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_app_openfy_android_recognize_Fingerprint_create(
    env: jni::JNIEnv,
    _object: jni::objects::JObject,
    input: jni::objects::JShortArray,
) -> jni::sys::jstring {
    let create = || {
        let count = env.get_array_length(&input).ok()? as usize;
        if count > MAX_SAMPLES {
            return None;
        }
        let mut samples = vec![0; count];
        env.get_short_array_region(&input, 0, &mut samples).ok()?;
        env.new_string(signature(&samples)?)
            .ok()
            .map(|s| s.into_raw())
    };
    create().unwrap_or(ptr::null_mut())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn bounded_input() {
        assert!(signature(&[0; 256]).is_none());
        assert!(signature(&vec![0; MAX_SAMPLES + 1]).is_none());
        assert!(signature(&vec![0; MAX_SAMPLES]).is_some());
        unsafe {
            assert!(openfy_signature(ptr::null(), 16000).is_null());
        }
    }
    #[test]
    fn reference_signatures() {
        for (input, expected) in [
            (
                vec![0; 32000],
                include_str!("../../../tests/fixtures/recognition-silence.txt"),
            ),
            (
                (0..48000)
                    .map(|i| if i % 4000 < 24 { 12000 } else { 0 })
                    .collect(),
                include_str!("../../../tests/fixtures/recognition-pulses.txt"),
            ),
        ] {
            assert_eq!(signature(&input).unwrap(), expected.trim());
            unsafe {
                let uri = openfy_signature(input.as_ptr(), input.len());
                assert!(!uri.is_null());
                assert_eq!(
                    std::ffi::CStr::from_ptr(uri).to_str().unwrap(),
                    expected.trim()
                );
                openfy_signature_free(uri);
            }
        }
    }
}
