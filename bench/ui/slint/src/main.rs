#![windows_subsystem = "windows"]
// The My computers page drawn with Slint, only to measure the framework.
slint::slint! {
    component Action inherits Rectangle {
        in property <string> label;
        in property <bool> primary;
        height: 34px; border-radius: 6px;
        background: area.has-hover ? (primary ? #63e6be : #2c2f33) : (primary ? #3dd6a5 : #212428);
        area := TouchArea {}
        Text { text: label; color: primary ? rgb(11, 21, 18) : #d5d8dc; font-size: 14px; }
    }
    component Card inherits Rectangle {
        in property <string> name;
        in property <string> status;
        in property <bool> online;
        height: online ? 116px : 72px; border-radius: 8px; background: #1b1d20;
        VerticalLayout {
            padding: 14px; spacing: 8px;
            Text { text: name; color: #f0f2f4; font-size: 16px; font-weight: 600; }
            HorizontalLayout {
                spacing: 8px;
                VerticalLayout { alignment: center; Rectangle { width: 9px; height: 9px; border-radius: 4.5px; background: online ? #3dd6a5 : #6b7178; } }
                Text { text: status; color: #9aa0a6; font-size: 13px; }
            }
            if online: HorizontalLayout { spacing: 8px; Action { label: "เชื่อมต่อ"; primary: true; } Action { label: "ส่งไฟล์"; } }
        }
    }
    export component Main inherits Window {
        title: "UI test - Slint"; preferred-width: 800px; preferred-height: 600px; background: #121315;
        default-font-family: "Leelawadee UI";
        VerticalLayout {
            padding: 20px; spacing: 12px; alignment: start;
            HorizontalLayout {
                Text { text: "คอมพิวเตอร์ของฉัน"; color: #f0f2f4; font-size: 20px; vertical-alignment: center; }
                Action { width: 150px; label: "เพิ่มคอมพิวเตอร์"; primary: true; }
            }
            Card { name: "Gaming PC"; status: "ออนไลน์  ·  3 ms  ·  2 จอ"; online: true; }
            Card { name: "Office PC"; status: "ออนไลน์  ·  12 ms  ·  3 จอ"; online: true; }
            Card { name: "โน้ตบุ๊กที่บ้าน"; status: "ออฟไลน์"; online: false; }
        }
    }
}
fn main() -> Result<(), slint::PlatformError> {
    Main::new()?.run()
}
