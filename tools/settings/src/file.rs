//! Generated override files. An empty one is removed rather than kept.
use anyhow::{Context, Result};
use std::{
    io::{ErrorKind, Write},
    path::Path,
    process::Command,
};

/// A helper shared with the rest of the desktop.
pub fn script(name: &str) -> Command {
    Command::new(gtk::glib::home_dir().join(".dotfiles/scripts").join(name))
}

/// A missing file reads as empty.
pub fn read(path: &Path) -> Result<String> {
    match std::fs::read_to_string(path) {
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(String::new()),
        other => other.with_context(|| format!("could not read {}", path.display())),
    }
}

pub fn write(path: &Path, text: &str) -> Result<()> {
    if text.is_empty() {
        return match std::fs::remove_file(path) {
            Err(error) if error.kind() != ErrorKind::NotFound => Err(error.into()),
            _ => Ok(()),
        };
    }
    let directory = path.parent().context("invalid settings path")?;
    // Hyprland watches its file, so it must never see a partial write.
    let mut file = tempfile::NamedTempFile::new_in(directory)?;
    file.write_all(text.as_bytes())?;
    file.persist(path)
        .with_context(|| format!("could not write {}", path.display()))?;
    Ok(())
}
