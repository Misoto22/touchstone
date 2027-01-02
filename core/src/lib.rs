//! What every Touchstone app shares, whatever it runs on: what the service says, what follows from it, and how it is asked.
//! The app itself sends the requests, with what its system has for that, and draws the pages.
pub mod code;
pub mod core;
pub mod deed;
pub mod derive;
pub mod feed;
pub mod file;
pub mod http;
mod kept;
pub mod line;
pub mod question;
pub mod trouble;
pub mod wire;

#[cfg(feature = "uniffi")]
uniffi::setup_scaffolding!();
