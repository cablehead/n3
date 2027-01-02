//! convert <folder>: writes model.gguf beside a ModernBERT's
//! model.safetensors, with a byte for each weight in place of four. The norms,
//! which are few, stay as they were.

use anyhow::{Context, Result};
use candle_core::quantized::{gguf_file, GgmlDType, QTensor};
use candle_core::{DType, Device};
use std::path::PathBuf;

fn main() -> Result<()> {
    let folder = PathBuf::from(std::env::args().nth(1).context("convert <folder>")?);
    let mut tensors = Vec::new();
    for (name, t) in candle_core::safetensors::load(folder.join("model.safetensors"), &Device::Cpu)? {
        let kind = if t.rank() == 2 { GgmlDType::Q8_0 } else { GgmlDType::F32 };
        tensors.push((name.trim_start_matches("model.").to_string(), QTensor::quantize(&t.to_dtype(DType::F32)?, kind)?));
    }
    tensors.sort_by(|a, b| a.0.cmp(&b.0));
    let tensors: Vec<_> = tensors.iter().map(|(name, t)| (name.as_str(), t)).collect();
    let mut file = std::io::BufWriter::new(std::fs::File::create(folder.join("model.gguf"))?);
    Ok(gguf_file::write(&mut file, &[], &tensors)?)
}
