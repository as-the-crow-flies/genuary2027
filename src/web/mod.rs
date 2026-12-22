//! The web build: `index.html` picks the day and calls [`run_day`].

use wasm_bindgen::prelude::*;
use wasm_bindgen::JsCast;

/// Run day `name` (`"07"`) with `seed`. Returns false if there is none.
#[wasm_bindgen]
pub fn run_day(name: &str, seed: u32) -> bool {
    console_log::init_with_level(log::Level::Warn).ok();
    std::panic::set_hook(Box::new(|info| {
        console_error_panic_hook::hook(info);
        show_message(&info.to_string());
    }));
    let found = crate::days().any(|day| day == name);
    if found {
        crate::run(name, crate::Options { seed, record: None });
    }
    found
}

/// The `<canvas id="canvas">` element from `index.html`.
pub fn canvas() -> web_sys::HtmlCanvasElement {
    web_sys::window()
        .and_then(|window| window.document())
        .and_then(|document| document.get_element_by_id("canvas"))
        .and_then(|element| element.dyn_into().ok())
        .expect("index.html needs a <canvas id=\"canvas\">")
}

/// Put the seed in the address, so this variant can be shared.
pub fn show_seed(seed: u32) {
    let Some(window) = web_sys::window() else { return };
    let Ok(search) = window.location().search() else { return };
    let Ok(params) = web_sys::UrlSearchParams::new_with_str(&search) else { return };
    params.set("seed", &seed.to_string());
    let url = format!("?{}", String::from(params.to_string()));
    if let Ok(history) = window.history() {
        history.replace_state_with_url(&JsValue::NULL, "", Some(&url)).ok();
    }
}

/// Sound on or off, from a click on the page's icon.
#[wasm_bindgen]
pub fn toggle_sound() {
    speaker::toggle();
}

mod speaker {
    use wasm_bindgen::prelude::*;

    #[wasm_bindgen(module = "/src/web/speaker.js")]
    extern "C" {
        pub fn toggle();
        pub fn on() -> bool;
        pub fn now() -> f64;
        pub fn delay() -> f64;
        pub fn play(at: f64, samples: &[f32]);
    }
}

/// As `Speaker` in `src/speaker.rs`.
#[derive(Default)]
pub struct Speaker;

impl Speaker {
    pub fn toggle(&mut self) {
        speaker::toggle();
    }

    pub fn on(&self) -> bool {
        speaker::on()
    }

    pub fn now(&self) -> f64 {
        speaker::now()
    }

    pub fn delay(&self) -> f64 {
        speaker::delay()
    }

    pub fn player(&self) -> impl FnOnce(f64, &[f32]) {
        speaker::play
    }
}

/// Show a message (e.g. a panic) on the page.
fn show_message(message: &str) {
    if let Some(element) = web_sys::window()
        .and_then(|window| window.document())
        .and_then(|document| document.get_element_by_id("message"))
    {
        element.set_text_content(Some(message));
        element.remove_attribute("hidden").ok();
    }
}
