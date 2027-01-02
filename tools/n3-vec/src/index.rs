//! Which passages each thread and stack has, and every passage's vector. The
//! vectors are kept in a file by their passage's hash, so a restart reads
//! only the passages that changed.

use anyhow::{Context, Result};
use serde::Serialize;
use sha2::{Digest, Sha256};
use std::collections::{HashMap, HashSet};
use std::fs::{File, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};

const HASH: usize = 16;

type Hash = [u8; HASH];

pub struct Index {
    path: PathBuf,
    file: File,
    vectors: HashMap<Hash, Vec<f32>>,
    cols: HashMap<String, Vec<String>>,
}

#[derive(Serialize)]
pub struct Found {
    pub col: String,
    pub score: f32,
    pub text: String,
}

fn hash(passage: &str) -> Hash {
    Sha256::digest(passage.as_bytes())[..HASH].try_into().expect("a digest is longer than HASH")
}

impl Index {
    pub fn open(path: &Path, size: usize) -> Result<Self> {
        let length = HASH + size * 4;
        let mut vectors = HashMap::new();
        let saved = std::fs::read(path).unwrap_or_default();
        for record in saved.chunks_exact(length) {
            let (key, floats) = record.split_at(HASH);
            let vector = floats.chunks_exact(4).map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]])).collect();
            vectors.insert(key.try_into()?, vector);
        }
        let file = OpenOptions::new().create(true).append(true).open(path).with_context(|| path.display().to_string())?;
        // a record cut short by a stop would shift every one after it
        file.set_len((saved.len() / length * length) as u64)?;
        Ok(Self { path: path.into(), file, vectors, cols: HashMap::new() })
    }

    /// The passages with no vector yet, each once.
    pub fn lacks(&self, passages: &[String]) -> Vec<String> {
        let mut seen = HashSet::new();
        passages.iter().filter(|p| !self.vectors.contains_key(&hash(p)) && seen.insert(hash(p))).cloned().collect()
    }

    pub fn keep(&mut self, passages: &[String], vectors: &[Vec<f32>]) -> Result<()> {
        for (passage, vector) in passages.iter().zip(vectors) {
            let key = hash(passage);
            self.file.write_all(&record(&key, vector))?;
            self.vectors.insert(key, vector.clone());
        }
        Ok(())
    }

    pub fn set(&mut self, col: String, passages: Vec<String>) {
        if passages.is_empty() {
            self.cols.remove(&col);
        } else {
            self.cols.insert(col, passages);
        }
    }

    /// The whole board, in place of what was there. The file is written again
    /// without the vectors nothing uses any more.
    pub fn replace(&mut self, cols: HashMap<String, Vec<String>>) -> Result<()> {
        self.cols = cols;
        let used: HashSet<Hash> = self.cols.values().flatten().map(|p| hash(p)).collect();
        self.vectors.retain(|key, _| used.contains(key));
        let new = self.path.with_extension("new");
        let bytes: Vec<u8> = self.vectors.iter().flat_map(|(key, vector)| record(key, vector)).collect();
        std::fs::write(&new, bytes)?;
        std::fs::rename(&new, &self.path)?;
        self.file = OpenOptions::new().append(true).open(&self.path)?;
        Ok(())
    }

    /// The threads and stacks nearest a vector, each by its best passage.
    pub fn near(&self, asked: &[f32], cutoff: f32, most: usize) -> Vec<Found> {
        let mut found: Vec<Found> = self
            .cols
            .iter()
            .filter_map(|(col, passages)| {
                let scored = passages.iter().filter_map(|p| Some((self.score(p, asked)?, p)));
                let (score, passage) = scored.max_by(|a, b| a.0.total_cmp(&b.0))?;
                let text = passage.split_once('\n').map_or("", |(_, body)| body).to_string();
                (score >= cutoff).then(|| Found { col: col.clone(), score, text })
            })
            .collect();
        found.sort_by(|a, b| b.score.total_cmp(&a.score));
        found.truncate(most);
        found
    }

    fn score(&self, passage: &str, asked: &[f32]) -> Option<f32> {
        let vector = self.vectors.get(&hash(passage))?;
        Some(vector.iter().zip(asked).map(|(a, b)| a * b).sum())
    }
}

fn record(key: &Hash, vector: &[f32]) -> Vec<u8> {
    key.iter().copied().chain(vector.iter().flat_map(|f| f.to_le_bytes())).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn point(at: usize) -> Vec<f32> {
        (0..384).map(|i| if i == at { 1.0 } else { 0.0 }).collect()
    }

    #[test]
    fn a_restart_keeps_the_vectors_and_a_cut_record_is_dropped() {
        let path = std::env::temp_dir().join(format!("n3-vec-{}", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let texts = ["One\nfirst".to_string(), "Two\nsecond".to_string()];
        Index::open(&path, 384).unwrap().keep(&texts, &[point(0), point(1)]).unwrap();
        OpenOptions::new().append(true).open(&path).unwrap().write_all(b"cut").unwrap();

        let mut index = Index::open(&path, 384).unwrap();
        assert!(index.lacks(&texts).is_empty());
        index.replace(HashMap::from([("1".into(), vec![texts[0].clone()])])).unwrap();
        let found = index.near(&point(0), 0.5, 20);
        assert_eq!((found.len(), found[0].col.as_str(), found[0].text.as_str()), (1, "1", "first"));
        assert!(index.near(&point(1), 0.5, 20).is_empty());
        // what nothing uses is gone from the file too
        assert_eq!(Index::open(&path, 384).unwrap().lacks(&texts), [texts[1].clone()]);
        std::fs::remove_file(&path).unwrap();
    }
}
