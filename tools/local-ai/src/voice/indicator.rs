use serde_json::{Value, json};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant};

pub struct Indicator {
    socket: PathBuf,
    next_frame: Instant,
    next_mute_check: Instant,
    muted: bool,
    fallback: bool,
}

impl Indicator {
    pub fn new(dir: &Path) -> Self {
        Self {
            socket: dir.join("vigil.sock"),
            next_frame: Instant::now(),
            next_mute_check: Instant::now(),
            muted: false,
            fallback: false,
        }
    }

    fn send(&self, state: Value) -> Option<()> {
        let mut stream = UnixStream::connect(&self.socket).ok()?;
        let timeout = Some(Duration::from_millis(60));
        stream.set_write_timeout(timeout).ok()?;
        stream.set_read_timeout(timeout).ok()?;
        writeln!(stream, "{}", json!({"type": "dictation", "state": state})).ok()?;
        let mut reply = String::new();
        BufReader::new(stream).read_line(&mut reply).ok()?;
        let response: Value = serde_json::from_str(&reply).ok()?;
        (response["type"] == "accepted").then_some(())
    }

    pub fn frame(&mut self, recording: Option<(u64, u8)>) {
        let now = Instant::now();
        if now < self.next_frame {
            return;
        }
        self.next_frame = now + Duration::from_millis(90);
        let state = match recording {
            Some((seconds, level)) => {
                if now >= self.next_mute_check {
                    self.next_mute_check = now + Duration::from_millis(600);
                    self.muted = Command::new("wpctl")
                        .args(["get-volume", "@DEFAULT_AUDIO_SOURCE@"])
                        .env("LC_ALL", "C")
                        .output()
                        .is_ok_and(|out| String::from_utf8_lossy(&out.stdout).contains("[MUTED]"));
                }
                json!({"phase": "listening", "seconds": seconds, "level": level, "muted": self.muted})
            }
            None => json!({"phase": "transcribing"}),
        };
        if self.send(state).is_none() && !self.fallback {
            self.fallback = true;
            super::notify("Dictating · Super+D to finish · Super+Shift+D to cancel");
        }
    }

    pub fn transcribing(&mut self) {
        self.next_frame = Instant::now();
        self.frame(None);
    }
}

impl Drop for Indicator {
    fn drop(&mut self) {
        self.send(json!({"phase": "idle"}));
    }
}
