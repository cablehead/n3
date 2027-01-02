//! The model that reads a text into a vector: a ModernBERT whose first token
//! stands for the whole text, such as DenseOn. Its weights are a byte each
//! (examples/convert.rs), which finds as well as four do (n3 #9438).

use anyhow::{anyhow, Result};
use candle_core::{Device, IndexOp, Module, Tensor, D};
use candle_nn::{ops::softmax_last_dim, rotary_emb::rope, LayerNorm};
use candle_transformers::quantized_nn::{layer_norm_no_bias, linear_no_bias, Embedding, Linear};
use candle_transformers::quantized_var_builder::VarBuilder;
use serde::Deserialize;
use std::path::Path;
use tokenizers::Tokenizer;

/// Tokens read of a text. A passage has fewer (passages.rs).
const LONGEST: usize = 512;
/// Added to a score so that nothing looks there. Not minus infinity: a row
/// with nothing to look at would then be no number at all.
const HIDE: f32 = -1e9;

#[derive(Deserialize)]
struct Config {
    global_attn_every_n_layers: usize,
    global_rope_theta: f64,
    hidden_size: usize,
    intermediate_size: usize,
    layer_norm_eps: f64,
    local_attention: usize,
    local_rope_theta: f64,
    num_attention_heads: usize,
    num_hidden_layers: usize,
    pad_token_id: u32,
    vocab_size: usize,
    // n3's own
    name: String,
    cutoff: f32,
    ask: String,
    text: String,
}

/// The cosine and sine that turn a token by its place.
struct Turn(Tensor, Tensor);

struct Layer {
    /// none in the first layer, whose input is normed already
    before: Option<LayerNorm>,
    asks: Linear,
    joined: Linear,
    between: LayerNorm,
    wider: Linear,
    narrower: Linear,
    /// looks at the whole text, where the others look only near each token
    far: bool,
}

pub struct Model {
    words: Embedding,
    first: LayerNorm,
    layers: Vec<Layer>,
    last: LayerNorm,
    near: Turn,
    far: Turn,
    tokens: Tokenizer,
    config: Config,
    on: Device,
}

impl Model {
    pub fn load(folder: &Path) -> Result<Self> {
        // a Mac's graphics chip where there is one, and the processor elsewhere
        let on = Device::new_metal(0).unwrap_or(Device::Cpu);
        let c: Config = serde_json::from_slice(&std::fs::read(folder.join("config.json"))?)?;
        let mut tokens = Tokenizer::from_file(folder.join("tokenizer.json")).map_err(|e| anyhow!("{e}"))?;
        tokens.with_padding(None);
        tokens.with_truncation(None).map_err(|e| anyhow!("{e}"))?;
        let weights = VarBuilder::from_gguf(folder.join("model.gguf"), &on)?;
        let norm = |w: VarBuilder| layer_norm_no_bias(c.hidden_size, c.layer_norm_eps, w);
        let layer = |i| -> candle_core::Result<Layer> {
            let w = weights.pp("layers").pp(i);
            let (attn, mlp) = (w.pp("attn"), w.pp("mlp"));
            Ok(Layer {
                before: if i == 0 { None } else { Some(norm(w.pp("attn_norm"))?) },
                asks: linear_no_bias(c.hidden_size, 3 * c.hidden_size, attn.pp("Wqkv"))?,
                joined: linear_no_bias(c.hidden_size, c.hidden_size, attn.pp("Wo"))?,
                between: norm(w.pp("mlp_norm"))?,
                wider: linear_no_bias(c.hidden_size, 2 * c.intermediate_size, mlp.pp("Wi"))?,
                narrower: linear_no_bias(c.intermediate_size, c.hidden_size, mlp.pp("Wo"))?,
                far: i % c.global_attn_every_n_layers == 0,
            })
        };
        let size = c.hidden_size / c.num_attention_heads;
        Ok(Self {
            words: Embedding::new(c.vocab_size, c.hidden_size, weights.pp("embeddings.tok_embeddings"))?,
            first: norm(weights.pp("embeddings.norm"))?,
            layers: (0..c.num_hidden_layers).map(layer).collect::<candle_core::Result<_>>()?,
            last: norm(weights.pp("final_norm"))?,
            near: Turn::new(size, c.local_rope_theta, &on)?,
            far: Turn::new(size, c.global_rope_theta, &on)?,
            tokens,
            config: c,
            on,
        })
    }

    pub fn name(&self) -> &str {
        &self.config.name
    }

    /// Numbers in a vector.
    pub fn size(&self) -> usize {
        self.config.hidden_size
    }

    /// Below this, a passage is on another subject.
    pub fn cutoff(&self) -> f32 {
        self.config.cutoff
    }

    /// Where each token of a text starts and ends, in bytes.
    pub fn tokens(&self, text: &str) -> Vec<(usize, usize)> {
        self.tokens.encode(text, false).map(|e| e.get_offsets().to_vec()).unwrap_or_default()
    }

    pub fn search(&self, q: &str) -> Result<Vec<f32>> {
        Ok(self.vectors(&[q.into()], &self.config.ask)?.remove(0))
    }

    pub fn read(&self, texts: &[String]) -> Result<Vec<Vec<f32>>> {
        self.vectors(texts, &self.config.text)
    }

    /// A vector of length 1 for each text, read after the words its authors
    /// put before a search or a text.
    fn vectors(&self, texts: &[String], before: &str) -> Result<Vec<Vec<f32>>> {
        let mut ids = Vec::new();
        for text in texts {
            let mut one = self.tokens.encode(format!("{before}{text}"), true).map_err(|e| anyhow!("{e}"))?.get_ids().to_vec();
            if one.len() > LONGEST {
                let end = one[one.len() - 1];
                one.truncate(LONGEST - 1);
                one.push(end);
            }
            ids.push(one);
        }
        let (many, wide) = (ids.len(), ids.iter().map(Vec::len).max().unwrap_or(0));
        let pad = self.config.pad_token_id;
        let padded: Vec<u32> = ids.iter().flat_map(|one| (0..wide).map(|i| one.get(i).copied().unwrap_or(pad))).collect();
        let past: Vec<f32> = ids.iter().flat_map(|one| (0..wide).map(|i| if i < one.len() { 0. } else { HIDE })).collect();
        let reach = self.config.local_attention / 2;
        let away: Vec<f32> = (0..wide).flat_map(|i| (0..wide).map(move |j| if i.abs_diff(j) > reach { HIDE } else { 0. })).collect();
        let padded = Tensor::from_vec(padded, (many, wide), &self.on)?;
        let past = Tensor::from_vec(past, (many, 1, 1, wide), &self.on)?;
        let away = past.broadcast_add(&Tensor::from_vec(away, (wide, wide), &self.on)?)?;

        let mut x = self.first.forward(&self.words.forward(&padded)?)?;
        for layer in &self.layers {
            let (turn, hide) = if layer.far { (&self.far, &past) } else { (&self.near, &away) };
            x = layer.forward(&x, turn, hide, self.config.num_attention_heads)?;
        }
        let first = self.last.forward(&x.i((.., 0))?)?;
        let length = first.sqr()?.sum_keepdim(1)?.sqrt()?;
        Ok(first.broadcast_div(&length)?.to_vec2()?)
    }
}

impl Turn {
    fn new(size: usize, theta: f64, on: &Device) -> candle_core::Result<Self> {
        let angles: Vec<f32> = (0..LONGEST)
            .flat_map(|place| (0..size / 2).map(move |i| (place as f64 / theta.powf(2. * i as f64 / size as f64)) as f32))
            .collect();
        let angles = Tensor::from_vec(angles, (LONGEST, size / 2), on)?;
        Ok(Self(angles.cos()?, angles.sin()?))
    }
}

impl Layer {
    fn forward(&self, x: &Tensor, turn: &Turn, hide: &Tensor, heads: usize) -> candle_core::Result<Tensor> {
        let (texts, wide, size) = x.dims3()?;
        let normed = self.before.as_ref().map_or(Ok(x.clone()), |norm| norm.forward(x))?;
        let asks = self.asks.forward(&normed)?.reshape((texts, wide, 3, heads, size / heads))?.permute((2, 0, 3, 1, 4))?;
        let query = rope(&asks.i(0)?.contiguous()?, &turn.0, &turn.1)?;
        let key = rope(&asks.i(1)?.contiguous()?, &turn.0, &turn.1)?;
        let scores = (query.matmul(&key.t()?.contiguous()?)? / ((size / heads) as f64).sqrt())?;
        let seen = softmax_last_dim(&scores.broadcast_add(hide)?)?.matmul(&asks.i(2)?.contiguous()?)?;
        let x = (x + self.joined.forward(&seen.transpose(1, 2)?.contiguous()?.reshape((texts, wide, size))?)?)?;
        let wider = self.wider.forward(&self.between.forward(&x)?)?.chunk(2, D::Minus1)?;
        &x + self.narrower.forward(&(wider[0].contiguous()?.gelu_erf()? * &wider[1])?)?
    }
}
