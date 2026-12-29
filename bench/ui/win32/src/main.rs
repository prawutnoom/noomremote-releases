#![windows_subsystem = "windows"]
// The My computers page drawn with plain Win32 and GDI, only to measure what the least possible is.
use std::{mem::zeroed, ptr::null};
use windows_sys::Win32::{
    Foundation::*, Graphics::Gdi::*, System::LibraryLoader::GetModuleHandleW,
    UI::{HiDpi::*, WindowsAndMessaging::*},
};

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(Some(0)).collect()
}
const fn rgb(c: u32) -> u32 {
    (c >> 16 & 0xff) | (c & 0xff00) | (c & 0xff) << 16
}

unsafe fn fill(dc: HDC, x: i32, y: i32, w: i32, h: i32, radius: i32, color: u32) {
    let brush = CreateSolidBrush(rgb(color));
    let old = (SelectObject(dc, brush), SelectObject(dc, GetStockObject(NULL_PEN)));
    RoundRect(dc, x, y, x + w + 1, y + h + 1, radius, radius);
    SelectObject(dc, old.0);
    SelectObject(dc, old.1);
    DeleteObject(brush);
}

unsafe fn text(dc: HDC, s: &str, x: i32, y: i32, w: i32, h: i32, size: i32, color: u32, align: u32) {
    let font = CreateFontW(-size, 0, 0, 0, 400, 0, 0, 0, DEFAULT_CHARSET as u32, 0, 0, CLEARTYPE_QUALITY as u32, 0, wide("Leelawadee UI").as_ptr());
    let old = SelectObject(dc, font);
    SetTextColor(dc, rgb(color));
    let mut r = RECT { left: x, top: y, right: x + w, bottom: y + h };
    let s = wide(s);
    DrawTextW(dc, s.as_ptr(), -1, &mut r, align | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);
    SelectObject(dc, old);
    DeleteObject(font);
}

unsafe fn paint(dc: HDC, w: i32, h: i32, mouse: (i32, i32)) {
    fill(dc, 0, 0, w, h, 0, 0x121315);
    SetBkMode(dc, TRANSPARENT as i32);
    text(dc, "คอมพิวเตอร์ของฉัน", 20, 20, 400, 34, 20, 0xf0f2f4, DT_LEFT);
    let action = |label: &str, x: i32, y: i32, bw: i32, primary: bool| {
        let hover = (x..x + bw).contains(&mouse.0) && (y..y + 34).contains(&mouse.1);
        let back = match (primary, hover) { (true, true) => 0x63e6be, (true, false) => 0x3dd6a5, (false, true) => 0x2c2f33, _ => 0x212428 };
        fill(dc, x, y, bw, 34, 12, back);
        text(dc, label, x, y, bw, 34, 14, if primary { 0x0b1512 } else { 0xd5d8dc }, DT_CENTER);
    };
    action("เพิ่มคอมพิวเตอร์", w - 170, 20, 150, true);
    let mut y = 66;
    for (name, status, online) in [
        ("Gaming PC", "ออนไลน์  ·  3 ms  ·  2 จอ", true),
        ("Office PC", "ออนไลน์  ·  12 ms  ·  3 จอ", true),
        ("โน้ตบุ๊กที่บ้าน", "ออฟไลน์", false),
    ] {
        let height = if online { 116 } else { 72 };
        fill(dc, 20, y, w - 40, height, 16, 0x1b1d20);
        text(dc, name, 34, y + 10, 500, 24, 16, 0xf0f2f4, DT_LEFT);
        fill(dc, 34, y + 44, 9, 9, 9, if online { 0x3dd6a5 } else { 0x6b7178 });
        text(dc, status, 52, y + 38, 500, 20, 13, 0x9aa0a6, DT_LEFT);
        if online {
            let half = (w - 76) / 2;
            action("เชื่อมต่อ", 34, y + 68, half, true);
            action("ส่งไฟล์", 42 + half, y + 68, half, false);
        }
        y += height + 12;
    }
}

unsafe extern "system" fn proc(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    match msg {
        WM_MOUSEMOVE => {
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, lp);
            InvalidateRect(hwnd, null(), 0);
            0
        }
        WM_ERASEBKGND => 1,
        WM_PAINT => {
            let mut ps: PAINTSTRUCT = zeroed();
            let dc = BeginPaint(hwnd, &mut ps);
            let mut r: RECT = zeroed();
            GetClientRect(hwnd, &mut r);
            let (memory, bitmap) = (CreateCompatibleDC(dc), CreateCompatibleBitmap(dc, r.right, r.bottom));
            let old = SelectObject(memory, bitmap);
            let at = GetWindowLongPtrW(hwnd, GWLP_USERDATA);
            paint(memory, r.right, r.bottom, ((at & 0xffff) as i32, (at >> 16 & 0xffff) as i32));
            BitBlt(dc, 0, 0, r.right, r.bottom, memory, 0, 0, SRCCOPY);
            SelectObject(memory, old);
            DeleteObject(bitmap);
            DeleteDC(memory);
            EndPaint(hwnd, &ps);
            0
        }
        WM_DESTROY => {
            PostQuitMessage(0);
            0
        }
        _ => DefWindowProcW(hwnd, msg, wp, lp),
    }
}

fn main() {
    unsafe {
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        let (instance, class) = (GetModuleHandleW(null()), wide("UiTestWin32"));
        let mut wc: WNDCLASSW = zeroed();
        wc.lpfnWndProc = Some(proc);
        wc.hInstance = instance;
        wc.lpszClassName = class.as_ptr();
        wc.hCursor = LoadCursorW(0, IDC_ARROW);
        RegisterClassW(&wc);
        CreateWindowExW(0, class.as_ptr(), wide("UI test - Win32").as_ptr(), WS_OVERLAPPEDWINDOW | WS_VISIBLE,
            CW_USEDEFAULT, CW_USEDEFAULT, 816, 639, 0, 0, instance, null());
        let mut msg: MSG = zeroed();
        while GetMessageW(&mut msg, 0, 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
}
