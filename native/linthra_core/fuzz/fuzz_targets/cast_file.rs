#![no_main]

use linthra_core::cast::fuzz;

libfuzzer_sys::fuzz_target!(|data: &[u8]| {
    // Looking for a file's tags on the way to a Cast device may find nothing,
    // but never crashes, and blanks the same whatever piece is asked for.
    fuzz::file(data);
});
