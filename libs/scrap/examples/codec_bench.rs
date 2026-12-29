//! Repeatable codec timings on a synthetic desktop, for before/after comparisons.
//!
//!   cargo run --release -p scrap --example codec_bench --features hwcodec -- [frames] [WxH ...]
//!
//! `benchmark.rs` encodes whatever is on screen, so its numbers change with the screen content and it
//! stalls while nothing moves. This one scrolls a generated page of text-like glyphs, which is the
//! same on every run and close to the worst common case for a remote desktop: every line changes.
//!
//! "dropped" counts frames the encoder's rate control skipped to stay on its bitrate.
//!
//! It covers colour conversion, encode and decode in system memory. It does not cover capture, the
//! GPU-texture (`vram`) path, the network or rendering.

use base::message_proto::video_frame::Union;
use hbb_common::{bail, serde_json, ResultType};
use hwcodec::ffmpeg_ram::{
    decode::{DecodeContext, Decoder},
    CodecInfo,
};
use scrap::{
    aom::{AomDecoder, AomEncoder, AomEncoderConfig},
    codec::{codec_thread_num, EncoderApi, EncoderCfg},
    convert_to_yuv,
    hwcodec::{check_available_hwcodec, HwCodecConfig, HwRamEncoder, HwRamEncoderConfig},
    EncodeInput, PixelBuffer, Pixfmt, VpxDecoder, VpxDecoderConfig, VpxEncoder, VpxEncoderConfig,
    VpxVideoCodecId,
};
use std::time::{Duration, Instant};

const QUALITY: f32 = 1.0;
const SCROLL_LINES_PER_FRAME: usize = 3;
const FRAME_MS: f64 = 1000.0 / 60.0;

/// A BGRA page taller than the screen; each frame is a window into it, so scrolling costs nothing.
struct Page {
    pixels: Vec<u8>,
    width: usize,
    height: usize,
    lines: usize,
}

impl Page {
    fn new(width: usize, height: usize, frames: usize) -> Self {
        let lines = height + frames * SCROLL_LINES_PER_FRAME;
        let mut pixels = vec![0u8; width * lines * 4];
        let mut seed = 0x2545_F491_4F6C_DD1Du64;
        let mut random = || {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed
        };
        let glyphs: Vec<u64> = (0..64).map(|_| random() & random()).collect();
        let mut row = vec![None; width / 8 + 1];
        for y in 0..lines {
            if y % 16 == 0 {
                // Words of 2 to 9 glyphs with gaps, and a ragged right edge.
                row.iter_mut().for_each(|cell| *cell = None);
                let end = row.len() * (40 + (random() % 60) as usize) / 100;
                let mut x = 2;
                while x < end {
                    for _ in 0..2 + random() % 8 {
                        if x < end {
                            row[x] = Some(glyphs[(random() % 64) as usize]);
                            x += 1;
                        }
                    }
                    x += 1;
                }
            }
            for x in 0..width {
                let ink = y % 16 >= 4
                    && y % 16 < 12
                    && row[x / 8].map_or(false, |g| g >> ((y % 16 - 4) * 8 + x % 8) & 1 == 1);
                let shade = if ink { 225 } else { 30 + (x * 16 / width) as u8 };
                let p = (y * width + x) * 4;
                pixels[p..p + 4].copy_from_slice(&[shade, shade, shade, 255]);
            }
        }
        Page {
            pixels,
            width,
            height,
            lines,
        }
    }

    fn frame(&self, index: usize) -> PixelBuffer<'_> {
        let stride = self.width * 4;
        let top = (index * SCROLL_LINES_PER_FRAME).min(self.lines - self.height);
        PixelBuffer::new(
            &self.pixels[top * stride..(top + self.height) * stride],
            Pixfmt::BGRA,
            self.width,
            self.height,
        )
    }
}

struct Timing(Vec<Duration>);

impl Timing {
    fn mean(&self) -> f64 {
        self.0.iter().sum::<Duration>().as_secs_f64() * 1000.0 / self.0.len().max(1) as f64
    }
    fn p95(&self) -> f64 {
        let mut sorted = self.0.clone();
        sorted.sort();
        sorted
            .get(sorted.len() * 95 / 100)
            .map_or(0.0, |d| d.as_secs_f64() * 1000.0)
    }
}

fn payload(union: Option<Union>) -> Vec<Vec<u8>> {
    let frames = match union {
        Some(Union::Vp8s(f) | Union::Vp9s(f) | Union::Av1s(f) | Union::H264s(f) | Union::H265s(f)) => f,
        _ => return vec![],
    };
    frames.frames.into_iter().map(|f| f.data.to_vec()).collect()
}

fn run(
    name: &str,
    page: &Page,
    frames: usize,
    mut encoder: Box<dyn EncoderApi>,
    decode: impl FnOnce(&[Vec<u8>]) -> ResultType<Timing>,
) -> ResultType<()> {
    let (mut yuv, mut mid) = (Vec::new(), Vec::new());
    let (mut convert_times, mut encode_times) = (Timing(vec![]), Timing(vec![]));
    let mut packets = vec![];
    for i in 0..frames {
        let start = Instant::now();
        convert_to_yuv(&page.frame(i), encoder.yuvfmt(), &mut yuv, &mut mid)?;
        convert_times.0.push(start.elapsed());
        let start = Instant::now();
        // An encoder that buffers reports "no frame" for its first inputs; that is not a failure.
        let out = encoder.encode_to_message(EncodeInput::YUV(&yuv), (i as f64 * FRAME_MS) as i64);
        encode_times.0.push(start.elapsed());
        if let Ok(frame) = out {
            packets.extend(payload(frame.union));
        }
    }
    drop(encoder);
    if packets.is_empty() {
        bail!("encoder produced no output");
    }
    let bytes: usize = packets.iter().map(|p| p.len()).sum();
    let decode_times = decode(&packets)?;
    println!(
        "{:<11}{:<16}{:>8.2}{:>9.2}{:>9.2}{:>9.2}{:>9.2}{:>9}{:>8.1}",
        format!("{}x{}", page.width, page.height),
        name,
        convert_times.mean(),
        encode_times.mean(),
        encode_times.p95(),
        decode_times.mean(),
        decode_times.p95(),
        frames - packets.len().min(frames),
        bytes as f64 * 8.0 / (frames as f64 / 60.0) / 1e6,
    );
    Ok(())
}

fn time_each(packets: &[Vec<u8>], mut f: impl FnMut(&[u8]) -> ResultType<()>) -> ResultType<Timing> {
    let mut times = Vec::with_capacity(packets.len());
    for packet in packets {
        let start = Instant::now();
        f(packet)?;
        times.push(start.elapsed());
    }
    Ok(Timing(times))
}

fn decode_hw(info: &CodecInfo, packets: &[Vec<u8>]) -> ResultType<Timing> {
    let ctx = DecodeContext {
        name: info.name.clone(),
        device_type: info.hwdevice.clone(),
        thread_count: codec_thread_num(16) as _,
    };
    let Ok(mut decoder) = Decoder::new(ctx) else {
        bail!("cannot open decoder {}", info.name);
    };
    time_each(packets, |p| match decoder.decode(p) {
        Ok(_) => Ok(()),
        Err(code) => bail!("decode failed: {code}"),
    })
}

fn bench(page: &Page, frames: usize, hw: &HwCodecConfig) {
    let (width, height) = (page.width, page.height);
    let report = |name: &str, result: ResultType<()>| {
        if let Err(err) = result {
            println!("{width}x{height}  {name}: failed: {err}");
        }
    };
    for (name, codec) in [("VP8", VpxVideoCodecId::VP8), ("VP9", VpxVideoCodecId::VP9)] {
        let cfg = EncoderCfg::VPX(VpxEncoderConfig {
            width: width as _,
            height: height as _,
            quality: QUALITY,
            codec,
            keyframe_interval: None,
        });
        report(name, (|| {
            run(name, page, frames, Box::new(VpxEncoder::new(cfg, false)?), |packets| {
                let mut decoder = VpxDecoder::new(VpxDecoderConfig { codec })?;
                time_each(packets, |p| {
                    decoder.decode(p)?;
                    decoder.flush()?;
                    Ok(())
                })
            })
        })());
    }
    let cfg = EncoderCfg::AOM(AomEncoderConfig {
        width: width as _,
        height: height as _,
        quality: QUALITY,
        keyframe_interval: None,
    });
    report("AV1", (|| {
        run("AV1", page, frames, Box::new(AomEncoder::new(cfg, false)?), |packets| {
            let mut decoder = AomDecoder::new()?;
            time_each(packets, |p| {
                decoder.decode(p)?;
                decoder.flush()?;
                Ok(())
            })
        })
    })());
    for info in &hw.ram_encode {
        let cfg = EncoderCfg::HWRAM(HwRamEncoderConfig {
            name: info.name.clone(),
            mc_name: None,
            width,
            height,
            quality: QUALITY,
            keyframe_interval: None,
        });
        // The hardware decoder the app itself would pick for this format.
        let best = CodecInfo::prioritized(
            hw.ram_decode.iter().filter(|d| d.format == info.format).cloned().collect(),
        );
        let decoder = best.h264.or(best.h265);
        report(&info.name, (|| {
            run(&info.name, page, frames, Box::new(HwRamEncoder::new(cfg, false)?), |packets| {
                match decoder {
                    Some(d) => decode_hw(&d, packets),
                    None => bail!("no decoder for this format"),
                }
            })
        })());
    }
}

fn main() {
    let mut frames = 120;
    let mut sizes = vec![];
    for arg in std::env::args().skip(1) {
        match arg.split_once('x') {
            Some((w, h)) => sizes.push((w.parse().unwrap(), h.parse().unwrap())),
            None => frames = arg.parse().unwrap(),
        }
    }
    if sizes.is_empty() {
        sizes = vec![(1920, 1080), (2560, 1440), (3840, 2160)];
    }
    // Probed here rather than read through HwCodecConfig::get(), which uses the installed app's cache.
    let hw: HwCodecConfig = serde_json::from_str(&check_available_hwcodec()).unwrap_or_default();
    let names = |list: &[CodecInfo]| {
        let names: Vec<_> = list.iter().map(|c| format!("{}/{:?}", c.name, c.hwdevice)).collect();
        names.join(", ")
    };
    println!("hardware encoders: {}", names(&hw.ram_encode));
    println!("hardware decoders: {}", names(&hw.ram_decode));
    println!("{frames} frames, quality {QUALITY}, times in ms, Mbps at 60 FPS\n");
    println!(
        "{:<11}{:<16}{:>8}{:>9}{:>9}{:>9}{:>9}{:>9}{:>8}",
        "size", "encoder", "convert", "encode", "enc p95", "decode", "dec p95", "dropped", "Mbps"
    );
    for (width, height) in sizes {
        bench(&Page::new(width, height, frames), frames, &hw);
    }
}
