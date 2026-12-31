//! The model that reads a text into a vector: bge-base-en-v1.5, a BERT whose
//! first token stands for the whole text.

use anyhow::{anyhow, Result};
use candle_core::{DType, Device, IndexOp, Tensor};
use candle_nn::VarBuilder;
use candle_transformers::models::bert::{BertModel, Config};
use std::path::Path;
use tokenizers::Tokenizer;

/// The most tokens the model reads at once.
const LONGEST: usize = 512;
/// What the model's authors put before a search, and not before a text.
const ASK: &str = "Represent this sentence for searching relevant passages: ";

pub struct Model {
    bert: BertModel,
    tokens: Tokenizer,
}

impl Model {
    pub fn load(folder: &Path) -> Result<Self> {
        let config: Config = serde_json::from_slice(&std::fs::read(folder.join("config.json"))?)?;
        let mut tokens = Tokenizer::from_file(folder.join("tokenizer.json")).map_err(|e| anyhow!("{e}"))?;
        tokens.with_padding(None);
        tokens.with_truncation(None).map_err(|e| anyhow!("{e}"))?;
        // Safe while nothing writes to the model's file, and nothing does.
        let weights = unsafe {
            VarBuilder::from_mmaped_safetensors(&[folder.join("model.safetensors")], DType::F32, &Device::Cpu)?
        };
        Ok(Self { bert: BertModel::load(weights, &config)?, tokens })
    }

    /// Where each token of a text starts and ends, in bytes.
    pub fn tokens(&self, text: &str) -> Vec<(usize, usize)> {
        self.tokens.encode(text, false).map(|e| e.get_offsets().to_vec()).unwrap_or_default()
    }

    pub fn search(&self, q: &str) -> Result<Vec<f32>> {
        Ok(self.read(&[format!("{ASK}{q}")])?.remove(0))
    }

    /// A vector of length 1 for each text.
    pub fn read(&self, texts: &[String]) -> Result<Vec<Vec<f32>>> {
        let mut ids = Vec::new();
        for text in texts {
            let mut one = self.tokens.encode(text.as_str(), true).map_err(|e| anyhow!("{e}"))?.get_ids().to_vec();
            if one.len() > LONGEST {
                let end = one[one.len() - 1];
                one.truncate(LONGEST - 1);
                one.push(end);
            }
            ids.push(one);
        }
        let wide = ids.iter().map(Vec::len).max().unwrap_or(0);
        let mask: Vec<u32> = ids.iter().flat_map(|one| (0..wide).map(|i| u32::from(i < one.len()))).collect();
        let padded: Vec<u32> = ids.iter().flat_map(|one| (0..wide).map(|i| one.get(i).copied().unwrap_or(0))).collect();
        let shape = (ids.len(), wide);
        let padded = Tensor::from_vec(padded, shape, &Device::Cpu)?;
        let mask = Tensor::from_vec(mask, shape, &Device::Cpu)?;
        let first = self.bert.forward(&padded, &padded.zeros_like()?, Some(&mask))?.i((.., 0))?;
        let length = first.sqr()?.sum_keepdim(1)?.sqrt()?;
        Ok(first.broadcast_div(&length)?.to_vec2()?)
    }
}
