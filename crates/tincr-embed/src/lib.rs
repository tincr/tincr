//! tincd and `tinc join` for apps that cannot start programs, such as an iOS
//! app extension. The C functions are described in `include/tincr.h`.

mod daemon;
mod ffi;
mod log_sink;

use std::path::Path;

use tinc_tools::cmd::CmdError;
use tinc_tools::cmd::join::{Mode, join as tinc_join};
use tinc_tools::names::{Paths, PathsInput};

pub use daemon::Daemon;
pub use log_sink::set_log;

/// `tinc join` with `dir` as the configuration directory.
///
/// # Errors
/// As `tinc join`. Call it again to go on.
pub fn join(dir: &Path, url: &str) -> Result<(), CmdError> {
    let paths = Paths::for_cli(&PathsInput {
        confbase: Some(dir.to_owned()),
        ..PathsInput::default()
    });
    let mode = Mode::Full {
        paths: &paths,
        force: false,
    };
    tincd::catch_panic(|| tinc_join(url, &mode))
        .unwrap_or_else(|| Err(CmdError::BadInput("tinc join panicked".into())))
}
