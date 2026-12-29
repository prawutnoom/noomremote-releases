# Phase 1: Build ต้นฉบับและ Performance Baseline

วัดเมื่อ 27 ธันวาคม 2026 ใช้เป็นฐานเทียบกับ Noom Remote ใน Phase 7

## เครื่องที่ใช้ทดสอบ

| รายการ | ค่า |
|---|---|
| CPU | AMD Ryzen 9 9950X (16 core / 32 thread) |
| GPU | NVIDIA GeForce RTX 4070 Ti SUPER, driver 32.0.16.1088 |
| RAM | 93.6 GB ที่ Windows มองเห็น |
| จอ | 2560x1440 ที่ 59 Hz ตามที่ Windows รายงาน |
| Network | Intel I226-V 1 Gbps |
| OS | Windows 11 Pro build 26300 |

มีสองชุดที่เทียบกัน:

- **official**: RustDesk 1.5.5+73 ตัวทางการที่ติดตั้งเป็น Service อยู่บนเครื่อง
- **built**: 1.5.5 ที่ build เองจาก tag `1.5.5` โดยไม่แก้ Source (features `hwcodec,vram,flutter`)

## ผลการ Build

| รายการ | ผล |
|---|---|
| `librustdesk.dll` | สำเร็จ, 41.6 MB, ใช้เวลา 5 นาที 15 วินาที |
| Flutter app | สำเร็จ, 1 นาที 49 วินาที |
| โฟลเดอร์ Release ทั้งชุด | 79 MB |
| `rustdesk.exe --version` | `1.5.5` |
| เปิดหน้าต่างจริง | ผ่าน 5/5 รอบ และหน้าต่างวาดเนื้อหาจริง |
| จำนวน crates (Windows, runtime) | 479 |

## Idle

วัด 30 วินาที ไม่มีใครเชื่อมต่อ ด้วย `bench/idle.ps1` (official)

| โปรเซส | CPU (% ของ 1 core) | Working set | Private | Threads |
|---|---:|---:|---:|---:|
| `--service` | 0.10 | 17.5 MB | 4.9 MB | 4 |
| `--server` | 0.26 | 31.1 MB | 15.0 MB | 52 |
| `--tray` | 0.21 | 25.0 MB | 9.8 MB | 35 |
| **รวม** | **0.57** (0.018% ของทั้งเครื่อง) | **73.6 MB** | **29.7 MB** | **91** |

## เปิดโปรแกรม

5 รอบต่อชุด ด้วย `bench/startup.ps1` นับจากสั่งเปิดจนหน้าต่างปรากฏ

| | official | built |
|---|---:|---:|
| รอบแรก | 1,277 ms | 404 ms |
| ค่ากลางของรอบ 2-5 | 479 ms | 377 ms |
| Working set ของหน้าต่างหลัก | 143.0 MB | 138.5 MB |
| Private | 173.9 MB | 168.9 MB |
| Threads | 201 | 169 |

รอบแรกของสองชุดเทียบกันตรง ๆ ไม่ได้ เพราะไฟล์ของชุด built เพิ่งถูกเขียนลงดิสก์จึงค้างอยู่ใน cache แล้ว

## Codec

`codec_bench` ใช้หน้าข้อความจำลองที่เลื่อนทุกเฟรม 120 เฟรม quality 1.0 หน่วยเป็น ms ต่อเฟรม
ผลเต็มอยู่ใน `bench/results/codec-1.5.5.txt` รันสองรอบ ค่า encode เฉลี่ยต่างกันไม่เกินราว 8%

| ขนาด | Encoder | แปลงสี | Encode | Encode p95 | Decode | เฟรมที่ถูกทิ้ง |
|---|---|---:|---:|---:|---:|---:|
| 1080p | H.265 NVENC | 0.43 | 2.92 | 4.10 | 1.78 | 0 |
| 1080p | H.264 NVENC | 0.46 | 2.90 | 4.35 | 2.34 | 0 |
| 1080p | AV1 (CPU) | 0.49 | 8.15 | 10.73 | 3.23 | 0 |
| 1080p | VP9 (CPU) | 0.31 | 7.57 | 29.92 | 7.18 | **85** |
| 1440p | H.265 NVENC | 0.80 | 4.76 | 5.54 | 2.97 | 0 |
| 1440p | AV1 (CPU) | 0.84 | 13.62 | 17.70 | 6.08 | 0 |
| 4K | H.265 NVENC | 1.89 | 9.89 | 11.57 | 5.99 | 0 |
| 4K | AV1 (CPU) | 1.88 | 33.98 | 39.35 | 12.91 | 0 |

อ่านผลได้ว่า:

- NVENC ผ่าน RAM เร็วพอสำหรับ 60 FPS (16.7 ms) ทุกขนาด ที่ 1440p เหลือที่ว่างพอสำหรับ 120 FPS (8.3 ms) แต่ที่ 4K ไม่พอ
- ตัวเลขนี้ **ยังไม่รวม** การจับภาพ, network และการแสดงผล จึงยังไม่ใช่หลักฐานว่ารีโมทได้ที่ FPS นั้น
- VP9 ซึ่งเป็น software fallback ทิ้งเฟรมจำนวนมากเมื่อทั้งจอเลื่อน เพราะตั้ง `rc_dropframe_thresh = 25`
- เครื่องนี้ตรวจพบเฉพาะ NVENC ส่วน AMD AMF และ Intel QSV ยังไม่ได้ทดสอบ

## สิ่งที่ยังไม่ได้วัด

ต้องใช้คอมพิวเตอร์เครื่องที่สอง:

- เวลาเชื่อมต่อ, Input latency, FPS จริง และ Bitrate จริงระหว่างรีโมท
- ผลของการส่งไฟล์ต่อความลื่นของภาพ
- Memory leak จากการรีโมทต่อเนื่อง

ยังไม่ได้วัดเส้นทาง GPU texture (`vram`) ซึ่งไม่ต้องคัดลอกภาพผ่าน RAM จะวัดใน Phase 6

## วิธีวัดซ้ำ

```powershell
powershell -ExecutionPolicy Bypass -File bench\idle.ps1 -Name RustDesk -Label my-test
powershell -ExecutionPolicy Bypass -File bench\startup.ps1 -Exe "C:\Program Files\RustDesk\RustDesk.exe" -Label my-test
. .\tools\env.ps1; cargo run --locked --release -p scrap --example codec_bench --features hwcodec
```
