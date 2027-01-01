//! The local music scan, moving here from lib/core/sources/local/ phase by
//! phase (docs/development/rust-backend.md).

pub mod availability;
pub mod documents;
pub mod files;
pub mod folders;
pub mod incremental;
pub mod listing;
pub mod mapper;
pub mod merge;
pub mod roots;
pub mod walk;

#[cfg(test)]
mod documents_cases_test;
#[cfg(test)]
mod listing_cases_test;
#[cfg(test)]
mod merge_cases_test;
#[cfg(test)]
mod roots_cases_test;
