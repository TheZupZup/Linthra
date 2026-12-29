//! Music on a WebDAV server or a NAS (docs/design/webdav.md).
//!
//! WebDAV is HTTP with a way to list folders, so this is a small client with
//! two questions: what is in this folder, and is it still there. It only ever
//! reads. The one place the password goes is the `Authorization` header of a
//! request to the address the user typed.

pub mod ahead;
pub mod certificate;
pub mod client;
#[cfg(test)]
mod client_test;
pub mod cover;
pub mod covers;
pub mod date;
pub mod folders;
pub mod index;
pub mod lyrics;
pub mod multistatus;
#[cfg(test)]
mod multistatus_test;
pub mod path;
pub mod playlist;
pub mod running;
pub mod scan;
#[cfg(test)]
mod scan_test;
pub mod song;
pub mod stream;
pub mod tag_reader;
pub mod tls;
