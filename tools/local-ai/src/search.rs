use super::{Command, Path, Result, TOOL, ensure, inference};
use rusqlite::{Connection, params};
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::DirBuilderExt;
use std::process::{Child, ChildStdout, Stdio};

const DIM: usize = 384;

// Keep one compiled model across all changed documents. One JSON request per line.
struct Encoder {
    child: Child,
    output: BufReader<ChildStdout>,
}

impl Encoder {
    fn new() -> Result<Self> {
        let mut child = inference()
            .arg("embed")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()?;
        let output = BufReader::new(child.stdout.take().unwrap());
        Ok(Self { child, output })
    }

    fn encode(&mut self, text: &str) -> Result<Vec<Vec<f32>>> {
        writeln!(
            self.child.stdin.as_mut().unwrap(),
            "{}",
            serde_json::to_string(text)?
        )?;
        let mut line = String::new();
        ensure!(
            self.output.read_line(&mut line)? > 0,
            "Embedding process stopped"
        );
        let chunks: Vec<Vec<f32>> = serde_json::from_str(&line)?;
        ensure!(
            !chunks.is_empty() && chunks.iter().all(|v| v.len() == DIM),
            "Invalid embeddings"
        );
        Ok(chunks)
    }
}

impl Drop for Encoder {
    fn drop(&mut self) {
        self.child.stdin.take();
        let _ = self.child.wait();
    }
}

fn database() -> Result<Connection> {
    let base = std::env::var_os("XDG_CACHE_HOME")
        .map(std::path::PathBuf::from)
        .unwrap_or_else(|| Path::new(&std::env::var_os("HOME").unwrap()).join(".cache"));
    let dir = base.join("local-ai");
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&dir)?;
    let db = Connection::open(dir.join("multilingual-minilm-v1.sqlite"))?;
    db.execute_batch(
        "CREATE TABLE IF NOT EXISTS docs(path TEXT PRIMARY KEY, digest TEXT, vectors BLOB);",
    )?;
    Ok(db)
}

pub fn index() -> Result<()> {
    let mut db = database()?;
    let tx = db.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
    tx.execute_batch("CREATE TEMP TABLE live(path TEXT PRIMARY KEY)")?;
    let mut source = Command::new("/usr/bin/python")
        .arg(Path::new(TOOL).join("localsearch.py"))
        .stdout(Stdio::piped())
        .spawn()?;
    let mut encoder = None;
    let mut changed = 0;
    for line in BufReader::new(source.stdout.take().unwrap()).lines() {
        let (path, digest, text): (String, String, String) = serde_json::from_str(&line?)?;
        tx.execute("INSERT OR IGNORE INTO live VALUES (?)", [&path])?;
        if tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM docs WHERE path=? AND digest=?)",
            params![path, digest],
            |row| row.get::<_, bool>(0),
        )? {
            continue;
        }
        if encoder.is_none() {
            encoder = Some(Encoder::new()?);
        }
        let vectors: Vec<u8> = encoder
            .as_mut()
            .unwrap()
            .encode(&text)?
            .into_iter()
            .flatten()
            .flat_map(f32::to_le_bytes)
            .collect();
        tx.execute(
            "INSERT OR REPLACE INTO docs VALUES (?, ?, ?)",
            params![path, digest, vectors],
        )?;
        changed += 1;
    }
    ensure!(
        source.wait()?.success(),
        "LocalSearch failed, keeping previous index"
    );
    let removed = tx.execute(
        "DELETE FROM docs WHERE path NOT IN (SELECT path FROM live)",
        [],
    )?;
    tx.commit()?;
    println!("{changed} updated, {removed} removed");
    Ok(())
}

// The model emits unit vectors. Use the best matching passage in each document.
fn score(query: &[f32], blob: &[u8]) -> f32 {
    blob.as_chunks::<{ DIM * 4 }>()
        .0
        .iter()
        .map(|row| {
            row.as_chunks::<4>()
                .0
                .iter()
                .zip(query)
                .map(|(bytes, q)| f32::from_le_bytes(*bytes) * q)
                .sum::<f32>()
        })
        .fold(-1.0, f32::max)
}

pub fn find(text: &str, json: bool) -> Result<()> {
    ensure!(!text.is_empty(), "Specify a search phrase");
    let db = database()?;
    let mut hits = Vec::new();
    if db.query_row("SELECT EXISTS(SELECT 1 FROM docs)", [], |r| {
        r.get::<_, bool>(0)
    })? {
        let q = Encoder::new()?.encode(text)?;
        let mut stmt = db.prepare("SELECT path, vectors FROM docs")?;
        let mut rows = stmt.query([])?;
        while let Some(row) = rows.next()? {
            let path: String = row.get(0)?;
            let similarity = score(&q[0], row.get_ref(1)?.as_blob()?);
            if similarity >= 0.25 && Path::new(&path).is_file() {
                hits.push((similarity, path));
            }
        }
        hits.sort_by(|a, b| b.0.total_cmp(&a.0));
        hits.truncate(20);
    }
    if json {
        println!("{}", serde_json::to_string(&hits)?);
    } else {
        for (score, path) in hits {
            println!("{score:.3}\t{path}");
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{DIM, score};
    #[test]
    fn best_passage_wins() {
        let mut q = [0.0; DIM];
        q[0] = 1.0;
        let mut blob = vec![0; DIM * 4];
        blob.extend(q.into_iter().flat_map(f32::to_le_bytes));
        assert_eq!(score(&q, &blob), 1.0);
    }
}
