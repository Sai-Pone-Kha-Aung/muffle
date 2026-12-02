use eframe::egui::{self, Color32, CornerRadius, Pos2, Rect, RichText, Stroke, Vec2};

use crate::audio::{
    list_devices, AudioDeviceEntry, PipelineConfig, VoicePreset, WindowsAudioEngine,
};

// Muffle brand palette matching macOS app (#F9F6EE, #0A111D, #027CFE)
const CANVAS_BONE: Color32 = Color32::from_rgb(249, 246, 238);
const SURFACE_CARD: Color32 = Color32::from_rgb(255, 255, 255);
const BRAND_INK: Color32 = Color32::from_rgb(10, 17, 29);
const MUTED_INK: Color32 = Color32::from_rgb(106, 114, 128);
const BRAND_BLUE: Color32 = Color32::from_rgb(2, 124, 254);
const BRAND_AMBER: Color32 = Color32::from_rgb(245, 158, 11);
const BRAND_RED: Color32 = Color32::from_rgb(239, 68, 68);

pub struct MuffleWindowsApp {
    engine: WindowsAudioEngine,
    config: PipelineConfig,
    inputs: Vec<AudioDeviceEntry>,
    outputs: Vec<AudioDeviceEntry>,
    selected_input: String,
    selected_output: String,
    error_message: Option<String>,
}

impl MuffleWindowsApp {
    pub fn new(cc: &eframe::CreationContext<'_>) -> Self {
        let mut visuals = egui::Visuals::light();
        visuals.panel_fill = CANVAS_BONE;
        visuals.window_fill = CANVAS_BONE;
        visuals.selection.bg_fill = BRAND_BLUE;
        visuals.widgets.active.bg_fill = BRAND_BLUE;
        visuals.override_text_color = Some(BRAND_INK);
        cc.egui_ctx.set_visuals(visuals);

        let config = PipelineConfig::default();
        let (inputs, outputs) = list_devices();

        let selected_input = inputs
            .iter()
            .find(|d| !d.is_likely_virtual)
            .or_else(|| inputs.first())
            .map(|d| d.name.clone())
            .unwrap_or_default();

        let selected_output = outputs
            .iter()
            .find(|d| d.is_vb_cable)
            .or_else(|| outputs.first())
            .map(|d| d.name.clone())
            .unwrap_or_default();

        Self {
            engine: WindowsAudioEngine::new(config.clone()),
            config,
            inputs,
            outputs,
            selected_input,
            selected_output,
            error_message: None,
        }
    }

    fn has_vb_cable(&self) -> bool {
        self.outputs.iter().any(|d| d.is_vb_cable)
    }

    fn refresh_devices(&mut self) {
        let (inputs, outputs) = list_devices();
        self.inputs = inputs;
        self.outputs = outputs;
        if !self.inputs.iter().any(|d| d.name == self.selected_input) {
            self.selected_input = self
                .inputs
                .iter()
                .find(|d| !d.is_likely_virtual)
                .or_else(|| self.inputs.first())
                .map(|d| d.name.clone())
                .unwrap_or_default();
        }
        if !self.outputs.iter().any(|d| d.name == self.selected_output) {
            self.selected_output = self
                .outputs
                .iter()
                .find(|d| d.is_vb_cable)
                .or_else(|| self.outputs.first())
                .map(|d| d.name.clone())
                .unwrap_or_default();
        }
    }

    fn start_or_restart(&mut self) {
        self.error_message = None;
        self.engine.update_config(self.config.clone());
        if let Err(err) = self
            .engine
            .start(&self.selected_input, &self.selected_output)
        {
            self.error_message = Some(err);
        }
    }

    fn toggle_running(&mut self) {
        if self.engine.is_running() {
            self.engine.stop();
        } else {
            self.start_or_restart();
        }
    }
}

impl eframe::App for MuffleWindowsApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        if self.engine.is_running() {
            ctx.request_repaint_after(std::time::Duration::from_millis(50));
        }

        let is_running = self.engine.is_running();
        let metrics = self.engine.metrics();

        egui::CentralPanel::default()
            .frame(egui::Frame::new().fill(CANVAS_BONE).inner_margin(16.0))
            .show(ctx, |ui| {
                // Header
                ui.horizontal(|ui| {
                    draw_muffle_mark(
                        ui,
                        18.0,
                        if is_running && !self.config.noise_cancellation {
                            BRAND_AMBER
                        } else {
                            BRAND_BLUE
                        },
                    );
                    ui.add_space(6.0);
                    ui.vertical(|ui| {
                        ui.label(
                            RichText::new("Muffle")
                                .size(16.0)
                                .strong()
                                .color(BRAND_INK),
                        );
                        let (status_color, status_text) = if !is_running {
                            (MUTED_INK, "Idle")
                        } else if self.config.noise_cancellation {
                            (BRAND_BLUE, "Denoising Active")
                        } else {
                            (BRAND_AMBER, "Bypassed")
                        };
                        ui.horizontal(|ui| {
                            let (rect, _) =
                                ui.allocate_exact_size(Vec2::splat(7.0), egui::Sense::hover());
                            ui.painter().circle_filled(rect.center(), 3.5, status_color);
                            ui.label(RichText::new(status_text).size(11.0).color(MUTED_INK));
                        });
                    });

                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        let btn_color = if is_running { BRAND_RED } else { BRAND_BLUE };
                        let btn_text = if is_running { "Stop" } else { "Start" };
                        let btn = egui::Button::new(
                            RichText::new(btn_text).color(Color32::WHITE).strong(),
                        )
                        .fill(btn_color)
                        .corner_radius(CornerRadius::same(8))
                        .min_size(Vec2::new(68.0, 28.0));
                        if ui.add(btn).clicked() {
                            self.toggle_running();
                        }
                    });
                });

                ui.add_space(12.0);

                // VB-Cable Banner
                let banner_bg = if self.has_vb_cable() {
                    Color32::from_rgba_unmultiplied(2, 124, 254, 20)
                } else {
                    Color32::from_rgba_unmultiplied(245, 158, 11, 28)
                };
                egui::Frame::new()
                    .fill(banner_bg)
                    .corner_radius(CornerRadius::same(12))
                    .inner_margin(10.0)
                    .show(ui, |ui| {
                        ui.set_width(ui.available_width());
                        if self.has_vb_cable() {
                            ui.label(
                                RichText::new("VB-Cable Detected")
                                    .size(12.0)
                                    .strong()
                                    .color(BRAND_INK),
                            );
                            ui.label(
                                RichText::new(
                                    "Route output to CABLE Input, then pick CABLE Output in Zoom/OBS/Discord.",
                                )
                                .size(11.0)
                                .color(MUTED_INK),
                            );
                        } else {
                            ui.label(
                                RichText::new("Tip: Install VB-Cable for virtual mic routing")
                                    .size(12.0)
                                    .strong()
                                    .color(BRAND_INK),
                            );
                            ui.label(
                                RichText::new(
                                    "Install free VB-Cable (vb-audio.com/Cable), or select headphones to test locally.",
                                )
                                .size(11.0)
                                .color(MUTED_INK),
                            );
                        }
                    });

                ui.add_space(12.0);

                // Noise Cancellation & Voice Studio Card
                let card_stroke = if is_running && self.config.noise_cancellation {
                    Stroke::new(1.0_f32, Color32::from_rgba_unmultiplied(2, 124, 254, 115))
                } else {
                    Stroke::new(1.0_f32, Color32::from_rgba_unmultiplied(10, 17, 29, 22))
                };
                egui::Frame::new()
                    .fill(SURFACE_CARD)
                    .stroke(card_stroke)
                    .corner_radius(CornerRadius::same(14))
                    .inner_margin(12.0)
                    .show(ui, |ui| {
                        ui.set_width(ui.available_width());

                        let mut changed = false;
                        ui.horizontal(|ui| {
                            ui.vertical(|ui| {
                                ui.label(
                                    RichText::new("Remove Mic Noise")
                                        .size(13.0)
                                        .strong()
                                        .color(BRAND_INK),
                                );
                                ui.label(
                                    RichText::new("DeepFilterNet3 · 48 kHz real-time AI")
                                        .size(10.5)
                                        .color(MUTED_INK),
                                );
                            });
                            ui.with_layout(
                                egui::Layout::right_to_left(egui::Align::Center),
                                |ui| {
                                    if ui
                                        .checkbox(&mut self.config.noise_cancellation, "")
                                        .changed()
                                    {
                                        changed = true;
                                    }
                                },
                            );
                        });

                        ui.add_space(8.0);
                        ui.horizontal(|ui| {
                            ui.label(
                                RichText::new("Suppression Strength")
                                    .size(11.5)
                                    .color(MUTED_INK),
                            );
                            ui.with_layout(
                                egui::Layout::right_to_left(egui::Align::Center),
                                |ui| {
                                    let val = if self.config.suppression_db >= 99.0 {
                                        "Max".to_string()
                                    } else {
                                        format!("{} dB", self.config.suppression_db.round() as i32)
                                    };
                                    ui.label(RichText::new(val).size(11.5).strong().color(BRAND_BLUE));
                                },
                            );
                        });
                        if ui
                            .add_enabled(
                                self.config.noise_cancellation,
                                egui::Slider::new(&mut self.config.suppression_db, 6.0..=100.0)
                                    .show_value(false),
                            )
                            .changed()
                        {
                            changed = true;
                        }

                        ui.add_space(8.0);
                        ui.separator();
                        ui.add_space(6.0);

                        // Voice Profiles
                        let mut preset_changed = false;
                        ui.horizontal(|ui| {
                            ui.label(RichText::new("Profile").size(11.0).color(MUTED_INK));
                            ui.with_layout(
                                egui::Layout::right_to_left(egui::Align::Center),
                                |ui| {
                                    for preset in VoicePreset::ALL.iter().rev() {
                                        let active = self.config.preset == *preset;
                                        let btn = egui::Button::new(
                                            RichText::new(preset.label()).size(10.5).color(
                                                if active { Color32::WHITE } else { MUTED_INK },
                                            ),
                                        )
                                        .fill(if active {
                                            BRAND_BLUE
                                        } else {
                                            Color32::from_rgba_unmultiplied(10, 17, 29, 15)
                                        })
                                        .corner_radius(CornerRadius::same(10));
                                        if ui.add(btn).clicked() && !active {
                                            self.config.preset = *preset;
                                            preset_changed = true;
                                        }
                                    }
                                },
                            );
                        });

                        ui.add_space(6.0);
                        ui.horizontal(|ui| {
                            if ui
                                .checkbox(&mut self.config.vad_gate, "Smart Gate (VAD)")
                                .changed()
                            {
                                changed = true;
                            }
                            ui.add_space(8.0);
                            if ui
                                .checkbox(&mut self.config.agc, "Voice Boost (AGC)")
                                .changed()
                            {
                                changed = true;
                            }
                        });

                        if changed {
                            self.engine.update_config(self.config.clone());
                        }
                        if preset_changed && is_running {
                            self.start_or_restart();
                        }
                    });

                ui.add_space(10.0);

                // Live Meters
                draw_meter(
                    ui,
                    "Mic In",
                    rms_to_norm(metrics.input_rms),
                    Color32::from_rgb(130, 138, 150),
                );
                ui.add_space(5.0);
                draw_meter(
                    ui,
                    if self.config.noise_cancellation {
                        "Cleaned"
                    } else {
                        "Bypass"
                    },
                    rms_to_norm(metrics.output_rms),
                    if self.config.noise_cancellation {
                        BRAND_BLUE
                    } else {
                        BRAND_AMBER
                    },
                );

                if is_running {
                    ui.add_space(4.0);
                    ui.horizontal(|ui| {
                        let left = if self.config.noise_cancellation {
                            format!(
                                "Noise: -{:.1} dB · SNR: {:.0} dB",
                                metrics.noise_removed_db, metrics.snr_db
                            )
                        } else {
                            "Bypass active".to_string()
                        };
                        ui.label(RichText::new(left).size(10.5).color(MUTED_INK));
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            ui.label(
                                RichText::new(format!("{:.0} ms", metrics.latency_ms))
                                    .size(10.5)
                                    .color(MUTED_INK),
                            );
                        });
                    });
                }

                ui.add_space(12.0);

                // Device Pickers
                let mut device_changed = false;
                ui.label(
                    RichText::new("Physical Microphone (Input)")
                        .size(11.5)
                        .color(MUTED_INK),
                );
                egui::ComboBox::from_id_salt("mic_picker")
                    .width(ui.available_width())
                    .selected_text(&self.selected_input)
                    .show_ui(ui, |ui| {
                        for d in &self.inputs {
                            if ui
                                .selectable_value(&mut self.selected_input, d.name.clone(), &d.name)
                                .changed()
                            {
                                device_changed = true;
                            }
                        }
                    });

                ui.add_space(8.0);
                ui.label(
                    RichText::new("Output Device (VB-Cable Input or Headphones)")
                        .size(11.5)
                        .color(MUTED_INK),
                );
                egui::ComboBox::from_id_salt("out_picker")
                    .width(ui.available_width())
                    .selected_text(&self.selected_output)
                    .show_ui(ui, |ui| {
                        for d in &self.outputs {
                            if ui
                                .selectable_value(
                                    &mut self.selected_output,
                                    d.name.clone(),
                                    &d.name,
                                )
                                .changed()
                            {
                                device_changed = true;
                            }
                        }
                    });

                if device_changed && is_running {
                    self.start_or_restart();
                }

                if let Some(err) = &self.error_message {
                    ui.add_space(8.0);
                    ui.label(RichText::new(err).size(11.0).color(BRAND_RED));
                }

                ui.add_space(12.0);
                ui.horizontal(|ui| {
                    if ui.link("Refresh Devices").clicked() {
                        self.refresh_devices();
                    }
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        ui.label(RichText::new("v0.5.0 · Windows").size(10.5).color(MUTED_INK));
                    });
                });
            });
    }
}

fn rms_to_norm(rms: f32) -> f32 {
    if rms <= 1e-6 {
        return 0.0;
    }
    let db = 20.0 * rms.log10();
    ((db + 60.0) / 60.0).clamp(0.0, 1.0)
}

fn draw_meter(ui: &mut egui::Ui, label: &str, level: f32, color: Color32) {
    ui.horizontal(|ui| {
        ui.add_sized(
            [52.0, 12.0],
            egui::Label::new(RichText::new(label).size(10.5).color(MUTED_INK)),
        );
        let desired = Vec2::new(ui.available_width(), 6.0);
        let (rect, _) = ui.allocate_exact_size(desired, egui::Sense::hover());
        ui.painter().rect_filled(
            rect,
            CornerRadius::same(3),
            Color32::from_rgba_unmultiplied(10, 17, 29, 20),
        );
        if level > 0.0 {
            let fill_rect =
                Rect::from_min_size(rect.min, Vec2::new(rect.width() * level, rect.height()));
            ui.painter()
                .rect_filled(fill_rect, CornerRadius::same(3), color);
        }
    });
}

/// Draws a clean geometric Muffle monogram + electric blue dot matching `public/Frame 1.svg`.
fn draw_muffle_mark(ui: &mut egui::Ui, height: f32, dot_color: Color32) {
    let width = height * (173.0 / 93.0);
    let (rect, _) = ui.allocate_exact_size(Vec2::new(width, height), egui::Sense::hover());
    let p = ui.painter();
    let pt = |x: f32, y: f32| {
        Pos2::new(
            rect.min.x + (x / 173.0) * rect.width(),
            rect.min.y + (y / 93.0) * rect.height(),
        )
    };
    let stroke = Stroke::new(height * 0.24, BRAND_INK);
    p.line_segment([pt(16.0, 76.0), pt(60.0, 18.0)], stroke);
    p.line_segment([pt(60.0, 18.0), pt(102.0, 74.0)], stroke);
    p.line_segment([pt(102.0, 74.0), pt(146.0, 18.0)], stroke);
    p.circle_filled(pt(153.5, 74.5), height * 0.19, dot_color);
}
