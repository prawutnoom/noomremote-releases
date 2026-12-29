# Phase 2: วิเคราะห์ Source Code ของ RustDesk 1.5.5

ฐาน: tag `1.5.5` (`c8fcee54f`), submodule `libs/hbb_common` (`4aa4ed265`)
ตัวเลข crates มาจาก `cargo metadata` ของ target `x86_64-pc-windows-msvc` กับ features `hwcodec,vram,flutter`

## 1. โครงสร้าง

| ส่วน | บรรทัด | หน้าที่ |
|---|---:|---|
| `src/` | 157,579 | แอปหลักทั้งหมด (รวมส่วนย่อยข้างล่างและไฟล์แปลภาษา) |
| `src/server/` | 34,443 | ฝั่งเครื่องที่ถูกควบคุม: จับภาพ, เข้ารหัส, input, clipboard, ไฟล์ |
| `src/client/` + `client.rs` | ~11,000 | ฝั่งผู้ควบคุม: เชื่อมต่อ, ถอดรหัส, ส่ง input |
| `src/platform/` | 16,829 | โค้ดเฉพาะ OS รวม Windows Service |
| `libs/scrap/` | 16,485 | DXGI / GDI capture และ codec ทั้งหมด |
| `libs/hbb_common/` | 13,328 | config, เข้ารหัส, TCP/UDP/WebRTC, protobuf |
| `flutter/lib/` | 80,184 | UI เดิม (รวม mobile และ web) |

โปรเซสบน Windows:

| คำสั่ง | สิทธิ์ | หน้าที่ |
|---|---|---|
| `--service` | SYSTEM, session 0 | ตัวเฝ้า เปิด `--server` ใน session ที่ใช้งานอยู่ |
| `--server` | SYSTEM, session ผู้ใช้ | รับการเชื่อมต่อ จับภาพ ส่ง input |
| `--tray` | ผู้ใช้ | ไอคอน System Tray |
| `--cm` | ผู้ใช้ | หน้าต่างแจ้งว่ามีคนรีโมทอยู่ |
| ไม่มี argument | ผู้ใช้ | หน้าต่างหลัก |

## 2. ส่วนที่ต้องเก็บ

- `libs/scrap` ส่วน `dxgi`, `hwcodec`, `vram`, `vpxcodec`, `aom` (สองตัวหลังเป็น software fallback)
- `src/server/`: `connection`, `video_service`, `video_qos`, `display_service`, `input_service`, `clipboard_service`, `portable_service`
- `src/client.rs`, `src/client/io_loop.rs`, `src/ui_session_interface.rs`, `src/keyboard.rs`
- `src/rendezvous_mediator.rs`, `src/lan.rs`, `src/kcp_stream.rs`, `src/ipc.rs`
- `libs/hbb_common`, `libs/base`, `libs/enigo`, `libs/clipboard`
- `src/platform/windows.rs` และ `src/platform/macos.rs` (ดูข้อ 7)

## 3. ส่วนที่ถอดได้

คอลัมน์ crates คือจำนวนที่หายไปเมื่อถอดกลุ่มนั้นกลุ่มเดียว ตั้งต้นที่ 479 (รวม crate ของโปรเจกต์เอง)

| กลุ่ม | crates | ไฟล์หลัก |
|---|---:|---|
| WebRTC transport | 76 | `libs/hbb_common/src/webrtc.rs`, `rendezvous_mediator.rs` (**ยังไม่ตัดสินใจ**, ดูข้อ 6) |
| HTTP API / Account / Updater | 26 | `src/hbbs_http/`, `src/updater*`, `src/update_*.rs` |
| Audio / Voice call | 18 | `src/server/audio_service*`, `src/client/audio_*`, `src/audio_resampler*` |
| Terminal | 11 | `src/server/terminal_*.rs` (ดึง repo `wezterm` ~290 MB ตอน fetch) |
| Camera | 10 | `libs/scrap/src/common/camera.rs` |
| Whiteboard | 10 | `src/whiteboard/` |
| Flutter bridge | 6 | `src/flutter*.rs`, `src/bridge_generated*` (ขึ้นกับการเลือก UI) |
| Sciter UI + QR | 5 | `src/ui.rs`, `src/ui/` |
| 2FA (TOTP / Telegram) | 4 | `src/auth_2fa.rs` |
| Virtual display, WOL, shutdown | 4 | `src/virtual_display_manager.rs`, `libs/virtual_display` |
| Remote printer | 2 | `libs/remote_printer`, `src/server/printer_service.rs` |
| Recording | 2 | `libs/scrap/src/common/record.rs` |
| Toast, wallpaper | 3 | `src/core_main.rs`, `src/server/connection.rs` |
| Port forward / RDP | 0 | `src/port_forward*.rs`, `src/server/port_forward_mux.rs` |
| Privacy mode | 0 | `src/privacy_mode/`, `src/privacy_mode.rs` |
| Linux / Android / iOS / Web | - | `libs/scrap/src/{wayland,x11,android}`, `src/platform/linux*`, `flutter/{android,ios,linux,web}`, `flatpak`, `appimage`, `fastlane` |
| ภาษาอื่น | - | `src/lang/*.rs` เหลือ `en.rs` และ `th.rs` |

ผลรวมที่คำนวณได้:

- ถอดเฉพาะฟีเจอร์ โดยเก็บ WebRTC, HTTP และ Flutter bridge ไว้: **479 → 408**
- ถอดทั้งหมดในตาราง: **479 → 298**

## 4. จุดที่กระทบ Performance

สิ่งที่ยืนยันจากโค้ดแล้ว ส่วนผลลัพธ์ของการแก้ต้องวัดใน Phase 6

1. **Threads ตอน idle** `src/server.rs:665` ใช้ `#[tokio::main]` แบบ multi-thread จึงสร้าง worker เท่าจำนวน logical core เครื่องทดสอบมี 32 core และโปรเซส `--server` มี 52 threads ควรจำกัด worker เป็นจำนวนคงที่
2. **FPS เริ่มต้น** `src/server/video_qos.rs:51` ตั้งค่าเริ่มต้น 30 FPS, เริ่ม session ที่ 15 FPS และเพดาน 120 FPS ต้องเปลี่ยนตาม Performance Profile
3. **ลูปจับภาพ** `src/server/video_service.rs` ทำ capture → encode → รอให้ทุก connection ส่งเฟรมเสร็จ → sleep ให้ครบคาบ
   - ข้อดี: มีเฟรมค้างได้ทีละหนึ่ง เฟรมเก่าไม่สะสม
   - ข้อเสีย: capture, encode และ send เรียงกันใน thread เดียว เวลารวมต้องไม่เกิน 16.7 ms ที่ 60 FPS และ 8.3 ms ที่ 120 FPS
4. **Input** มี thread แยก (`Connection::handle_input`) อยู่แล้ว แต่ข้อความ input เข้ามาทาง stream เดียวกับข้อมูลไฟล์ ต้องตรวจว่าการส่งไฟล์ทำให้ input ช้าลงแค่ไหน
5. **Software fallback** `libs/scrap/src/common/vpxcodec.rs:84` ตั้ง `rc_dropframe_thresh = 25` ทำให้ VP9 ทิ้ง 85 จาก 120 เฟรมที่ 1080p เมื่อทั้งจอเลื่อน ขณะที่ AV1 ไม่ทิ้งเลย (ดู `01-baseline.md`)
6. **ลูปรับการเชื่อมต่อตรง** `src/rendezvous_mediator.rs:1411` ตื่นทุก ~1.1 วินาทีแม้ไม่มีงาน

## 5. ความปลอดภัยและ Pairing

สองข้อนี้กำหนดการออกแบบ Phase 4:

- **การต่อตรงผ่าน IP ของเดิมไม่เข้ารหัส** `direct_server()` เรียก `create_tcp_connection(..., secure = false, ...)` และฝั่ง client จะถอยไปใช้แบบไม่เข้ารหัสเมื่อไม่มีกุญแจที่เซิร์ฟเวอร์เซ็นรับรอง
- **`src/trusted_devices/` ของเดิมไม่ใช่ระบบไร้รหัสผ่าน** ใช้ข้าม 2FA เท่านั้น ยังต้องผ่านรหัสผ่านหรือการกดยอมรับก่อน

แนวทางที่จะทำ:

1. แต่ละเครื่องมีกุญแจ Ed25519 ประจำเครื่อง (มีอยู่แล้วใน `Config::get_key_pair`) ย้ายกุญแจลับไปเก็บด้วย Windows DPAPI
2. จับคู่ครั้งแรก: แลกกุญแจสาธารณะ แล้วเจ้าของยืนยันรหัสสั้นที่คำนวณจากกุญแจทั้งสองฝั่ง โดยต้องเห็นตรงกันทั้งสองเครื่อง
3. ครั้งต่อไป: ตรวจลายเซ็นกับกุญแจที่จำไว้ **ทั้งสองทาง** ผูกกับ key exchange ของ session นั้น และใช้การเข้ารหัสเดิมของ RustDesk
4. ไม่มีทางถอยไปแบบไม่เข้ารหัส ถ้ากุญแจไม่ตรงหรือไม่รู้จักให้ปฏิเสธ
5. เพิกถอนสิทธิ์: ลบกุญแจออกและตัด session ที่เปิดอยู่ทันที

## 6. เรื่องที่ต้องตัดสินจากผลทดสอบ

- **WebRTC**: หนักที่สุด (76 crates) แต่เป็นหนึ่งในวิธีเจาะ NAT วิธีอื่นที่ยังเหลือคือ LAN ตรง, เครือข่ายส่วนตัว, TCP/UDP hole punching, KCP และ Relay ต้องลองต่อข้ามเครือข่ายจริงก่อนตัด
- **UI framework**: หน้าต่างหลักของ Flutter เดิมใช้ RAM 143 MB และ 201 threads (ดู `01-baseline.md`) จึงห่างจากเป้า 50 MB มาก จะทำตัวอย่างหน้า My Computers ด้วยตัวเลือกอื่นแล้ววัดด้วย `bench/startup.ps1` ตัวเดียวกัน

## 7. macOS

เอกสารความต้องการระบุทั้ง "รองรับ Windows x64 เท่านั้น" และ "ฟีเจอร์สำหรับ macOS" ในรายการที่ต้องเก็บ
เจ้าของตัดสินใจแล้วว่าให้ **เก็บโค้ด macOS ไว้ใน Source** ส่วนการ build, ทดสอบ และส่งมอบทำเฉพาะ Windows
เพราะการ build และทดสอบ macOS ต้องใช้เครื่อง Mac
