# Phase 3: สิ่งที่ตัดออกจาก RustDesk 1.5.5

ตัดที่ Source, Protocol, Build และ Dependency ไม่ได้แค่ซ่อนปุ่ม ทุกขั้นแยก commit จึงย้อนกลับทีละขั้นได้ด้วย `git revert`

## 1. ภาพรวม

| | RustDesk 1.5.5 | Noom Remote หลัง Phase 3 |
|---|---:|---:|
| โค้ด Rust | 208,505 บรรทัด | 92,251 บรรทัด |
| โค้ด Dart | 85,695 บรรทัด | 50,092 บรรทัด |
| Rust packages ใน `Cargo.lock` | 832 | 642 |
| Rust packages ที่ใช้ build Windows จริง | 536 | 451 |
| Flutter packages ใน `pubspec.lock` | 213 | 159 |
| ฟังก์ชันเชื่อม Rust กับ Flutter | 317 | 236 |
| ภาษา | 53 | 2 (ไทย, อังกฤษ) |
| `librustdesk.dll` | 41.6 MB | 31.9 MB |
| โฟลเดอร์โปรแกรม | ~79 MB | 67.8 MB |

ชื่อใน `Cargo.lock` นับแบบไม่ซ้ำเวอร์ชัน ส่วนบรรทัดที่สองนับด้วย
`cargo tree --target x86_64-pc-windows-msvc -e normal,build`

ผลเปิดโปรแกรมอยู่ในหัวข้อ 7

## 2. ฟีเจอร์ที่ตัด

| ฟีเจอร์ | สิ่งที่หายไปใน Source | commit |
|---|---|---|
| Android, iOS, Linux, Web Client | `flutter/{android,ios,linux}`, `flutter/lib/{mobile,web}`, `src/platform/linux*`, `libs/scrap/src/{android,x11,wayland}`, `appimage`, `flatpak`, `fastlane` | `d1d5c97b9` |
| หน้าจอเก่า (Sciter) | `src/ui.rs`, `src/ui/` | `d1d5c97b9` |
| ภาษาอื่นนอกจากไทยและอังกฤษ | `src/lang/*.rs` | `d1d5c97b9` |
| Terminal, Remote Shell | `src/server/terminal_*`, หน้าจอ Terminal | `fda6921fe` |
| Webcam, Camera | `libs/scrap/src/common/camera.rs`, หน้าจอ View Camera | `9099c3991` |
| Remote Printing | `libs/remote_printer`, `src/server/printer_service.rs` | `9099c3991` |
| Audio Streaming, Microphone, Voice Chat | `src/server/audio_service*`, `src/client/audio_playback*`, `src/audio_resampler*` | `ad54223a0` |
| Chat | หน้าต่างแชตทั้งสองฝั่งและข้อความใน Protocol | `ad54223a0` |
| TCP Tunneling, RDP Integration | `src/port_forward*`, `src/server/port_forward_mux.rs`, หน้าจอ Port Forward | `904859b26` |
| Screen Recording, Session Recording | `libs/scrap/src/common/record.rs` | `904859b26` |
| Whiteboard | `src/whiteboard/` | `904859b26` |
| Privacy Mode | `src/privacy_mode*` | `7c3d74399` |
| Plugin System | ข้อความ Plugin ใน Protocol | `7c3d74399` |
| Account, Login, Register, Cloud Account | `src/hbbs_http/`, `login.dart`, `user_model.dart` | `3bb618e5c` |
| Enterprise, Organization, Device Group | `group_model.dart`, `my_group.dart`, การรับ Strategy จากเซิร์ฟเวอร์ | `3bb618e5c` |
| Address Book บน Cloud | `ab_model.dart`, `address_book.dart` | `3bb618e5c` |
| Telemetry, Analytics | การส่งข้อมูลเครื่อง, บันทึกการเชื่อมต่อ และหมายเหตุไปยังเซิร์ฟเวอร์, `fingerprint.rs` | `3bb618e5c` |
| ตัวตรวจและติดตั้งอัปเดต | `src/updater*`, `src/update_*`, `src/platform/windows/verified_update*` | `3bb618e5c` |
| Telegram bot | ส่วนส่งรหัส 2FA ผ่าน Telegram | `3bb618e5c` |

Subscription, Payment, Advertisement, Marketing และ VPN ไม่มีเป็นโมดูลแยกใน Source ของรุ่นนี้
ส่วนที่ใกล้เคียงคือเมนูและลิงก์ของ RustDesk Server Pro ซึ่งหายไปพร้อมระบบ Account

## 3. ผลต่อ Protocol

- ข้อความและ field ของฟีเจอร์ที่ตัดถูกลบออกจาก `libs/base/protos/message.proto` และจองหมายเลขเดิมด้วย `reserved` เพื่อไม่ให้ถูกนำไปใช้ในความหมายอื่น
- ถ้าเครื่องอื่นขอเปิด session ชนิดที่ตัดแล้ว เช่น Terminal หรือ Camera จะถูกปฏิเสธด้วยข้อความ `Not supported by this version`
- `rendezvous.proto` ไม่เปลี่ยน เพราะต้องคุยกับ Rendezvous Server เดิม

## 4. Dependency ที่หายไป

190 ชื่อหายจาก `Cargo.lock` ตัวหลักคือ

| กลุ่ม | crates |
|---|---|
| เสียง | `cpal`, `magnum-opus`, `rubato`, `dasp`, `samplerate`, `ringbuf`, `libpulse-*`, `oboe`, `alsa` |
| HTTP | `reqwest`, `hyper`, `hyper-rustls`, `hyper-tls`, `quinn`, `tower`, `http-body` |
| Terminal | `portable-pty`, `terminfo`, `serial`, `filedescriptor` |
| กล้อง, อัดวิดีโอ | `nokhwa`, `mozjpeg`, `v4l`, `webm` |
| Whiteboard, หน้าจอเก่า | `winit`, `softbuffer`, `tiny-skia`, `ttf-parser`, `fontdb`, `piet`, `sciter-rs`, `qrcode-generator` |
| พิมพ์ | `remote_printer` |
| Linux, Android | `gstreamer*`, `dbus*`, `drm*`, `evdev`, `fuser`, `smithay-client-toolkit`, `android_logger` |

Flutter packages ที่ถอดจาก `pubspec.yaml`: `xterm`, `dash_chat_2`, `google_fonts`, `image_picker`, `qr_code_scanner`, `zxing2`,
`settings_ui`, `sqflite`, `toggle_switch`, `contextmenu`, `auto_size_text_field`, `draggable_float_widget`, `flutter_keyboard_visibility`,
`http`, `dropdown_button2`, `flex_color_picker`

C library `opus` ถูกถอดจาก vcpkg ด้วย

## 5. ส่วนที่ตั้งใจเก็บไว้

| ส่วน | เหตุผล |
|---|---|
| โค้ด macOS | เจ้าของสั่งให้เก็บ แต่ยัง **ไม่ได้ build หรือทดสอบ** หลังการตัด เพราะไม่มีเครื่อง Mac |
| WebRTC | เป็นวิธีต่อตรงข้ามเครือข่ายวิธีหนึ่ง ต้องลองข้ามเครือข่ายจริงก่อนตัดสินใจตัด |
| จอเสมือน (`virtual_display`) | ใช้กับเครื่องที่ไม่ได้ต่อจอ แต่ไม่แนบไดรเวอร์ `usbmmidd_v2` มาด้วย เมนูจะขึ้นเฉพาะเครื่องที่มีไดรเวอร์นี้อยู่แล้ว |
| VP8, VP9, AV1 แบบ CPU | ใช้แทนเมื่อเครื่องไม่มี Hardware Encoder |
| หน้าจอ Flutter เดิม | ใช้ทดสอบระหว่างทาง จะเปลี่ยนใน Phase 5 |

ไฟล์ที่ยังค้างอยู่แต่ไม่ถูกใช้ตอน build Windows:

- `.github/workflows/` ยังเป็นของ RustDesk
- `res/*.py` สำหรับจัดการ RustDesk Server Pro
- `res/msi/`, `res/job.py` และ `build.py` เป็นตัวติดตั้งและสคริปต์ build ของ RustDesk Noom Remote ใช้ `tools/build.ps1` กับ `libs/portable/` แทน
- ไอคอน `auth-*.svg`, `scam.png` และฟอนต์ `gestures.ttf`, `address_book.ttf`, `device_group.ttf` ใน `flutter/assets/` ไม่มีใครเรียกใช้แล้ว แต่ยังติดไปกับโปรแกรม

## 6. ตัดเพิ่มใน Phase 4

ระบบจับคู่ด้วยกุญแจ (ภายหลังเปลี่ยนเป็น[กุญแจเจ้าของ](04-owner-key.md)) มาแทนส่วนต่อไปนี้ทั้งหมด

| สิ่งที่ตัด | สิ่งที่หายไปใน Source |
|---|---|
| รหัสผ่านทุกแบบ (ชั่วคราว, ถาวร, preset) และการกดยอมรับทีละครั้ง | `libs/hbb_common/src/config/permanent_password.rs`, การล็อกอินด้วยรหัสผ่านใน `src/server/connection.rs`, `src/client/login_method.rs` |
| 2FA (TOTP) และ Trusted Devices แบบเดิม | `src/auth_2fa.rs`, `src/trusted_devices/` |
| การเชื่อมต่อแบบไม่เข้ารหัส | ทางเลือกสำรองใน `src/server.rs` และ `src/client.rs` ตอนนี้ตกลงกุญแจไม่ได้คือปิดการเชื่อมต่อ |
| สลับฝั่งผู้ควบคุม (Switch sides) | ข้อความใน Protocol, เมนู และคีย์ลัด |
| เปลี่ยน ID, รายการ ID ที่อนุญาต | หน้าจอและ `--set-id` |
| แท็บ Recent, Favorites, Discovered และ autocomplete | `peer_tab_page.dart`, `peers_view.dart`, `peer_card.dart`, `connection_page.dart` |
| Wake-on-LAN และทางลัดบน Desktop รายเครื่อง | `wol-rs`, การเก็บ MAC address, `create_shortcut` |

โค้ด Rust เหลือ 85,931 บรรทัด และ Dart เหลือ 44,205 บรรทัด (รวมระบบจับคู่ที่เขียนใหม่แล้ว) ฟังก์ชันเชื่อมสองฝั่งเหลือ 195

ผลที่ตามมาคือใช้ร่วมกับ RustDesk ปกติไม่ได้ทั้งสองทิศทาง

### ตัดเพิ่มใน Phase 5

| สิ่งที่ตัด | สิ่งที่หายไปใน Source |
|---|---|
| ธีมสว่างและการสลับธีม | `MyTheme.lightTheme`, ข้อความ `Theme` ใน `src/ipc.rs`, `main_change_theme` |
| PIN ของหน้าตั้งค่า | หน้าจอ, คำสั่ง `--set-unlock-pin` และการเก็บค่าใน `src/ipc.rs` ใช้ UAC ของ Windows แทน |
| สวิตช์แชร์ RDP | `set_share_rdp` และหน้าจอ |
| ย้าย ปักหมุด และย่อแถบเครื่องมือเอง | โค้ดใน `remote_toolbar.dart` และคีย์ลัดปักหมุด |
| FPS ที่ผูกกับคุณภาพแบบกำหนดเอง | ตัวเลื่อน FPS ในหน้าคุณภาพ แทนด้วยเมนู FPS |
| ข้อความแปลที่ไม่มีใครใช้ | 43 รายการใน `src/lang/` |

โค้ด Dart เหลือ 37,299 บรรทัด Rust 85,767 บรรทัด (จบ Phase 4 นับวิธีเดียวกันได้ 40,306 และ 85,810)

## 7. ผลทดสอบ (Phase 3)

เครื่องทดสอบ: Ryzen 9 9950X, RTX 4070 Ti SUPER, RAM 93.6 GB, จอ 2560x1440 ที่ 59 Hz, Windows 11 Pro 26300

### เปิดโปรแกรม

`bench/startup.ps1` นับจากสั่งเปิดจนหน้าต่างปรากฏ RustDesk วัด 5 รอบ, Noom Remote วัด 3 รอบที่ commit `5fa5bc931`

| | RustDesk ทางการ | RustDesk build เอง | หลัง Phase 3 |
|---|---:|---:|---:|
| รอบแรก | 1,277 ms | 404 ms | 730 ms |
| รอบถัดไป | 479 ms | 377 ms | 330-336 ms |
| Working set | 143.0 MB | 138.5 MB | 129.9 MB |
| Private | 173.9 MB | 168.9 MB | 156.0 MB |
| Threads | 201 | 169 | 201 |

รอบแรกเทียบกันตรง ๆ ไม่ได้ เพราะขึ้นกับว่าไฟล์ค้างใน cache ของ Windows อยู่แล้วหรือไม่
RAM ลดลงแค่ราว 10% จึงน่าจะเป็นของ Flutter engine เป็นส่วนใหญ่ จะพิสูจน์ด้วยการวัด UI ตัวเลือกอื่นใน Phase 5

### เทสต์อัตโนมัติ

| ชุด | ผ่าน | ไม่ผ่าน | ข้าม |
|---|---:|---:|---:|
| Rust: แอปหลัก | 193 | 1 | 0 |
| Rust: `hbb_common` | 114 | 1 | 2 |
| Rust: `base`, `scrap`, `enigo`, `clipboard`, `virtual_display` | 33 | 0 | 3 |
| Dart | 151 | 1 | 1 |

ทั้ง 3 ข้อที่ไม่ผ่านเป็นปัญหาเดิมที่ไม่ผ่านบน RustDesk ต้นฉบับในเครื่องนี้เช่นกัน:

- `protected_directory_enforces_creator_permissions` ต้องรันด้วยสิทธิ์ Administrator
- `empty-directory downloads refuse existing local links` ต้องมีสิทธิ์สร้าง symbolic link
- `https_reconnects_for_tls_fallback`

`websocket::tests::test_check_ws` ผ่านบ้างไม่ผ่านบ้าง เพราะผลขึ้นกับจังหวะเวลา

### รีโมทจริง

`bench/session.ps1` ให้ Release build (`505a1fac7`) ต่อเข้าตัวเองที่ `127.0.0.1` แบบดูอย่างเดียว 20 วินาที จอ 2560x1440
เป็นการยืนยันว่าต่อได้ ล็อกอินได้ จับภาพ เข้ารหัส และถอดรหัสได้จริงหลังการตัด

| | ครั้งแรกหลังติดตั้ง | ครั้งถัดไป |
|---|---|---|
| Codec | AV1 บน CPU | H.265 NVENC จาก texture บน GPU โดยตรง |
| เริ่ม session จนได้ภาพแรก | 0.48 วินาที | 0.34 วินาที |
| CPU ฝั่งเครื่องที่ถูกรีโมท | 68.9% ของหนึ่ง core | 3.4% ของหนึ่ง core |
| CPU ฝั่งผู้ควบคุม | 39.1% ของหนึ่ง core | 22.6% ของหนึ่ง core |
| RAM ฝั่งเครื่องที่ถูกรีโมท | 229.9 MB | 119.1 MB |

รันซ้ำอีกครั้งกับ build สุดท้าย (`5fa5bc931`) ได้ H.265 NVENC เช่นเดียวกัน ฝั่งเครื่องที่ถูกรีโมทใช้ 5.2% และฝั่งผู้ควบคุม 23.2% ของหนึ่ง core

ข้อจำกัดของผลชุดนี้:

- สองฝั่งอยู่บนเครื่องเดียวกัน จึง **ไม่ใช่** หลักฐานเรื่องความเร็วเครือข่าย, Input latency หรือ FPS
- ภาพบนจอไม่ได้ถูกควบคุมให้เหมือนกันทั้งสองครั้ง ตัวเลข CPU จึงบอกได้แค่ทิศทาง
- ยังไม่ได้ทดสอบเมาส์, คีย์บอร์ด, Clipboard, หลายจอ และการส่งไฟล์ผ่าน session จริง

สิ่งที่พบและจะแก้ใน Phase 6: ครั้งแรกโปรแกรมใช้เวลาราว 2.5 วินาทีตรวจความสามารถของการ์ดจอ
ถ้ามีคนต่อเข้ามาก่อนตรวจเสร็จ session นั้นจะใช้ CPU ไปจนจบ ไม่สลับมาใช้การ์ดจอเอง
