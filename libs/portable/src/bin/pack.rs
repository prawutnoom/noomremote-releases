//! Packs a program folder into `data.bin`, which `main.rs` carries and unpacks. Run by `tools/build.ps1`.
//!
//!   cargo run --release -p rustdesk-portable-packer --bin pack -- <folder> <executable inside it>
//!
//! Writes the same format as `generate.py`, without needing Python.

use std::{
    error::Error,
    fs, io,
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

const IDENTIFIER: &[u8] = b"rustdesk";

fn collect(dir: &Path, files: &mut Vec<PathBuf>) -> io::Result<()> {
    let mut entries = fs::read_dir(dir)?.collect::<Result<Vec<_>, _>>()?;
    entries.sort_by_key(|entry| entry.file_name());
    for entry in entries {
        if entry.file_type()?.is_dir() {
            collect(&entry.path(), files)?;
        } else {
            files.push(entry.path());
        }
    }
    Ok(())
}

fn length(value: usize) -> Result<[u8; 4], String> {
    u32::try_from(value)
        .map(u32::to_be_bytes)
        .map_err(|_| "a file is larger than 4 GB".to_owned())
}

fn pack(folder: &Path, file: &Path) -> Result<Vec<u8>, String> {
    let name = file
        .strip_prefix(folder)
        .ok()
        .and_then(Path::to_str)
        .ok_or_else(|| format!("unusable name: {}", file.display()))?;
    let content = fs::read(file).map_err(|e| format!("{name}: {e}"))?;
    let params = brotli::enc::BrotliEncoderParams {
        quality: 11,
        lgwin: 24,
        size_hint: content.len(),
        ..Default::default()
    };
    let mut compressed = Vec::new();
    brotli::BrotliCompress(&mut &content[..], &mut compressed, &params)
        .map_err(|e| format!("{name}: {e}"))?;
    let path = format!(".\\{name}");
    let mut entry = Vec::with_capacity(compressed.len() + path.len() + 40);
    entry.extend_from_slice(&length(path.len())?);
    entry.extend_from_slice(path.as_bytes());
    entry.extend_from_slice(&length(compressed.len())?);
    entry.extend_from_slice(&compressed);
    entry.extend_from_slice(format!("{:x}", md5::compute(&content)).as_bytes());
    Ok(entry)
}

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let [folder, exe] = args.as_slice() else {
        return Err("usage: pack <folder> <executable inside it>".into());
    };
    let folder = Path::new(folder);
    if !folder.join(exe).is_file() {
        return Err(format!("{exe} is not in {}", folder.display()).into());
    }
    let mut files = Vec::new();
    collect(folder, &mut files)?;

    let entries: Vec<Result<Vec<u8>, String>> = std::thread::scope(|scope| {
        let workers: Vec<_> = files
            .iter()
            .map(|file| scope.spawn(move || pack(folder, file)))
            .collect();
        workers
            .into_iter()
            .map(|worker| {
                worker
                    .join()
                    .unwrap_or_else(|_| Err("a worker stopped".to_owned()))
            })
            .collect()
    });

    let mut blob = IDENTIFIER.to_vec();
    for entry in entries {
        blob.extend_from_slice(&entry?);
    }
    blob.extend_from_slice(IDENTIFIER);
    blob.extend_from_slice(format!(".\\{exe}").as_bytes());

    let output = Path::new(env!("CARGO_MANIFEST_DIR"));
    let timestamp = SystemTime::now().duration_since(UNIX_EPOCH)?.as_millis();
    fs::write(output.join("data.bin"), &blob)?;
    fs::write(
        output.join("app_metadata.toml"),
        format!("timestamp = {timestamp}\n"),
    )?;
    println!("{} files, {:.1} MB", files.len(), blob.len() as f64 / 1048576.0);
    Ok(())
}
