//! Installs a newer version over this one, once the main window has downloaded its setup program.

use super::get_install_info;
use hbb_common::{allow_err, bail, log, ResultType};
use sha2::{Digest, Sha256};
use std::{
    fs::OpenOptions, os::windows::fs::OpenOptionsExt, path::Path, process::Command, time::Duration,
};
use winapi::um::winnt::FILE_SHARE_READ;

/// With `--silent-install`: open the main window afterwards.
pub const REOPEN: &str = "reopen";

pub fn start(setup: &Path, sha256: &str) -> ResultType<()> {
    // As long as it is open here, nobody can change it between the check and the start.
    let mut file = OpenOptions::new().read(true).share_mode(FILE_SHARE_READ).open(setup)?;
    let mut hasher = Sha256::new();
    std::io::copy(&mut file, &mut hasher)?;
    if format!("{:x}", hasher.finalize()) != sha256.to_lowercase() {
        bail!("The downloaded file is damaged");
    }
    Command::new(setup).args(["--silent-install", REOPEN]).spawn()?;
    Ok(())
}

pub fn reopen() {
    // The service has only just been started.
    std::thread::sleep(Duration::from_secs(2));
    let (_, _, _, exe) = get_install_info();
    allow_err!(Command::new(exe).spawn());
}

#[cfg(test)]
mod tests {
    #[test]
    fn a_changed_setup_program_is_not_started() {
        let path = std::env::temp_dir().join(format!("noom-update-{}.exe", uuid::Uuid::new_v4()));
        std::fs::write(&path, "abc").unwrap();
        const ABC: &str = "BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD";
        let damaged = super::start(&path, &ABC.replace('B', "C")).unwrap_err().to_string();
        // It gets past the check, and then Windows refuses a file that is no program.
        let intact = super::start(&path, ABC).unwrap_err().to_string();
        std::fs::remove_file(&path).unwrap();
        assert_eq!(damaged, "The downloaded file is damaged");
        assert_ne!(intact, damaged);
    }
}
