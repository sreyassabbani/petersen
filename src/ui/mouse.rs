//! Terminal capabilities probed once at startup, and pixel-precise mouse
//! positions. Cell-sized positions make panning and dragging step 8 by 16
//! logical pixels at a time.
use super::*;
use base64::Engine as _;
use std::io::Write;

pub(super) struct Capabilities {
    pub cell: (u16, u16),
    /// SGR-Pixels mouse reports (mode 1016).
    pub pixel_mouse: bool,
    /// Kitty graphics from POSIX shared memory (t=s).
    pub shared_memory: bool,
}

/// Run in raw mode, before crossterm starts reading input. The final device
/// attributes request marks the end of the terminal's replies.
pub(super) fn probe() -> Result<Capabilities> {
    use crossterm::terminal::{size, window_size};

    let tmux = graphics::is_tmux();
    let object = if tmux {
        None
    } else {
        graphics::shm::probe_object()
    };
    let mut query = String::from("\x1b_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\x1b\\\x1b[16t");
    if !tmux {
        query.push_str("\x1b[14t\x1b[?1016$p");
    }
    if let Some(name) = &object {
        query.push_str(&format!(
            "\x1b_Gi=32,s=1,v=1,a=q,t=s,f=32;{}\x1b\\",
            base64::engine::general_purpose::STANDARD.encode(name.to_bytes())
        ));
    }
    query.push_str("\x1b[c");
    let reply = exchange(graphics::passthrough(&query, tmux).as_bytes());
    if let Some(name) = &object {
        graphics::shm::unlink(name);
    }
    let reply = reply.context("querying terminal graphics")?;
    let reply = String::from_utf8_lossy(&reply);
    if !reply.contains("\x1b_Gi=31;OK\x1b\\") {
        if tmux {
            anyhow::bail!(
                "Kitty graphics probe failed through tmux. Run directly in a Kitty-compatible terminal."
            );
        }
        anyhow::bail!("Kitty graphics required. Use a Kitty-compatible terminal.");
    }
    let cell = reported_size(&reply, "\x1b[6;")
        .or_else(|| {
            let (width, height) = reported_size(&reply, "\x1b[4;")?;
            let (columns, rows) = size().ok()?;
            pixels_per_cell(width, height, columns, rows)
        })
        .or_else(|| {
            let window = window_size().ok()?;
            pixels_per_cell(window.width, window.height, window.columns, window.rows)
        })
        .context("Terminal did not report a usable cell pixel size")?;
    Ok(Capabilities {
        cell,
        pixel_mouse: !tmux && reports_pixels(&reply),
        shared_memory: object.is_some() && reply.contains("\x1b_Gi=32;OK\x1b\\"),
    })
}

fn reported_size(reply: &str, prefix: &str) -> Option<(u16, u16)> {
    let (_, tail) = reply.split_once(prefix)?;
    let (dimensions, _) = tail.split_once('t')?;
    let (height, width) = dimensions.split_once(';')?;
    pixels_per_cell(width.parse().ok()?, height.parse().ok()?, 1, 1)
}

fn pixels_per_cell(width: u16, height: u16, columns: u16, rows: u16) -> Option<(u16, u16)> {
    let (w, h) = (width.checked_div(columns)?, height.checked_div(rows)?);
    (w != 0 && h != 0).then_some((w, h))
}

fn exchange(query: &[u8]) -> io::Result<Vec<u8>> {
    let mut out = stdout();
    out.write_all(query)?;
    out.flush()?;
    let deadline = Instant::now() + Duration::from_millis(300);
    let mut reply = Vec::new();
    while !finished(&reply) {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            break;
        }
        let mut fd = libc::pollfd {
            fd: libc::STDIN_FILENO,
            events: libc::POLLIN,
            revents: 0,
        };
        // SAFETY: one valid pollfd; read() writes at most buf.len() bytes.
        let ready = unsafe { libc::poll(&mut fd, 1, left.as_millis() as libc::c_int) };
        if ready < 0 {
            let error = io::Error::last_os_error();
            if error.kind() == io::ErrorKind::Interrupted {
                continue;
            }
            return Err(error);
        }
        if ready == 0 {
            break;
        }
        let mut buf = [0u8; 256];
        let n = unsafe { libc::read(libc::STDIN_FILENO, buf.as_mut_ptr().cast(), buf.len()) };
        if n < 0 {
            let error = io::Error::last_os_error();
            if error.kind() == io::ErrorKind::Interrupted {
                continue;
            }
            return Err(error);
        }
        if n == 0 {
            break;
        }
        reply.extend_from_slice(&buf[..n as usize]);
    }
    Ok(reply)
}

/// The device attributes reply (`CSI ? ... c`) arrives last.
fn finished(reply: &[u8]) -> bool {
    reply.windows(3).enumerate().any(|(i, w)| {
        w == b"\x1b[?"
            && reply[i + 3..]
                .iter()
                .find(|b| !(b.is_ascii_digit() || **b == b';'))
                == Some(&b'c')
    })
}

/// `CSI ? 1016 ; Ps $ y` with Ps 1 (set) or 2 (reset) means supported.
fn reports_pixels(reply: &str) -> bool {
    ["\x1b[?1016;1$y", "\x1b[?1016;2$y"]
        .iter()
        .any(|r| reply.contains(r))
}

impl App {
    /// Toolbar cell and canvas-local logical position for a mouse event.
    pub(super) fn pointer(&self, m: &MouseEvent) -> (u16, u16, Option<(f64, f64)>) {
        if !self.pixel_mouse {
            return (m.column, m.row, self.local(m.column, m.row));
        }
        let physical = self.physical_cell;
        let (px, py) = (f64::from(m.column) + 0.5, f64::from(m.row) + 0.5);
        let col = (px / f64::from(physical.0)) as u16;
        let row = (py / f64::from(physical.1)) as u16;
        let p = self.local(col, row).map(|_| {
            (
                px * self.cell.0 / f64::from(physical.0) - f64::from(self.area.x) * self.cell.0,
                py * self.cell.1 / f64::from(physical.1) - f64::from(self.area.y) * self.cell.1,
            )
        });
        (col, row, p)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn mode_report_parsing() {
        assert!(reports_pixels("\x1b[?1016;2$y\x1b[?62;22c"));
        assert!(!reports_pixels("\x1b[?1016;0$y\x1b[?62;22c"));
        assert!(!reports_pixels("\x1b[?62;22c"));
        assert!(finished(b"\x1b[?1016;2$y\x1b[?62;22c"));
        assert!(!finished(b"\x1b[?1016;2$y"));
        assert!(!finished(b"\x1b[?62;2"));
    }
    #[test]
    fn reads_nonzero_pixel_dimensions_in_width_height_order() {
        let reply = "\x1b[6;42;19t\x1b[4;1008;1520t\x1b[?62c";
        assert_eq!(reported_size(reply, "\x1b[6;"), Some((19, 42)));
        assert_eq!(reported_size(reply, "\x1b[4;"), Some((1520, 1008)));
        assert_eq!(reported_size("\x1b[6;0;19t", "\x1b[6;"), None);
        assert_eq!(reported_size("\x1b[6;42;19", "\x1b[6;"), None);
        assert_eq!(pixels_per_cell(1520, 1008, 80, 24), Some((19, 42)));
        assert_eq!(pixels_per_cell(1520, 1008, 0, 24), None);
    }
    #[test]
    fn pixel_positions_are_fractional_cells() {
        let mut app = crate::ui::test_support::app();
        app.pixel_mouse = true;
        // 8x16 physical cells, canvas starting on row 2.
        let event = |column, row| MouseEvent {
            kind: MouseEventKind::Moved,
            column,
            row,
            modifiers: KeyModifiers::NONE,
        };
        let (col, row, p) = app.pointer(&event(83, 40));
        assert_eq!((col, row), (10, 2));
        let p = p.unwrap();
        assert!((p.0 - 83.5).abs() < 1e-9 && (p.1 - 8.5).abs() < 1e-9);
        assert_eq!(app.pointer(&event(83, 3)).2, None);
        assert_eq!(app.pointer(&event(83, 3)).1, 0);
    }
}
