mod focus;
mod indicator;

use super::{Command, Result, ensure, inference};
use anyhow::{Context, bail};
use focus::Focus;
use indicator::Indicator;
use std::fs::File;
use std::io::{ErrorKind, Read, Write};
use std::net::Shutdown;
use std::os::unix::net::{UnixDatagram, UnixStream};
use std::path::PathBuf;
use std::process::Stdio;
use std::sync::atomic::{AtomicU8, Ordering};
use std::sync::{Arc, mpsc};
use std::time::{Duration, Instant, SystemTime};

const MAX_SAMPLES: usize = 29 * 16000;
const TICK: Duration = Duration::from_millis(40);

pub fn notify(message: &str) {
    let _ = Command::new("notify-send")
        .args(["-e", "-a", "Dictation", "-t", "2400", "Dictation", message])
        .status();
}

fn runtime() -> Result<PathBuf> {
    Ok(std::env::var_os("XDG_RUNTIME_DIR")
        .context("No desktop session")?
        .into())
}

pub fn cancel() -> Result<()> {
    let socket = UnixDatagram::unbound()?;
    socket.set_nonblocking(true)?;
    match socket.send_to(b"cancel", runtime()?.join("local-ai.sock")) {
        Ok(_) => Ok(()),
        Err(e) if matches!(e.kind(), ErrorKind::NotFound | ErrorKind::ConnectionRefused) => Ok(()),
        Err(e) => Err(e.into()),
    }
}

fn single_line(text: &str) -> String {
    text.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .replace(char::is_control, "")
        .trim()
        .to_owned()
}

struct Session {
    socket: UnixDatagram,
    path: PathBuf,
    focus: Focus,
    start: Instant,
    wall: SystemTime,
}

impl Drop for Session {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.path);
    }
}

#[derive(PartialEq)]
enum Action {
    Continue,
    Stop,
    Cancel,
}

impl Session {
    fn poll(&mut self, final_check: bool) -> Result<Action> {
        self.focus.check(final_check)?;
        // Monotonic time pauses during suspend. Never deliver pre-sleep speech.
        if self.wall.elapsed().map_or(true, |elapsed| {
            elapsed > self.start.elapsed() + Duration::from_secs(1)
        }) {
            return Ok(Action::Cancel);
        }
        if final_check {
            self.socket.set_nonblocking(true)?;
        }
        let mut buf = [0; 16];
        loop {
            match self.socket.recv(&mut buf) {
                Ok(n) if &buf[..n] == b"cancel" => return Ok(Action::Cancel),
                Ok(n) if !final_check && &buf[..n] == b"stop" => return Ok(Action::Stop),
                Ok(_) => continue,
                Err(err) if matches!(err.kind(), ErrorKind::TimedOut | ErrorKind::WouldBlock) => {
                    return Ok(Action::Continue);
                }
                Err(err) => return Err(err.into()),
            }
        }
    }

    fn record(&mut self, indicator: &mut Indicator) -> Result<Option<Vec<u8>>> {
        let mut recorder = Command::new("pw-record")
            .args([
                "--raw",
                "--format=s16",
                "--rate=16000",
                "--channels=1",
                &format!("--sample-count={MAX_SAMPLES}"),
                "-",
            ])
            .stdout(Stdio::piped())
            .spawn()?;
        let audio = recorder.stdout.take().unwrap();
        let meter = Arc::new(AtomicU8::new(0));
        let level = meter.clone();
        let reader = std::thread::spawn(move || capture(audio, &level));
        let mut peak = 0u8;
        let action = loop {
            let elapsed = self.start.elapsed();
            peak = peak.saturating_sub(6).max(meter.swap(0, Ordering::Relaxed));
            indicator.frame(Some((elapsed.as_secs(), peak)));
            match self.poll(false) {
                Ok(Action::Continue) => (),
                other => break other,
            }
            if elapsed >= Duration::from_secs(30) || recorder.try_wait()?.is_some() {
                break Ok(Action::Continue);
            }
        };
        let _ = recorder.kill();
        let status = recorder.wait()?;
        let samples = reader.join().unwrap()?;
        match action? {
            Action::Cancel => return Ok(None),
            Action::Continue => ensure!(status.success(), "PipeWire recording failed"),
            Action::Stop => (),
        }
        ensure!(
            samples.len() >= 8000,
            "No audio. Check your microphone or speak longer"
        );
        Ok(Some(samples))
    }
}

fn capture(mut audio: impl Read, meter: &AtomicU8) -> std::io::Result<Vec<u8>> {
    let mut samples = Vec::new();
    let mut buf = [0; 2048];
    loop {
        let n = audio.read(&mut buf)?;
        if n == 0 {
            break;
        }
        let from = samples.len() & !1;
        samples.extend_from_slice(&buf[..n]);
        let peak = samples[from..]
            .as_chunks::<2>()
            .0
            .iter()
            .map(|pair| i16::from_le_bytes(*pair).unsigned_abs())
            .max()
            .unwrap_or(0);
        // Map -60 to 0 dBFS onto the displayed meter.
        let level = ((f32::from(peak).max(1.0) / 32768.0).log10() / 3.0 + 1.0) * 100.0;
        meter.fetch_max(level as u8, Ordering::Relaxed);
    }
    samples.truncate(samples.len() & !1);
    Ok(samples)
}

fn transcribe(worker: Option<UnixStream>, samples: Vec<u8>) -> Result<String> {
    if let Some(mut stream) = worker {
        stream.set_write_timeout(Some(Duration::from_secs(30)))?;
        stream.set_read_timeout(Some(Duration::from_secs(30)))?;
        stream.write_all(&samples)?;
        stream.shutdown(Shutdown::Write)?;
        let mut response = String::new();
        stream.read_to_string(&mut response)?;
        ensure!(response.ends_with('\n'), "No response from Whisper");
        return Ok(response);
    }
    // A standalone checkout can still dictate without the systemd socket.
    let mut child = inference()
        .arg("dictate")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()?;
    child.stdin.take().unwrap().write_all(&samples)?;
    let output = child.wait_with_output()?;
    ensure!(output.status.success(), "Whisper failed");
    Ok(String::from_utf8(output.stdout)?)
}

pub fn toggle() -> Result<()> {
    let dir = runtime()?;
    let path = dir.join("local-ai.sock");
    let lock = File::create(dir.join("local-ai.lock"))?;
    if let Err(err) = lock.try_lock() {
        if matches!(err, std::fs::TryLockError::WouldBlock) {
            UnixDatagram::unbound()?.send_to(b"stop", &path)?;
            return Ok(());
        }
        return Err(err.into());
    }
    let _ = std::fs::remove_file(&path);
    let socket = UnixDatagram::bind(&path)?;
    socket.set_read_timeout(Some(TICK))?;
    let mut session = Session {
        socket,
        path,
        focus: Focus::watch(&dir)?,
        start: Instant::now(),
        wall: SystemTime::now(),
    };
    let mut indicator = Indicator::new(&dir);
    let worker = UnixStream::connect(dir.join("local-ai-whisper.sock")).ok();
    let Some(samples) = session.record(&mut indicator)? else {
        return Ok(());
    };
    indicator.transcribing();
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let _ = tx.send(transcribe(worker, samples));
    });
    let started = Instant::now();
    let text = loop {
        match rx.try_recv() {
            Ok(result) => break single_line(&result?),
            Err(mpsc::TryRecvError::Disconnected) => bail!("Whisper stopped"),
            Err(mpsc::TryRecvError::Empty) => (),
        }
        ensure!(
            started.elapsed() < Duration::from_secs(45),
            "Whisper timed out"
        );
        indicator.frame(None);
        if session.poll(false)? == Action::Cancel {
            return Ok(());
        }
    };
    if session.poll(true)? == Action::Cancel {
        return Ok(());
    }
    if text.is_empty() {
        notify("No speech detected");
        return Ok(());
    }
    let mut writer = Command::new("wtype")
        .arg("-")
        .stdin(Stdio::piped())
        .spawn()?;
    writer.stdin.take().unwrap().write_all(text.as_bytes())?;
    ensure!(
        writer.wait()?.success(),
        "Could not type into the focused window"
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn dictation_never_sends_enter_or_tab() {
        assert_eq!(
            single_line("  Grüße\n--hello\tworld!\r\x1b"),
            "Grüße --hello world!"
        );
    }
    #[test]
    fn microphone_meter_is_bounded() {
        for (pair, expected) in [(0_i16, 0), (i16::MIN, 100), (3277, 66)] {
            let meter = AtomicU8::new(0);
            let input = pair.to_le_bytes();
            assert_eq!(capture(input.as_slice(), &meter).unwrap(), input);
            assert_eq!(meter.load(Ordering::Relaxed), expected);
        }
    }
}
