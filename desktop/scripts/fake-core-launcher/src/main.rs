//! Fake core launcher: runs the embedded `fake-core.mjs` with `node` (from PATH), passing on the
//! arguments, the environment and the standard streams, and exits with node's exit code.
//! Development and CI only: it never touches a device (neither does the script).
//!
//! Test only. The script travels as the text of `-e`, so it must stay well under the Windows
//! command-line limit (32 767 characters; it is about 5 KB). `node` is whatever `node` is first in
//! PATH: nothing checks its version or where it comes from, which is fine for CI and development
//! and never for a release.

use std::process::{exit, Command};

const SCRIPT: &str = include_str!("../../fake-core.mjs");

fn main() {
    // `-e` takes the script as text; strip the shebang line, which is not JavaScript there.
    let source = match SCRIPT.strip_prefix("#!") {
        Some(rest) => rest.split_once('\n').map_or("", |(_, body)| body),
        None => SCRIPT,
    };
    let status = Command::new("node")
        .arg("--input-type=module")
        .arg("-e")
        .arg(source)
        .arg("--")
        .args(std::env::args_os().skip(1))
        .status();
    match status {
        Ok(status) => exit(status.code().unwrap_or(1)),
        Err(e) => {
            eprintln!("fake-core-launcher: could not run node: {e}");
            exit(127);
        }
    }
}
