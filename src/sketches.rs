//! Every sketch, by name: the templates, then the days. `./new.sh 7 particles` adds a day.
//! The same list routes natively (`cargo run -r -- 7`) and on the web (`/07/`), and all of
//! them are built every time, so a change to the kit that breaks an old day fails the build.

use crate::Options;

macro_rules! sketches {
    ($($name:literal => $module:ident at $path:literal,)*) => {
        $(
            #[path = $path]
            mod $module;
        )*

        /// Every name, in order: the last is the newest day.
        pub const SKETCHES: &[&str] = &[$($name),*];

        /// Run the sketch called `name`. Returns false if there is none.
        pub fn start(name: &str, options: Options) -> bool {
            match name {
                $($name => crate::run::<$module::Day>(name, options),)*
                _ => return false,
            }
            true
        }
    };
}

sketches! {
    "fragment" => fragment at "../templates/fragment/main.rs",
    "raymarch" => raymarch at "../templates/raymarch/main.rs",
    "particles" => particles at "../templates/particles/main.rs",
    "pingpong" => pingpong at "../templates/pingpong/main.rs",
    // new.sh adds days above this line
}
