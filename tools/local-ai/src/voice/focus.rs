use anyhow::{Result, bail, ensure};
use serde_json::Value;
use std::io::{BufRead, BufReader, ErrorKind, Write};
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::process::Command;

pub struct Focus {
    niri: bool,
    window: String,
    events: Option<BufReader<UnixStream>>,
    line: Vec<u8>,
}

fn current(niri: bool) -> Result<String> {
    let (program, args, key) = if niri {
        ("niri", &["msg", "-j", "focused-window"][..], "id")
    } else {
        let lock = Command::new("hyprctl").args(["-j", "locked"]).output()?;
        let state: Value = serde_json::from_slice(&lock.stdout)?;
        ensure!(
            lock.status.success() && state["locked"] == false,
            "Session locked"
        );
        ("hyprctl", &["-j", "activewindow"][..], "address")
    };
    let output = Command::new(program).args(args).output()?;
    let value: Value = serde_json::from_slice(&output.stdout)?;
    ensure!(
        output.status.success() && !value[key].is_null(),
        "Focus an input window first"
    );
    let id = if niri {
        value[key].to_string()
    } else {
        value[key]
            .as_str()
            .unwrap_or_default()
            .trim_start_matches("0x")
            .to_owned()
    };
    ensure!(!id.is_empty() && id != "0", "Focus an input window first");
    Ok(id)
}

fn changed(niri: bool, window: &str, line: &[u8]) -> Result<bool> {
    if niri {
        let msg: Value = serde_json::from_slice(line)?;
        let expected = window.parse::<u64>()?;
        if let Some(event) = msg.get("WindowFocusChanged") {
            return Ok(event["id"].as_u64() != Some(expected));
        }
        if let Some(event) = msg.get("WindowClosed") {
            return Ok(event["id"].as_u64() == Some(expected));
        }
        if let Some(event) = msg.get("WindowOpenedOrChanged") {
            let w = &event["window"];
            return Ok((w["id"].as_u64() == Some(expected)) != (w["is_focused"] == true));
        }
        if let Some(event) = msg.get("WindowsChanged") {
            return Ok(!event["windows"].as_array().is_some_and(|windows| {
                windows
                    .iter()
                    .any(|w| w["is_focused"] == true && w["id"].as_u64() == Some(expected))
            }));
        }
        return Ok(msg.get("Err").is_some());
    }
    let line = String::from_utf8_lossy(line);
    Ok(line
        .strip_prefix("activewindowv2>>")
        .is_some_and(|id| id.trim().trim_start_matches("0x") != window)
        || line.starts_with("lockscreen>>1"))
}

impl Focus {
    pub fn watch(runtime: &Path) -> Result<Self> {
        // Subscribe first so a window switch followed by a switch back is observable.
        let niri_socket = std::env::var_os("NIRI_SOCKET").filter(|s| !s.is_empty());
        let niri = niri_socket.is_some();
        let stream = if let Some(path) = niri_socket {
            let mut socket = UnixStream::connect(path)?;
            socket.write_all(b"\"EventStream\"\n")?;
            Some(socket)
        } else if let Some(sig) =
            std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").filter(|s| !s.is_empty())
        {
            Some(UnixStream::connect(
                runtime.join("hypr").join(sig).join(".socket2.sock"),
            )?)
        } else {
            None
        };
        if let Some(socket) = &stream {
            socket.set_nonblocking(true)?;
        }
        Ok(Self {
            niri,
            window: current(niri)?,
            events: stream.map(BufReader::new),
            line: Vec::new(),
        })
    }

    pub fn check(&mut self, before_delivery: bool) -> Result<()> {
        if before_delivery || self.events.is_none() {
            ensure!(
                current(self.niri)? == self.window,
                "Window changed. Discarded dictation"
            );
        }
        if let Some(reader) = self.events.as_mut() {
            loop {
                match reader.read_until(b'\n', &mut self.line) {
                    Ok(0) => bail!("Desktop session ended"),
                    Ok(_) => {
                        ensure!(
                            !changed(self.niri, &self.window, &self.line)?,
                            "Window changed. Discarded dictation"
                        );
                        self.line.clear();
                    }
                    Err(e) if e.kind() == ErrorKind::WouldBlock => break,
                    Err(e) => return Err(e.into()),
                }
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn focus_and_lock_events() {
        assert!(!changed(false, "abc", b"activewindowv2>>0xabc\n").unwrap());
        assert!(changed(false, "abc", b"activewindowv2>>\n").unwrap());
        assert!(changed(false, "abc", b"lockscreen>>1\n").unwrap());
        assert!(!changed(true, "12", br#"{"WindowFocusChanged":{"id":12}}"#).unwrap());
        assert!(changed(true, "12", br#"{"WindowFocusChanged":{"id":null}}"#).unwrap());
    }
}
