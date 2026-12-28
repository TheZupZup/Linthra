#![no_main]

use linthra_core::cast::fuzz;

libfuzzer_sys::fuzz_target!(|data: &[u8]| {
    // Anything on the network can be on the other end of a cast connection.
    // Whatever it sends is an answer or a refusal, never a crash.
    fuzz::stranger(data);
    if let Ok(text) = std::str::from_utf8(data) {
        fuzz::genuine(text);
    }
});
