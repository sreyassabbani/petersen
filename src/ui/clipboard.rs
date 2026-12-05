use anyhow::{Context, Result};
use std::{
    io::Write,
    process::{Command, Stdio},
};

#[cfg(target_os = "macos")]
pub(super) fn copy_to_clipboard(code: &str) -> Result<()> {
    copy_with(
        Command::new("/usr/bin/pbcopy").env("LC_ALL", "en_US.UTF-8"),
        code,
    )
}

#[cfg(not(target_os = "macos"))]
pub(super) fn copy_to_clipboard(code: &str) -> Result<()> {
    // WSLg can set DISPLAY and WAYLAND_DISPLAY too. Prefer the Windows
    // clipboard so text can be pasted into a Windows editor.
    #[cfg(target_os = "linux")]
    if std::env::var_os("WSL_DISTRO_NAME").is_some()
        || std::fs::read_to_string("/proc/sys/kernel/osrelease")
            .is_ok_and(|release| release.to_ascii_lowercase().contains("microsoft"))
    {
        return copy_with(
            Command::new("powershell.exe").args([
                "-NoProfile",
                "-NonInteractive",
                "-Command",
                // Decode the piped bytes explicitly instead of relying on
                // the Windows console code page or line-based input.
                "$ErrorActionPreference = 'Stop'; \
                 $reader = [IO.StreamReader]::new([Console]::OpenStandardInput(), [Text.Encoding]::UTF8); \
                 Set-Clipboard -Value ($reader.ReadToEnd())",
            ]),
            code,
        )
        .context("Windows clipboard via WSL interop");
    }

    if std::env::var_os("WAYLAND_DISPLAY").is_some_and(|display| !display.is_empty()) {
        let result = copy_with(Command::new("wl-copy").args(["--type", "text/plain"]), code);
        if result.is_ok() || !has_x11_display() {
            return result.context("Wayland clipboard needs wl-clipboard");
        }
    }
    if has_x11_display() {
        return copy_with(
            Command::new("xclip").args(["-selection", "clipboard"]),
            code,
        )
        .context("X11 clipboard needs xclip");
    }
    anyhow::bail!("No Wayland or X11 clipboard is available")
}

#[cfg(not(target_os = "macos"))]
fn has_x11_display() -> bool {
    std::env::var_os("DISPLAY").is_some_and(|display| !display.is_empty())
}

fn copy_with(command: &mut Command, code: &str) -> Result<()> {
    let program = command.get_program().to_string_lossy().into_owned();
    let mut child = command
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .with_context(|| format!("starting {program}"))?;
    let written = child.stdin.take().unwrap().write_all(code.as_bytes());
    let status = child.wait()?;
    anyhow::ensure!(status.success(), "{program} exited with {status}");
    written.with_context(|| format!("writing to {program}"))
}
