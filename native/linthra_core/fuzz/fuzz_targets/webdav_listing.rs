#![no_main]

use linthra_core::webdav::{certificate::Certificate, multistatus, path::DavPath};

libfuzzer_sys::fuzz_target!(|data: &[u8]| {
    // A WebDAV server's folder listing. Whatever it says, nothing in it may
    // lead out of the folder that was asked for.
    for asked in ["", "remote.php/dav/files/alice"] {
        let asked = DavPath::parse(asked).expect("a plain path");
        let Ok(listing) = multistatus::read(data, &asked) else {
            continue;
        };
        for child in &listing.children {
            assert_eq!(child.path.depth(), 1, "{:?}", child.path);
            assert!(!matches!(child.path.as_str(), "." | ".."));
            // What is saved reads back as the same path.
            assert_eq!(DavPath::parse(child.path.as_str()).as_ref(), Some(&child.path));
            let _ = child.path.label();
        }
    }
    // And the certificate it shows, described before anyone trusts it.
    let _ = Certificate::describe(data);
});
