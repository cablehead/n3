//! A text in passages short enough for one vector to stand for each: cut at
//! blank lines, then at lines and sentences where a paragraph is longer.

use crate::model::Model;

/// Tokens in a passage. A longer one blurs its subjects together.
const MOST: usize = 330;

/// The first line of a text is its title, which every passage of it starts
/// with, so a passage from the middle still says what it is about.
pub fn split(text: &str, model: &Model) -> Vec<String> {
    let (title, body) = text.split_once('\n').unwrap_or((text, ""));
    let mut out = Vec::new();
    let mut now = String::new();
    let mut length = 0;
    for piece in pieces(body, model) {
        let tokens = model.tokens(piece).len();
        if length > 0 && length + tokens > MOST {
            out.push(std::mem::take(&mut now));
            length = 0;
        }
        if length > 0 {
            now.push('\n');
        }
        now.push_str(piece);
        length += tokens;
    }
    out.push(now);
    out.iter().map(|p| format!("{title}\n{p}")).collect()
}

fn pieces<'a>(body: &'a str, model: &Model) -> Vec<&'a str> {
    let mut out = Vec::new();
    for paragraph in body.split("\n\n").filter(|p| !p.trim().is_empty()) {
        if model.tokens(paragraph).len() <= MOST {
            out.push(paragraph);
            continue;
        }
        for line in paragraph.lines().flat_map(|l| l.split_inclusive(". ")).filter(|l| !l.trim().is_empty()) {
            let tokens = model.tokens(line);
            for run in tokens.chunks(MOST) {
                out.push(&line[run[0].0..run[run.len() - 1].1]);
            }
        }
    }
    out
}
