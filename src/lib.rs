//! Genuary 2027: one signed distance field a day, in one shader each (`days/`).

mod app;
mod clock;
mod finish;
mod gpu;
#[cfg(not(target_arch = "wasm32"))]
mod record;
mod scene;
#[cfg(not(target_arch = "wasm32"))]
#[allow(dead_code)] // `imports` is only used by build.rs
#[path = "../build/shader.rs"]
mod shader;
mod sound;
#[cfg(not(target_arch = "wasm32"))]
mod speaker;
#[cfg(target_arch = "wasm32")]
mod web;

pub use app::{run, Options, Record};
pub use scene::days;
