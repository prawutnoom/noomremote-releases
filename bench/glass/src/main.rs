//! Measures a running remote session from the outside, the way a person sees it.
//!
//!   glass --viewer-pid 1234 [--host-pid 1235] [--seconds 8] [--pattern 640,300,1280,720] [--viewer 2720,60,1280,800] [--still]
//!
//! A test window on the shared monitor numbers every picture it shows. Both monitors are watched with
//! desktop duplication, so the time between a number appearing there and appearing in the viewer's window
//! on the other monitor is the whole way: capture, encode, send, decode and draw. Both times come from the
//! same clock. Only the strip with the number is read from the screen and nothing is saved.
//!
//! The use of the processor (100 is one full core) and of each engine of the graphics card belongs to the
//! same seconds.
//!
//! `--mirror 10,flip` needs no session: a window of this tool repeats every number 10 ms after it was seen,
//! drawn with a flip (or `blt`) swap chain. That is the least a viewer with a 10 ms pipeline can reach on
//! these two monitors.
//!
//! `--still` keeps the picture still and changes the number at irregular moments, like typing does.
//! The test window and the viewer never take the keyboard focus.
use std::{
    collections::{HashMap, VecDeque},
    mem::zeroed,
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc::{channel, Receiver, Sender},
        Arc,
    },
    time::{Duration, Instant},
};
use windows::{
    core::{w, Interface, Result},
    Win32::{
        Foundation::*,
        Graphics::{
            Direct3D::*,
            Direct3D11::*,
            Dxgi::{Common::*, *},
        },
        Media::timeBeginPeriod,
        System::{
            LibraryLoader::GetModuleHandleW,
            Performance::*,
            ProcessStatus::*,
            Threading::*,
        },
        UI::{HiDpi::*, WindowsAndMessaging::*},
    },
};

/// Number cells: one that is always lit, 16 bits, one parity bit.
const CELLS: usize = 18;
const STRIP: i32 = 64;
const EDGE: i32 = 16;

#[derive(Clone, Copy)]
struct Area {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
}

impl Area {
    fn parse(s: &str) -> Area {
        let v: Vec<i32> = s.split(',').filter_map(|n| n.trim().parse().ok()).collect();
        assert!(v.len() == 4, "expected x,y,width,height, got {s}");
        Area { x: v[0], y: v[1], w: v[2], h: v[3] }
    }
}

struct Args {
    viewer_pid: u32,
    host_pid: u32,
    seconds: u64,
    pattern: Area,
    viewer: Area,
    still: bool,
    mirror: Option<(f64, bool)>,
}

fn args() -> Args {
    let mut a = Args {
        viewer_pid: 0,
        host_pid: 0,
        seconds: 8,
        pattern: Area { x: 640, y: 300, w: 1280, h: 720 },
        viewer: Area { x: 2720, y: 60, w: 1280, h: 800 },
        still: false,
        mirror: None,
    };
    let mut it = std::env::args().skip(1);
    while let Some(k) = it.next() {
        let mut value = || it.next().unwrap_or_else(|| panic!("{k} needs a value"));
        match k.as_str() {
            "--viewer-pid" => a.viewer_pid = value().parse().expect("process id"),
            "--host-pid" => a.host_pid = value().parse().expect("process id"),
            "--seconds" => a.seconds = value().parse().expect("seconds"),
            "--pattern" => a.pattern = Area::parse(&value()),
            "--viewer" => a.viewer = Area::parse(&value()),
            "--mirror" => {
                let v = value();
                let (ms, kind) = v.split_once(',').expect("milliseconds,flip or milliseconds,blt");
                a.mirror = Some((ms.parse().expect("milliseconds"), kind == "flip"));
            }
            "--still" => a.still = true,
            _ => panic!("unknown option {k}"),
        }
    }
    a
}

fn output_at(x: i32, y: i32) -> Result<(IDXGIAdapter1, IDXGIOutput1, RECT)> {
    unsafe {
        let factory: IDXGIFactory1 = CreateDXGIFactory1()?;
        for a in 0.. {
            let adapter = factory.EnumAdapters1(a)?;
            for o in 0.. {
                let Ok(output) = adapter.EnumOutputs(o) else { break };
                let mut d = zeroed();
                output.GetDesc(&mut d)?;
                let r = d.DesktopCoordinates;
                if (r.left..r.right).contains(&x) && (r.top..r.bottom).contains(&y) {
                    return Ok((adapter, output.cast()?, r));
                }
            }
        }
        unreachable!()
    }
}

fn device(adapter: &IDXGIAdapter1) -> Result<(ID3D11Device, ID3D11DeviceContext)> {
    let (mut dev, mut ctx) = (None, None);
    unsafe {
        D3D11CreateDevice(
            &adapter.cast::<IDXGIAdapter>()?,
            D3D_DRIVER_TYPE_UNKNOWN,
            None,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT,
            None,
            D3D11_SDK_VERSION,
            Some(&mut dev),
            None,
            Some(&mut ctx),
        )?;
    }
    Ok((dev.unwrap(), ctx.unwrap()))
}

extern "system" fn proc(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    unsafe { DefWindowProcW(h, m, w, l) }
}

/// Rows of dark marks on a light page: as hard to encode as text, and the same in every run.
fn page(w: i32, h: i32) -> Vec<u32> {
    let mut seed = 7u32;
    let mut px = vec![0xfff4f4f4; (w * h) as usize];
    for line in 0..h / 18 {
        let mut x = 12;
        while x < w - 12 {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            let color = if line % 9 == 0 { 0xff1f6feb } else { 0xff202428 };
            let glyph = seed >> 12;
            for gy in 0..11 {
                for gx in 0..7 {
                    if x + gx < w && (glyph >> ((gx / 2 + gy / 3 * 4) % 16)) & 1 == 1 {
                        px[((line * 18 + 4 + gy) * w + x + gx) as usize] = color;
                    }
                }
            }
            x += if seed >> 29 == 0 { 18 } else { 9 };
        }
    }
    px
}

/// Shows the numbered pictures until `stop`; returns how many were shown.
fn pattern(a: Area, still: bool, stop: Arc<AtomicBool>) -> Result<u32> {
    unsafe {
        let instance = GetModuleHandleW(None)?;
        let class = WNDCLASSW { lpfnWndProc: Some(proc), hInstance: instance.into(), lpszClassName: w!("glass"), ..Default::default() };
        RegisterClassW(&class);
        let hwnd = CreateWindowExW(
            WS_EX_NOACTIVATE | WS_EX_TOPMOST | WS_EX_TOOLWINDOW,
            w!("glass"),
            w!("Noom Remote benchmark"),
            WS_POPUP,
            a.x, a.y, a.w, a.h,
            None, None, instance, None,
        );
        let (adapter, output, _) = output_at(a.x, a.y)?;
        let (dev, ctx) = device(&adapter)?;
        let factory: IDXGIFactory2 = adapter.GetParent()?;
        let chain = factory.CreateSwapChainForHwnd(
            &dev,
            hwnd,
            &DXGI_SWAP_CHAIN_DESC1 {
                Width: a.w as u32,
                Height: a.h as u32,
                Format: DXGI_FORMAT_B8G8R8A8_UNORM,
                SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                BufferUsage: DXGI_USAGE_RENDER_TARGET_OUTPUT,
                BufferCount: 2,
                SwapEffect: DXGI_SWAP_EFFECT_FLIP_DISCARD,
                ..Default::default()
            },
            None,
            None,
        )?;
        dev.cast::<IDXGIDevice1>()?.SetMaximumFrameLatency(1)?;
        let text_h = a.h * 2;
        let px = page(a.w, text_h);
        let mut text = None;
        dev.CreateTexture2D(
            &D3D11_TEXTURE2D_DESC {
                Width: a.w as u32,
                Height: text_h as u32,
                MipLevels: 1,
                ArraySize: 1,
                Format: DXGI_FORMAT_B8G8R8A8_UNORM,
                SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                Usage: D3D11_USAGE_IMMUTABLE,
                BindFlags: D3D11_BIND_SHADER_RESOURCE.0 as u32,
                ..Default::default()
            },
            Some(&D3D11_SUBRESOURCE_DATA { pSysMem: px.as_ptr() as _, SysMemPitch: a.w as u32 * 4, SysMemSlicePitch: 0 }),
            Some(&mut text),
        )?;
        let text = text.unwrap();
        let ctx1: ID3D11DeviceContext1 = ctx.cast()?;
        ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        let (mut n, mut seed) = (0u32, 3u32);
        while !stop.load(Ordering::Relaxed) {
            let mut msg = zeroed();
            while PeekMessageW(&mut msg, None, 0, 0, PM_REMOVE).as_bool() {
                DispatchMessageW(&msg);
            }
            n = n % 65535 + 1;
            let back: ID3D11Texture2D = chain.GetBuffer(0)?;
            let shift = if still { 0 } else { (n * 6 % a.h as u32) / 2 * 2 };
            ctx.CopySubresourceRegion(
                &back, 0, 0, 0, 0, &text, 0,
                Some(&D3D11_BOX { left: 0, top: shift, front: 0, right: a.w as u32, bottom: shift + a.h as u32, back: 1 }),
            );
            number(&dev, &ctx1, &back, a, n)?;
            // Drivers can be told to ignore the wait in Present.
            output.WaitForVBlank()?;
            chain.Present(1, 0).ok()?;
            if still {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                std::thread::sleep(Duration::from_millis(90 + (seed >> 24) as u64 / 3));
            }
        }
        DestroyWindow(hwnd)?;
        Ok(n)
    }
}

/// Draws the magenta strip with the number at the bottom of the picture.
unsafe fn number(dev: &ID3D11Device, ctx: &ID3D11DeviceContext1, back: &ID3D11Texture2D, a: Area, n: u32) -> Result<()> {
    let mut view = None;
    dev.CreateRenderTargetView(back, None, Some(&mut view))?;
    let view = view.unwrap();
    let top = a.h - STRIP;
    ctx.ClearView(&view, &[1.0, 0.0, 1.0, 1.0], Some(&[RECT { left: 0, top, right: a.w, bottom: a.h }]));
    let parity = n.count_ones() & 1;
    let bits = 1 << 17 | n << 1 | parity;
    for i in 0..CELLS as i32 {
        let v = if bits >> (CELLS as i32 - 1 - i) & 1 == 1 { 1.0 } else { 0.0 };
        let inner = a.w - 2 * EDGE;
        let r = RECT {
            left: EDGE + inner * i / CELLS as i32,
            top: top + EDGE,
            right: EDGE + inner * (i + 1) / CELLS as i32,
            bottom: a.h - EDGE,
        };
        ctx.ClearView(&view, &[v, v, v, 1.0], Some(&[r]));
    }
    Ok(())
}

/// Repeats each number `delay` ms after it was composed on the other monitor.
fn mirror(a: Area, delay: f64, flip: bool, numbers: Receiver<(u32, i64)>) -> Result<()> {
    unsafe {
        let hwnd = CreateWindowExW(
            WS_EX_NOACTIVATE | WS_EX_TOPMOST | WS_EX_TOOLWINDOW,
            w!("glass"),
            w!("Noom Remote benchmark"),
            WS_POPUP,
            a.x, a.y, a.w, a.h,
            None, None, GetModuleHandleW(None)?, None,
        );
        let (adapter, _, _) = output_at(a.x, a.y)?;
        let (dev, ctx) = device(&adapter)?;
        let ctx1: ID3D11DeviceContext1 = ctx.cast()?;
        let factory: IDXGIFactory2 = adapter.GetParent()?;
        let chain = factory.CreateSwapChainForHwnd(
            &dev,
            hwnd,
            &DXGI_SWAP_CHAIN_DESC1 {
                Width: a.w as u32,
                Height: a.h as u32,
                Format: DXGI_FORMAT_B8G8R8A8_UNORM,
                SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                BufferUsage: DXGI_USAGE_RENDER_TARGET_OUTPUT,
                BufferCount: if flip { 2 } else { 1 },
                SwapEffect: if flip { DXGI_SWAP_EFFECT_FLIP_DISCARD } else { DXGI_SWAP_EFFECT_SEQUENTIAL },
                ..Default::default()
            },
            None,
            None,
        )?;
        ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        let mut freq = 0;
        QueryPerformanceFrequency(&mut freq)?;
        while let Ok((n, seen)) = numbers.recv() {
            let mut msg = zeroed();
            while PeekMessageW(&mut msg, None, 0, 0, PM_REMOVE).as_bool() {
                DispatchMessageW(&msg);
            }
            let due = seen + (delay * freq as f64 / 1000.0) as i64;
            let mut now = 0;
            while now < due {
                QueryPerformanceCounter(&mut now)?;
                std::hint::spin_loop();
            }
            number(&dev, &ctx1, &chain.GetBuffer(0)?, a, n)?;
            chain.Present(0, 0).ok()?;
        }
        DestroyWindow(hwnd)
    }
}

struct Seen {
    /// Number and the clock ticks when it was first composed on that monitor.
    first: Vec<(u32, i64)>,
    missed: u32,
    unread: u32,
}

/// Reads the numbers that appear inside `a`.
fn watch(a: Area, stop: Arc<AtomicBool>, tell: Option<Sender<(u32, i64)>>) -> Result<Seen> {
    unsafe {
        let (adapter, output, r) = output_at(a.x, a.y)?;
        let (dev, ctx) = device(&adapter)?;
        let dup = output.DuplicateOutput(&dev)?;
        let _ = SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_TIME_CRITICAL);
        // Copies are read once the graphics card has finished them, so watching never holds up the next picture.
        let mut free = Vec::new();
        for _ in 0..8 {
            let mut staging = None;
            dev.CreateTexture2D(
                &D3D11_TEXTURE2D_DESC {
                    Width: a.w as u32,
                    Height: a.h as u32,
                    MipLevels: 1,
                    ArraySize: 1,
                    Format: DXGI_FORMAT_B8G8R8A8_UNORM,
                    SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                    Usage: D3D11_USAGE_STAGING,
                    CPUAccessFlags: D3D11_CPU_ACCESS_READ.0 as u32,
                    ..Default::default()
                },
                None,
                Some(&mut staging),
            )?;
            free.push(staging.unwrap());
        }
        let mut copied: VecDeque<(ID3D11Texture2D, i64)> = VecDeque::new();
        let origin = ((a.x - r.left) as u32, (a.y - r.top) as u32);
        let mut strip: Option<RECT> = None;
        let mut seen = Seen { first: Vec::new(), missed: 0, unread: 0 };
        while !stop.load(Ordering::Relaxed) {
            let (mut info, mut res) = (DXGI_OUTDUPL_FRAME_INFO::default(), None);
            if dup.AcquireNextFrame(1, &mut info, &mut res).is_ok() {
                if info.LastPresentTime != 0 {
                    seen.missed += info.AccumulatedFrames.saturating_sub(1);
                    if let Some(staging) = free.pop() {
                        let tex: ID3D11Texture2D = res.unwrap().cast()?;
                        let part = strip.unwrap_or(RECT { left: 0, top: 0, right: a.w, bottom: a.h });
                        ctx.CopySubresourceRegion(
                            &staging, 0, part.left as u32, part.top as u32, 0, &tex, 0,
                            Some(&D3D11_BOX {
                                left: origin.0 + part.left as u32,
                                top: origin.1 + part.top as u32,
                                front: 0,
                                right: origin.0 + part.right as u32,
                                bottom: origin.1 + part.bottom as u32,
                                back: 1,
                            }),
                        );
                        ctx.Flush();
                        copied.push_back((staging, info.LastPresentTime));
                    } else {
                        seen.missed += 1;
                    }
                }
                dup.ReleaseFrame()?;
            }
            while let Some((staging, time)) = copied.front() {
                let mut map = D3D11_MAPPED_SUBRESOURCE::default();
                if ctx.Map(staging, 0, D3D11_MAP_READ, D3D11_MAP_FLAG_DO_NOT_WAIT.0 as u32, Some(&mut map)).is_err() {
                    break;
                }
                let at = |x: i32, y: i32| {
                    let v = *(map.pData as *const u8).add(y as usize * map.RowPitch as usize + x as usize * 4).cast::<u32>();
                    ((v >> 16 & 255) as i32, (v >> 8 & 255) as i32, (v & 255) as i32)
                };
                if strip.is_none() {
                    strip = find_strip(a, &at);
                }
                if let Some(s) = strip {
                    match read_number(s, &at) {
                        Some(n) => {
                            if seen.first.last().map(|l| l.0) != Some(n) {
                                seen.first.push((n, *time));
                                if let Some(t) = &tell {
                                    let _ = t.send((n, *time));
                                }
                            }
                        }
                        // Moved or covered: look for it again.
                        None if seen.first.len() < 5 => strip = None,
                        None => seen.unread += 1,
                    }
                }
                ctx.Unmap(staging, 0);
                free.extend(copied.pop_front().map(|c| c.0));
            }
        }
        Ok(seen)
    }
}

fn is_edge((r, g, b): (i32, i32, i32)) -> bool {
    r > 140 && b > 140 && g < 110 && r - g > 70 && b - g > 70
}

fn find_strip(a: Area, at: &dyn Fn(i32, i32) -> (i32, i32, i32)) -> Option<RECT> {
    let mut b: Option<RECT> = None;
    for y in 0..a.h {
        // The edge above and below the cells is one unbroken line; other windows may show the same color.
        let (mut best, mut from) = ((0, 0), 0);
        for x in 0..=a.w {
            if x == a.w || !is_edge(at(x, y)) {
                if x - from > best.1 - best.0 {
                    best = (from, x);
                }
                from = x + 1;
            }
        }
        if best.1 - best.0 > a.w / 6 {
            match &mut b {
                Some(b) if (b.left - best.0).abs() < 3 && (b.right - best.1).abs() < 3 => b.bottom = y + 1,
                _ => b = Some(RECT { left: best.0, top: y, right: best.1, bottom: y + 1 }),
            }
        }
    }
    b.filter(|b| b.bottom - b.top >= 8)
}

fn read_number(s: RECT, at: &dyn Fn(i32, i32) -> (i32, i32, i32)) -> Option<u32> {
    let (w, h) = ((s.right - s.left) as f32, s.bottom - s.top);
    let edge = h as f32 * EDGE as f32 / STRIP as f32;
    let mut bits = 0u32;
    for i in 0..CELLS {
        let x = s.left as f32 + edge + (w - 2.0 * edge) * (i as f32 + 0.5) / CELLS as f32;
        let (r, g, b) = at(x as i32, s.top + h / 2);
        // Between two pictures or covered by another window.
        if (r - b).abs() > 60 || (60..195).contains(&g) {
            return None;
        }
        bits = bits << 1 | (g > 127) as u32;
    }
    let n = bits >> 1 & 0xffff;
    (bits >> 17 == 1 && n.count_ones() & 1 == bits & 1).then_some(n)
}

fn viewer_window(pid: u32) -> Option<HWND> {
    extern "system" fn each(h: HWND, l: LPARAM) -> BOOL {
        unsafe {
            let found = &mut *(l.0 as *mut (u32, Option<HWND>, i32));
            let mut pid = 0;
            GetWindowThreadProcessId(h, Some(&mut pid));
            let mut r = RECT::default();
            let _ = GetWindowRect(h, &mut r);
            let size = (r.right - r.left) * (r.bottom - r.top);
            if pid == found.0 && IsWindowVisible(h).as_bool() && size > found.2 {
                found.1 = Some(h);
                found.2 = size;
            }
            TRUE
        }
    }
    let mut found = (pid, None, 0);
    unsafe {
        let _ = EnumWindows(Some(each), LPARAM(&mut found as *mut _ as isize));
    }
    found.1
}

/// Processor and graphics card use of one process between `new` and `line`.
struct Usage {
    pid: u32,
    process: HANDLE,
    cpu: u64,
    at: Instant,
}

impl Usage {
    fn new(pid: u32) -> Option<Usage> {
        let process = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()? };
        Some(Usage { pid, process, cpu: Self::cpu(process), at: Instant::now() })
    }

    fn cpu(process: HANDLE) -> u64 {
        let mut t = [FILETIME::default(); 4];
        let [a, b, k, u] = &mut t;
        let _ = unsafe { GetProcessTimes(process, a, b, k, u) };
        [t[2], t[3]].iter().map(|t| (t.dwHighDateTime as u64) << 32 | t.dwLowDateTime as u64).sum()
    }

    fn json(&self, gpu: &HashMap<(u32, String), f64>) -> String {
        let cpu = (Self::cpu(self.process) - self.cpu) as f64 / self.at.elapsed().as_nanos() as f64 * 10000.0;
        let mut memory = PROCESS_MEMORY_COUNTERS::default();
        let _ = unsafe { K32GetProcessMemoryInfo(self.process, &mut memory, std::mem::size_of_val(&memory) as u32) };
        let mut engines: Vec<String> =
            gpu.iter().filter(|(k, v)| k.0 == self.pid && **v >= 0.05).map(|(k, v)| format!("{}={v:.1}", k.1)).collect();
        engines.sort();
        format!("{{\"cpu\":{cpu:.1},\"workingSetMB\":{:.1},\"gpu\":\"{}\"}}", memory.WorkingSetSize as f64 / 1048576.0, engines.join(" "))
    }
}

/// Percent of each graphics card engine by process, between two calls of `collect`.
struct Gpu {
    query: isize,
    counter: isize,
}

impl Gpu {
    fn new() -> Gpu {
        let mut g = Gpu { query: 0, counter: 0 };
        unsafe {
            PdhOpenQueryW(None, 0, &mut g.query);
            PdhAddEnglishCounterW(g.query, w!("\\GPU Engine(*)\\Utilization Percentage"), 0, &mut g.counter);
            PdhCollectQueryData(g.query);
        }
        g
    }

    fn collect(&self) -> HashMap<(u32, String), f64> {
        let mut sums = HashMap::new();
        unsafe {
            PdhCollectQueryData(self.query);
            let (mut size, mut count) = (0, 0);
            PdhGetFormattedCounterArrayW(self.counter, PDH_FMT_DOUBLE, &mut size, &mut count, None);
            let mut buffer = vec![0u64; size as usize / 8 + 1];
            let items = buffer.as_mut_ptr() as *mut PDH_FMT_COUNTERVALUE_ITEM_W;
            if PdhGetFormattedCounterArrayW(self.counter, PDH_FMT_DOUBLE, &mut size, &mut count, Some(items)) == 0 {
                for i in 0..count as usize {
                    let item = &*items.add(i);
                    // pid_1234_luid_0x0_0x1_phys_0_eng_0_engtype_3D
                    let name = item.szName.to_string().unwrap_or_default();
                    let pid = name.split('_').nth(1).and_then(|p| p.parse().ok()).unwrap_or(0);
                    let engine = name.rsplit("engtype_").next().unwrap_or("").to_lowercase();
                    *sums.entry((pid, engine)).or_insert(0.0) += item.FmtValue.Anonymous.doubleValue;
                }
            }
        }
        sums
    }
}

fn percentile(v: &[f64], p: f64) -> f64 {
    v.get(((v.len() as f64 - 1.0) * p).round() as usize).copied().unwrap_or(f64::NAN)
}

fn main() -> Result<()> {
    let a = args();
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        // Waits of a millisecond, in this process only.
        timeBeginPeriod(1);
        if a.mirror.is_none() {
            let viewer = viewer_window(a.viewer_pid).expect("the viewer has no window");
            SetWindowPos(viewer, HWND_TOPMOST, a.viewer.x, a.viewer.y, a.viewer.w, a.viewer.h, SWP_NOACTIVATE | SWP_SHOWWINDOW)?;
        }
    }
    let (stop, begin) = (Arc::new(AtomicBool::new(false)), Instant::now());
    let shown = { let s = stop.clone(); std::thread::spawn(move || pattern(a.pattern, a.still, s)) };
    let tell = a.mirror.map(|(delay, flip)| {
        let (tx, rx) = channel();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(300));
            mirror(a.viewer, delay, flip, rx).expect("mirror window");
        });
        tx
    });
    let source = { let s = stop.clone(); std::thread::spawn(move || watch(a.pattern, s, tell)) };
    let copy = { let s = stop.clone(); std::thread::spawn(move || watch(a.viewer, s, None)) };
    std::thread::sleep(Duration::from_secs(1));
    let gpu = Gpu::new();
    let (viewer, host) = (Usage::new(a.viewer_pid), Usage::new(a.host_pid));
    while begin.elapsed() < Duration::from_secs(a.seconds) {
        std::thread::sleep(Duration::from_millis(20));
    }
    let engines = gpu.collect();
    let usage = |u: Option<Usage>| u.map_or("null".to_owned(), |u| u.json(&engines));
    let (viewer, host) = (usage(viewer), usage(host));
    stop.store(true, Ordering::Relaxed);
    let _ = shown.join().unwrap()?;
    let (source, copy) = (source.join().unwrap()?, copy.join().unwrap()?);
    let mut freq = 0;
    unsafe { QueryPerformanceFrequency(&mut freq)? };
    let ms = |t: i64| t as f64 * 1000.0 / freq as f64;
    // The first second shows how the session settles and is reported apart.
    let Some(t0) = source.first.first().map(|f| f.1 + freq) else {
        println!("{{\"error\":\"the test window was never seen\"}}");
        return Ok(());
    };
    let at: HashMap<u32, i64> = source.first.iter().copied().collect();
    let late = |from: i64, f: &(u32, i64)| (f.1 >= from).then(|| at.get(&f.0).map(|t| ms(f.1 - t))).flatten();
    let mut lat: Vec<f64> = copy.first.iter().filter_map(|f| late(t0, f)).collect();
    lat.sort_by(f64::total_cmp);
    let times: Vec<i64> = copy.first.iter().filter(|f| f.1 >= t0).map(|f| f.1).collect();
    let mut gaps: Vec<f64> = times.windows(2).map(|t| ms(t[1] - t[0])).collect();
    gaps.sort_by(f64::total_cmp);
    let rate = |v: &[i64]| v.len().saturating_sub(1) as f64 * 1000.0 / ms(v.last().unwrap_or(&0) - v.first().unwrap_or(&0)).max(1.0);
    let src: Vec<i64> = source.first.iter().filter(|f| f.1 >= t0).map(|f| f.1).collect();
    println!(
        "{{\"sourceFps\":{:.1},\"viewerFps\":{:.1},\"latencyMeanMs\":{:.1},\"latencyMedianMs\":{:.1},\"latencyP95Ms\":{:.1},\"latencyMaxMs\":{:.1},\"gapP95Ms\":{:.1},\"gapMaxMs\":{:.1},\"pictures\":{},\"missedByWatcher\":[{},{}],\"unread\":{},\"host\":{host},\"viewer\":{viewer}}}",
        rate(&src), rate(&times), lat.iter().sum::<f64>() / lat.len().max(1) as f64,
        percentile(&lat, 0.5), percentile(&lat, 0.95), percentile(&lat, 1.0),
        percentile(&gaps, 0.95), percentile(&gaps, 1.0), lat.len(), source.missed, copy.missed, copy.unread,
    );
    Ok(())
}
