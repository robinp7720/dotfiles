mod voice;

use anyhow::{Result, ensure};
use clap::{Parser, Subcommand};
use std::path::Path;
use std::process::Command;

#[derive(Parser)]
#[command(about = "Offline OpenVINO tools. LOCAL_AI_DEVICE=auto|NPU|GPU|CPU")]
struct Cli {
    #[command(subcommand)]
    action: Action,
}

#[derive(Subcommand)]
enum Action {
    /// Start dictation, or stop and type into the same window
    Dictate,
    /// Discard pending speech or transcription
    Cancel,
    /// Transcribe a recording to stdout
    Transcribe { file: String },
    /// Find documents by meaning
    Search {
        #[arg(long)]
        json: bool,
        query: String,
    },
    /// Ask the local model a question
    Chat { prompt: String },
    /// Serve a local OpenAI-compatible chat endpoint
    Serve {
        #[arg(long, default_value_t = 8765)]
        port: u16,
    },
    /// Compare warm inference on each available processor
    Benchmark {
        #[arg(long, default_value_t = 10)]
        seconds: u32,
    },
}

const TOOL: &str = env!("CARGO_MANIFEST_DIR");

fn inference() -> Command {
    let dir = Path::new(TOOL);
    let mut cmd = Command::new(dir.join(".venv/bin/python"));
    cmd.arg(dir.join("inference.py")).env("HF_HUB_OFFLINE", "1");
    cmd
}

fn main() -> Result<()> {
    let args = match Cli::parse().action {
        Action::Cancel => return voice::cancel(),
        Action::Dictate => {
            let result = voice::toggle();
            if let Err(err) = &result {
                voice::notify(&format!("Dictation failed. {err}"));
            }
            return result;
        }
        Action::Search { query, json } => {
            let format = if json { "--json" } else { "--detailed" };
            return Err(Command::new("localsearch")
                .args(["search", "--semantic", format, "--", &query])
                .exec()
                .into());
        }
        Action::Chat { prompt } => ["chat", &prompt].map(str::to_owned),
        Action::Transcribe { file } => ["transcribe".into(), file],
        Action::Serve { port } => ["serve".into(), port.to_string()],
        Action::Benchmark { seconds } => ["benchmark".into(), seconds.to_string()],
    };
    use std::os::unix::process::CommandExt;
    Err(inference().args(args).exec().into())
}
