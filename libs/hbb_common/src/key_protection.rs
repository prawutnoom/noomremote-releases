//! Keeps this computer's private key unreadable to every Windows account but the one that owns it.

use crate::ResultType;

#[cfg(windows)]
pub use dpapi::{protect, unprotect};

/// Other systems rely on the file permissions `config::store_path` sets.
#[cfg(not(windows))]
pub fn protect(secret: &[u8]) -> ResultType<Vec<u8>> {
    Ok(secret.to_vec())
}

#[cfg(not(windows))]
pub fn unprotect(stored: &[u8]) -> ResultType<Vec<u8>> {
    Ok(stored.to_vec())
}

#[cfg(windows)]
mod dpapi {
    use super::ResultType;
    use anyhow::Context;
    use std::{io, ptr};
    use winapi::um::{
        dpapi::{CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN},
        winbase::LocalFree,
        wincrypt::DATA_BLOB,
    };

    pub fn protect(secret: &[u8]) -> ResultType<Vec<u8>> {
        crypt(secret, true).context("Windows could not protect the key")
    }

    /// Fails for data another Windows account or another computer protected.
    pub fn unprotect(stored: &[u8]) -> ResultType<Vec<u8>> {
        crypt(stored, false).context("Windows could not open the protected key")
    }

    fn crypt(data: &[u8], protect: bool) -> io::Result<Vec<u8>> {
        // Neither call writes through the input pointer.
        let mut input = DATA_BLOB {
            cbData: data.len() as _,
            pbData: data.as_ptr() as *mut _,
        };
        let mut output = DATA_BLOB {
            cbData: 0,
            pbData: ptr::null_mut(),
        };
        // Safety: `input` outlives the calls, and on success `output` is a buffer of `cbData`
        // bytes that this function owns until it hands it to `LocalFree`.
        unsafe {
            let ok = if protect {
                CryptProtectData(
                    &mut input,
                    ptr::null(),
                    ptr::null_mut(),
                    ptr::null_mut(),
                    ptr::null_mut(),
                    CRYPTPROTECT_UI_FORBIDDEN,
                    &mut output,
                )
            } else {
                CryptUnprotectData(
                    &mut input,
                    ptr::null_mut(),
                    ptr::null_mut(),
                    ptr::null_mut(),
                    ptr::null_mut(),
                    CRYPTPROTECT_UI_FORBIDDEN,
                    &mut output,
                )
            };
            if ok == 0 {
                return Err(io::Error::last_os_error());
            }
            let buffer = std::slice::from_raw_parts_mut(output.pbData, output.cbData as _);
            let result = buffer.to_vec();
            sodiumoxide::utils::memzero(buffer);
            LocalFree(output.pbData as _);
            Ok(result)
        }
    }
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    #[test]
    fn a_protected_key_opens_again_and_a_changed_one_does_not() {
        let secret = [7u8; 64];
        let mut stored = protect(&secret).unwrap();
        assert!(!stored.windows(secret.len()).any(|part| part == secret));
        assert_eq!(unprotect(&stored).unwrap(), secret);
        let last = stored.len() - 1;
        stored[last] ^= 1;
        assert!(unprotect(&stored).is_err());
        assert!(unprotect(&secret).is_err());
    }
}
