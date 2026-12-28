//! Folders a server keeps for itself, which hold nothing the user put there.

/// The ones NAS and desktop systems make: thumbnails, trash, snapshots.
const SYSTEM: [&str; 10] = [
    "@eadir",                    // Synology
    "#recycle",                  // Synology
    "#snapshot",                 // Synology
    "@recycle",                  // QNAP
    "@recently-snapshot",        // QNAP
    "@__thumb",                  // QNAP
    "$recycle.bin",              // Windows
    "system volume information", // Windows
    "lost+found",                // Linux
    "__macosx",                  // macOS archives
];

/// Whether a folder called `name` is one of those, or hidden (`.Trash-1000`,
/// `.thumbnails`). Synology's `@eaDir` holds files named like the songs next
/// to it, so these are never looked into.
pub fn is_system(name: &str) -> bool {
    name.starts_with('.') || SYSTEM.contains(&name.to_ascii_lowercase().as_str())
}

#[cfg(test)]
mod tests {
    use super::is_system;

    #[test]
    fn a_music_folder_is_never_taken_for_a_system_one() {
        for name in [
            "@eaDir",
            "#recycle",
            "$RECYCLE.BIN",
            ".Trash-1000",
            "lost+found",
        ] {
            assert!(is_system(name), "{name}");
        }
        for name in ["#1 Hits", "@", "$ave", "Recycle", "eaDir", "Lost and Found"] {
            assert!(!is_system(name), "{name}");
        }
    }
}
