//! n3-vec <model folder> <socket> <vectors file>
//!
//! The file's extension becomes the model's name, as another model's vectors
//! say nothing to this one.
//!
//! Keeps a vector for each passage of the board's text, and answers which
//! threads and stacks mean most nearly what a search says.
//!
//! stdin takes a line for each change: {"cols": {"<id>": ["text", ...]}}
//! gives those threads and stacks these texts in place of what they had, and
//! an empty list takes one out. With "all": true, the line is the whole board.
//! It ends when stdin does.
//!
//! GET /find?q=<words> on the socket answers [{"col", "score", "text"}], best
//! first. A col is left out when nothing in it scores the model's cutoff.

#[cfg(target_os = "macos")]
extern crate accelerate_src;

mod index;
mod model;
mod passages;

use anyhow::{Context, Result};
use index::Index;
use model::Model;
use serde::Deserialize;
use std::collections::HashMap;
use std::io::BufRead;
use std::path::PathBuf;
use std::sync::{Arc, RwLock};

const MOST: usize = 20;

#[derive(Deserialize)]
struct Change {
    #[serde(default)]
    all: bool,
    cols: HashMap<String, Vec<String>>,
}

fn main() -> Result<()> {
    // half the cores at most: the board and everything else on the host need the rest
    if std::env::var_os("RAYON_NUM_THREADS").is_none() {
        let cores = std::thread::available_parallelism().map_or(1, usize::from);
        std::env::set_var("RAYON_NUM_THREADS", (cores / 2).clamp(1, 4).to_string());
    }
    let mut args = std::env::args().skip(1).map(PathBuf::from);
    let (Some(folder), Some(socket), Some(file)) = (args.next(), args.next(), args.next()) else {
        anyhow::bail!("n3-vec <model folder> <socket> <vectors file>");
    };
    let model = Arc::new(Model::load(&folder).with_context(|| format!("loading the model in {}", folder.display()))?);
    let index = Arc::new(RwLock::new(Index::open(&file.with_extension(model.name()), model.size())?));

    let _ = std::fs::remove_file(&socket);
    let server = tiny_http::Server::http_unix(&socket).map_err(|e| anyhow::anyhow!("listening on {}: {e}", socket.display()))?;
    std::thread::spawn({
        let (model, index) = (model.clone(), index.clone());
        move || {
            for request in server.incoming_requests() {
                let (status, body) = match answer(request.url(), &model, &index) {
                    Ok(found) => (200, found),
                    Err(e) => (400, e.to_string()),
                };
                let _ = request.respond(tiny_http::Response::from_string(body).with_status_code(status));
            }
        }
    });

    for line in std::io::stdin().lock().lines() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }
        let change: Change = serde_json::from_str(&line).context("a line on stdin")?;
        take(change, &model, &index)?;
    }
    Ok(())
}

/// Reads the vectors a change lacks before it holds the index, so a search
/// never waits for the model to read a long document.
fn take(change: Change, model: &Model, index: &RwLock<Index>) -> Result<()> {
    let mut cols = HashMap::new();
    for (col, texts) in change.cols {
        let passages: Vec<String> = texts.iter().flat_map(|t| passages::split(t, model)).collect();
        let mut lacks = index.read().unwrap().lacks(&passages);
        // texts read together are padded to the longest of them
        lacks.sort_by_key(String::len);
        for some in lacks.chunks(16) {
            let vectors = model.read(some)?;
            index.write().unwrap().keep(some, &vectors)?;
        }
        if change.all {
            cols.insert(col, passages);
        } else {
            index.write().unwrap().set(col, passages);
        }
    }
    if change.all {
        index.write().unwrap().replace(cols)?;
    }
    Ok(())
}

fn answer(url: &str, model: &Model, index: &RwLock<Index>) -> Result<String> {
    let q = url.strip_prefix("/find?q=").context("GET /find?q=<words>")?;
    let q = unescape(q);
    if q.trim().is_empty() {
        return Ok("[]".into());
    }
    let asked = model.search(&q)?;
    Ok(serde_json::to_string(&index.read().unwrap().near(&asked, model.cutoff(), MOST))?)
}

/// A query's text, from the form a URL carries it in.
fn unescape(s: &str) -> String {
    let mut out = Vec::new();
    let mut bytes = s.split('&').next().unwrap_or("").bytes();
    while let Some(b) = bytes.next() {
        match b {
            b'+' => out.push(b' '),
            b'%' => {
                let hex: Vec<u8> = bytes.by_ref().take(2).collect();
                let hex = std::str::from_utf8(&hex).ok().and_then(|h| u8::from_str_radix(h, 16).ok());
                out.extend(hex);
            }
            b => out.push(b),
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

#[cfg(test)]
mod tests {
    #[test]
    fn a_query_is_read_from_its_url() {
        assert_eq!(super::unescape("caf%C3%A9+au%20lait&n=2"), "café au lait");
    }
}
