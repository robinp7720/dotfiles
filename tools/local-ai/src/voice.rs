use super::{Command, Path, Result, ensure, inference};
use anyhow::{Context, bail};
use std::fs::File;
use std::io::{ErrorKind, Write};
use std::os::unix::net::UnixDatagram;
use std::process::Stdio;
use std::time::{Duration, Instant};

pub fn notify(message: &str) {
    notification(message, 2400, 0);
}

fn notification(message: &str, duration: u32, replace: u32) -> u32 {
    Command::new("notify-send")
        .args([
            "-e",
            "-p",
            "-a",
            "Dictation",
            "-r",
            &replace.to_string(),
            "-t",
            &duration.to_string(),
            "Dictation",
            message,
        ])
        .output()
        .ok()
        .and_then(|output| String::from_utf8_lossy(&output.stdout).trim().parse().ok())
        .unwrap_or_default()
}

fn window() -> Result<String> {
    let (program, args, key) = if std::env::var("NIRI_SOCKET").is_ok_and(|s| !s.is_empty()) {
        ("niri", &["msg", "-j", "focused-window"][..], "id")
    } else {
        let lock = Command::new("hyprctl").args(["-j", "locked"]).output()?;
        let state: serde_json::Value = serde_json::from_slice(&lock.stdout)?;
        ensure!(state["locked"] == false, "Session locked");
        ("hyprctl", &["-j", "activewindow"][..], "address")
    };
    let output = Command::new(program).args(args).output()?;
    let value: serde_json::Value = serde_json::from_slice(&output.stdout)?;
    ensure!(
        output.status.success() && !value[key].is_null(),
        "Focus an input window first"
    );
    Ok(value[key].to_string())
}

fn single_line(text: &str) -> String {
    text.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .replace(char::is_control, "")
        .trim()
        .to_owned()
}

pub fn toggle() -> Result<()> {
    let runtime = std::env::var_os("XDG_RUNTIME_DIR").context("No desktop session")?;
    let dir = Path::new(&runtime);
    let path = dir.join("local-ai.sock");
    let lock = File::create(dir.join("local-ai.lock"))?;
    if let Err(err) = lock.try_lock() {
        if matches!(err, std::fs::TryLockError::WouldBlock) {
            if UnixDatagram::unbound()?.send_to(b"stop", &path).is_err() {
                notify("Transcription in progress");
            }
            return Ok(());
        }
        return Err(err.into());
    }
    let focus = window()?;
    let _ = std::fs::remove_file(&path);
    let socket = UnixDatagram::bind(&path)?;
    socket.set_read_timeout(Some(Duration::from_millis(100)))?;

    // Keep microphone samples off disk, and cap capture even if the controller dies.
    let mut recorder = Command::new("pw-record")
        .args([
            "--raw",
            "--format=s16",
            "--rate=16000",
            "--channels=1",
            "--sample-count=464000",
            "-",
        ])
        .stdout(Stdio::piped())
        .spawn()?;
    let mut audio = recorder.stdout.take().unwrap();
    let reader = std::thread::spawn(move || {
        use std::io::Read;
        let mut data = Vec::new();
        audio.read_to_end(&mut data).map(|_| data)
    });
    let start = Instant::now();
    let id = notification("Listening · Super+D to finish · 29 s maximum", 29000, 0);
    let mut stopped = false;
    while start.elapsed() < Duration::from_secs(30) {
        match socket.recv(&mut [0; 8]) {
            Ok(_) => {
                stopped = true;
                break;
            }
            Err(err) if matches!(err.kind(), ErrorKind::TimedOut | ErrorKind::WouldBlock) => {}
            Err(err) => return Err(err.into()),
        }
        if recorder.try_wait()?.is_some() {
            break;
        }
    }
    drop(socket);
    let _ = std::fs::remove_file(path);
    let _ = recorder.kill();
    let status = recorder.wait()?;
    let samples = reader.join().unwrap()?;
    notification("Recording stopped", 800, id);
    ensure!(stopped || status.success(), "PipeWire recording failed");
    if samples.len() < 8000 {
        bail!("No audio. Check your microphone or speak longer");
    }
    let mut child = inference()
        .arg("dictate")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()?;
    child.stdin.take().unwrap().write_all(&samples)?;
    let output = child.wait_with_output()?;
    ensure!(output.status.success(), "Whisper failed");
    let text = single_line(&String::from_utf8(output.stdout)?);
    if text.is_empty() {
        notify("No speech detected");
        return Ok(());
    }
    ensure!(focus == window()?, "Window changed. Discarded transcript");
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
    #[test]
    fn dictation_never_sends_enter_or_tab() {
        assert_eq!(
            super::single_line("  Grüße\n--hello\tworld!\r\x1b"),
            "Grüße --hello world!"
        );
    }
}
