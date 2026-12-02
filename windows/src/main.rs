#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod audio;
mod ui;

use eframe::egui;

fn main() -> eframe::Result<()> {
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_title("Muffle")
            .with_inner_size([368.0, 500.0])
            .with_min_inner_size([340.0, 460.0])
            .with_resizable(false),
        ..Default::default()
    };

    eframe::run_native(
        "Muffle",
        options,
        Box::new(|cc| Ok(Box::new(ui::MuffleWindowsApp::new(cc)))),
    )
}
