extern crate base;
#[cfg(target_os = "macos")]
use base::platform::macos;

fn main() {
    #[cfg(target_os = "macos")]
    let res = macos::alert(
        "System Preferences".to_owned(),
        "warning".to_owned(),
        "test title".to_owned(),
        "test message".to_owned(),
        ["Ok".to_owned()].to_vec(),
    );
    #[cfg(target_os = "macos")]
    println!("result {:?}", &res);
}
