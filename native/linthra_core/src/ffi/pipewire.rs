//! C ABI for [crate::pipewire], called by linux/runner/pipewire_guard.cc
//! rather than by Dart: libmpv makes the call this answers on a thread of its
//! own, where no Dart code can run.

/// Whether a PipeWire server is there to answer libmpv's device lookup.
/// Answers true on a panic, which leaves the lookup to libpipewire.
#[no_mangle]
pub extern "C" fn linthra_pipewire_server_running() -> bool {
    crate::ffi::guard(true, crate::pipewire::server_running_here)
}

#[cfg(test)]
mod tests {
    /// The compiler checks none of this: a renamed function or a dropped
    /// linker flag builds fine and brings the freeze back.
    #[test]
    fn the_runner_still_asks_and_libmpv_still_sees_it() {
        let guard = include_str!("../../../../linux/runner/pipewire_guard.cc");
        assert!(guard.contains("\"linthra_pipewire_server_running\""));
        assert!(guard.contains("\npw_thread_loop_new(const char* name"));
        let build = include_str!("../../../../linux/runner/CMakeLists.txt");
        assert!(build.contains("\"pipewire_guard.cc\""));
        assert!(build.contains("--export-dynamic-symbol=pw_thread_loop_new"));
    }
}
