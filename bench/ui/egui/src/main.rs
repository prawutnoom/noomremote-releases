#![windows_subsystem = "windows"]
// The My computers page drawn with egui, only to measure the framework.
use eframe::egui::{self, Color32, FontData, FontDefinitions, FontFamily, RichText, Rounding};

struct Page;

fn action(ui: &mut egui::Ui, label: &str, primary: bool, width: f32) {
    let (fill, text) = if primary {
        (Color32::from_rgb(0x3d, 0xd6, 0xa5), Color32::from_rgb(0x0b, 0x15, 0x12))
    } else {
        (Color32::from_rgb(0x21, 0x24, 0x28), Color32::from_rgb(0xd5, 0xd8, 0xdc))
    };
    ui.add_sized([width, 34.0], egui::Button::new(RichText::new(label).color(text).size(14.0)).fill(fill).rounding(6.0));
}

fn card(ui: &mut egui::Ui, name: &str, status: &str, online: bool) {
    egui::Frame::none().fill(Color32::from_rgb(0x1b, 0x1d, 0x20)).rounding(Rounding::same(8.0)).inner_margin(14.0).show(ui, |ui| {
        ui.set_width(ui.available_width());
        ui.label(RichText::new(name).size(16.0).color(Color32::from_rgb(0xf0, 0xf2, 0xf4)));
        ui.horizontal(|ui| {
            let (dot, _) = ui.allocate_exact_size(egui::vec2(9.0, 9.0), egui::Sense::hover());
            let color = if online { Color32::from_rgb(0x3d, 0xd6, 0xa5) } else { Color32::GRAY };
            ui.painter().circle_filled(dot.center(), 4.5, color);
            ui.label(RichText::new(status).size(13.0).color(Color32::from_rgb(0x9a, 0xa0, 0xa6)));
        });
        if online {
            ui.horizontal(|ui| {
                let width = (ui.available_width() - 8.0) / 2.0;
                action(ui, "เชื่อมต่อ", true, width);
                action(ui, "ส่งไฟล์", false, width);
            });
        }
    });
}

impl eframe::App for Page {
    fn update(&mut self, ctx: &egui::Context, _: &mut eframe::Frame) {
        let frame = egui::Frame::none().fill(Color32::from_rgb(0x12, 0x13, 0x15)).inner_margin(20.0);
        egui::CentralPanel::default().frame(frame).show(ctx, |ui| {
            ui.spacing_mut().item_spacing = egui::vec2(8.0, 10.0);
            ui.horizontal(|ui| {
                ui.label(RichText::new("คอมพิวเตอร์ของฉัน").size(20.0).color(Color32::WHITE));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| action(ui, "เพิ่มคอมพิวเตอร์", true, 150.0));
            });
            card(ui, "Gaming PC", "ออนไลน์  ·  3 ms  ·  2 จอ", true);
            card(ui, "Office PC", "ออนไลน์  ·  12 ms  ·  3 จอ", true);
            card(ui, "โน้ตบุ๊กที่บ้าน", "ออฟไลน์", false);
        });
    }
}

fn main() -> eframe::Result<()> {
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default().with_inner_size([800.0, 600.0]),
        ..Default::default()
    };
    eframe::run_native("UI test - egui", options, Box::new(|cc| {
        let mut fonts = FontDefinitions::empty();
        if let Ok(font) = std::fs::read("C:/Windows/Fonts/LeelawUI.ttf") {
            fonts.font_data.insert("ui".into(), FontData::from_owned(font));
            for family in [FontFamily::Proportional, FontFamily::Monospace] {
                fonts.families.insert(family, vec!["ui".into()]);
            }
        }
        cc.egui_ctx.set_fonts(fonts);
        Box::new(Page)
    }))
}
