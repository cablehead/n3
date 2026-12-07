//! One Mermaid diagram to SVG, for n2's cards and pages: the diagram's text
//! on stdin, the SVG on stdout. The first argument, if any, is the diagram's
//! id: its markers and styles are named by it, so several diagrams on one
//! page do not take each other's. A diagram that cannot be drawn exits 1 with
//! what is wrong on stderr, which n2 shows in place of the picture, inside
//! the card it belongs to.
//!
//! Labels are wrapped and their nodes sized by Arial's own advance widths.
//! merman's default guesses a width per kind of letter, narrower than Arial
//! (0.43 em for most lowercase letters, where Arial's are 0.5 to 0.556), so
//! a long label it fit in four lines took five in the browser and ran out of
//! its node (n2 #2146). The
//! diagram names "Recursive Variable" first, which no n2 page loads, so
//! browsers draw it in Arial (or Liberation Sans, with the same widths).
use merman::svg::{
    DeterministicTextMeasurer, MeasurementProfileId, SvgEnvironment, TextMeasurementPolicy,
    TextMeasurementProfile, TextMeasurementProfileIdentity, TextStyle,
};
use merman::{OperationControl, RenderOutput, RenderRequest, Renderer, SvgRequest};
use std::io::{self, Read, Write};
use std::process::ExitCode;

fn main() -> ExitCode {
    let mut text = String::new();
    if let Err(e) = io::stdin().read_to_string(&mut text) {
        eprintln!("could not read the diagram: {e}");
        return ExitCode::FAILURE;
    }
    let mut svg_request = SvgRequest::default();
    svg_request.options.diagram_id = std::env::args().nth(1);
    svg_request.environment = SvgEnvironment::deterministic().with_text_measurement_policy(arial_widths());
    let request = RenderRequest::svg(&text, OperationControl::new(), svg_request);
    match Renderer::new().render(request) {
        Ok(RenderOutput::Svg(Some(svg))) => {
            let svg = treemap_sections(&thin_crowded_labels(&bars_from_zero_side_by_side(&widen_labels(svg.svg()), &text)));
            if io::stdout().write_all(svg.as_bytes()).is_err() {
                return ExitCode::FAILURE;
            }
            ExitCode::SUCCESS
        }
        Ok(_) => {
            eprintln!("not a diagram n3 can draw: flowcharts, sequence diagrams, pie charts, bar charts (xychart-beta), Gantt charts and treemaps (treemap-beta) only");
            ExitCode::FAILURE
        }
        Err(e) => {
            eprintln!("{e}");
            ExitCode::FAILURE
        }
    }
}

/// A word longer than a label's wrap width (a path, a long event name) makes
/// merman size the node to the word, but the label's div keeps the wrap
/// width as its `width` and `max-width`. The browser then breaks the word
/// inside that narrower div, which adds a line the node has no room for, and
/// the text runs out of the box (n2 #3585). Give each such div its node's
/// width, so the word fits on the line merman measured.
fn widen_labels(svg: &str) -> String {
    const OPEN: &str = "<foreignObject width=\"";
    let mut out = String::with_capacity(svg.len());
    let mut rest = svg;
    while let Some(at) = rest.find(OPEN) {
        let start = at + OPEN.len();
        out.push_str(&rest[..start]);
        rest = &rest[start..];
        let Some(quote) = rest.find('"') else { break };
        let Ok(width) = rest[..quote].parse::<f64>() else { continue };
        // The label's div is the next tag after the foreignObject opens.
        let Some(div) = rest.find("<div ") else { continue };
        let Some(div_end) = rest[div..].find('>').map(|e| div + e) else { continue };
        out.push_str(&rest[..div]);
        out.push_str(&widen_div(&rest[div..div_end], width));
        rest = &rest[div_end..];
    }
    out.push_str(rest);
    out
}

/// merman draws every bar of a bar chart up from the foot of its y axis, and
/// each series' bars over the last one's, at the same place. So a chart with
/// an axis below zero showed a loss of 1 as a bar taller than a loss of 5,
/// and a second series hid the first (n2 #7403). Here each bar stands on
/// zero, up for a value above it and down for one below, and the series of
/// one chart share each slot side by side, in the order they are written.
fn bars_from_zero_side_by_side(svg: &str, text: &str) -> String {
    if !svg.contains("aria-roledescription=\"xychart\"") || text.contains("horizontal") {
        return svg.to_string();
    }
    let series: Vec<Vec<f64>> = text
        .lines()
        .map(str::trim)
        .filter(|l| l.starts_with("bar ") || l.starts_with("bar["))
        .filter_map(|l| {
            let inner = &l[l.find('[')? + 1..l.rfind(']')?];
            inner.split(',').map(|v| v.trim().parse::<f64>().ok()).collect()
        })
        .collect();
    // Each group's rects, as (start, end) of the tag in svg, with x, y, width, height.
    let mut groups: Vec<Vec<(usize, usize, [f64; 4])>> = Vec::new();
    let mut at = 0;
    while let Some(g) = svg[at..].find("<g class=\"bar-plot-").map(|g| at + g) {
        let end = svg[g..].find("</g>").map_or(svg.len(), |e| g + e);
        let mut rects = Vec::new();
        let mut r = g;
        while let Some(s) = svg[r..end].find("<rect ").map(|s| r + s) {
            let e = svg[s..end].find("/>").map_or(end, |e| s + e + 2);
            let tag = &svg[s..e];
            let num = |name: &str| -> Option<f64> {
                let k = tag.find(&format!(" {name}=\""))? + name.len() + 3;
                tag[k..k + tag[k..].find('"')?].parse().ok()
            };
            if let (Some(x), Some(y), Some(w), Some(h)) = (num("x"), num("y"), num("width"), num("height")) {
                rects.push((s, e, [x, y, w, h]));
            }
            r = e;
        }
        groups.push(rects);
        at = end;
    }
    if groups.is_empty() || groups.len() != series.len() {
        return svg.to_string();
    }
    // A bar of value v is k * (v - m) high, from the axis' foot at `foot`:
    // two bars of different values give k and m, the scale and the axis' foot value.
    let pairs: Vec<(f64, f64)> = groups
        .iter()
        .zip(&series)
        .flat_map(|(g, vs)| g.iter().zip(vs).map(|((_, _, r), v)| (*v, r[3])))
        .collect();
    let foot = groups.iter().flatten().map(|(_, _, r)| r[1] + r[3]).next().unwrap_or(0.0);
    let (lo, hi) = pairs.iter().fold((pairs[0], pairs[0]), |(lo, hi), p| {
        (if p.0 < lo.0 { *p } else { lo }, if p.0 > hi.0 { *p } else { hi })
    });
    let scale = if hi.0 > lo.0 { (hi.1 - lo.1) / (hi.0 - lo.0) } else { 0.0 };
    let foot_value = if scale > 0.0 { lo.0 - lo.1 / scale } else { 0.0 };
    let zero = if foot_value < 0.0 { foot - scale * (0.0 - foot_value) } else { foot };
    let n = groups.len() as f64;
    let mut out = String::with_capacity(svg.len());
    let mut last = 0;
    for (j, (g, vs)) in groups.iter().zip(&series).enumerate() {
        for ((s, e, [x, y, w, h]), v) in g.iter().zip(vs) {
            let (y, h) = if foot_value < 0.0 && scale > 0.0 {
                let len = (scale * v.abs()).max(1.0);
                (if *v >= 0.0 { zero - len } else { zero }, len)
            } else {
                (*y, *h)
            };
            let tag = &svg[*s..*e];
            let rest = &tag[tag.find(" fill=").unwrap_or(tag.len() - 2)..];
            out.push_str(&svg[last..*s]);
            out.push_str(&format!("<rect x=\"{}\" y=\"{y}\" width=\"{}\" height=\"{h}\"{rest}", x + j as f64 * w / n, w / n));
            last = *e;
        }
    }
    out.push_str(&svg[last..]);
    out
}

/// A bar chart's labels along the bottom, one per slot, ran into each other
/// once there were more slots than fit their width: twenty quarters drew as
/// one smear (n2 #7403). Keep every k-th label, the fewest k that leaves each
/// kept label room, and blank the rest.
fn thin_crowded_labels(svg: &str) -> String {
    let Some(axis) = svg.find("<g class=\"bottom-axis\">") else { return svg.to_string() };
    let Some(label) = svg[axis..].find("<g class=\"label\">").map(|l| axis + l) else { return svg.to_string() };
    let Some(end) = svg[label..].find("</g>").map(|e| label + e) else { return svg.to_string() };
    // Each label: where its text starts and ends, its x, and its width.
    let mut texts = Vec::new();
    let mut at = label;
    while let Some(t) = svg[at..end].find("<text ").map(|t| at + t) {
        let Some(open_end) = svg[t..end].find('>').map(|o| t + o + 1) else { break };
        let Some(close) = svg[open_end..end].find("</text>").map(|c| open_end + c) else { break };
        let tag = &svg[t..open_end];
        let size = tag.find("font-size=\"").and_then(|k| tag[k + 11..].split('"').next()?.parse::<f64>().ok()).unwrap_or(14.0);
        let x = tag.find("translate(").and_then(|k| tag[k + 10..].split(',').next()?.trim().parse::<f64>().ok());
        let width = svg[open_end..close]
            .chars()
            .map(|c| match c as u32 { n @ 0x20..=0x7e => ARIAL[(n - 0x20) as usize] as f64, _ => 667.0 })
            .sum::<f64>() / 1000.0 * size;
        if let Some(x) = x { texts.push((open_end, close, x, width)); }
        at = close;
    }
    if texts.len() < 2 { return svg.to_string() }
    let step = (texts[1].2 - texts[0].2).abs();
    let widest = texts.iter().map(|t| t.3).fold(0.0, f64::max);
    if step <= 0.0 || widest + 6.0 <= step { return svg.to_string() }
    let k = ((widest + 6.0) / step).ceil() as usize;
    let mut out = String::with_capacity(svg.len());
    let mut last = 0;
    for (i, (s, e, _, _)) in texts.iter().enumerate() {
        if i % k != 0 {
            out.push_str(&svg[last..*s]);
            last = *e;
        }
    }
    out.push_str(&svg[last..]);
    out
}

/// A treemap (treemap-beta) colours each section, and each box in it, by an
/// `hsl()` fill of its own, and its words by an inline `fill`, so the board's
/// stylesheet can't give them its chart palette. Mark each box with its
/// section's class (`sectionN`, as merman marks the section), found by the
/// fill they share, and drop the words' fills, inline and in the style
/// block, so the page colours them all (n3 #2579).
fn treemap_sections(svg: &str) -> String {
    if !svg.contains("aria-roledescription=\"treemap\"") { return svg.to_string() }
    let tag_at = |at: usize| -> (usize, usize) {
        let start = svg[..at].rfind('<').unwrap_or(at);
        let end = svg[at..].find('>').map(|e| at + e + 1).unwrap_or(svg.len());
        (start, end)
    };
    let attr = |tag: &str, name: &str| -> Option<String> {
        let k = tag.find(&format!(" {name}=\""))? + name.len() + 3;
        Some(tag[k..].split('"').next()?.to_string())
    };
    // each section's fill, and its class
    let mut sections: Vec<(String, String)> = Vec::new();
    let mut at = 0;
    while let Some(k) = svg[at..].find("class=\"treemapSection section").map(|k| at + k) {
        let (s, e) = tag_at(k);
        let tag = &svg[s..e];
        if let (Some(class), Some(fill)) = (attr(tag, "class"), attr(tag, "fill")) {
            if let Some(name) = class.split(' ').find(|c| c.starts_with("section")) {
                sections.push((fill, name.to_string()));
            }
        }
        at = e;
    }
    // the style block colours the words too, by the diagram's id, which
    // outranks the page's rules: drop its fills for the treemap's classes
    let restyled;
    let svg = match (svg.find("<style>"), svg.find("</style>")) {
        (Some(a), Some(b)) if a < b => {
            let rules: Vec<String> = svg[a + 7..b].split('}').map(|rule| {
                let Some((sel, body)) = rule.split_once('{') else { return rule.to_string() };
                if !sel.contains(".treemap") { return rule.to_string() }
                let kept: Vec<&str> = body.split(';').filter(|d| !d.trim().starts_with("fill")).collect();
                format!("{sel}{{{}", kept.join(";"))
            }).collect();
            restyled = format!("{}{}{}", &svg[..a + 7], rules.join("}"), &svg[b..]);
            restyled.as_str()
        }
        _ => svg,
    };
    let mut out = String::with_capacity(svg.len());
    let mut last = 0;
    let mut at = 0;
    while let Some(k) = svg[at..].find("<").map(|k| at + k) {
        let e = svg[k..].find('>').map(|e| k + e + 1).unwrap_or(svg.len());
        let tag = &svg[k..e];
        let mut new = None;
        if tag.contains("class=\"treemapLeaf\"") {
            if let Some(fill) = attr(tag, "fill") {
                if let Some((_, name)) = sections.iter().find(|(f, _)| *f == fill) {
                    new = Some(tag.replace("class=\"treemapLeaf\"", &format!("class=\"treemapLeaf {name}\"")));
                }
            }
        } else if tag.starts_with("<text") && tag.contains("class=\"treemap") {
            if let Some(style) = attr(tag, "style") {
                let kept: Vec<&str> = style.split(';').filter(|d| !d.trim().starts_with("fill")).collect();
                new = Some(tag.replace(&format!(" style=\"{style}\""), &format!(" style=\"{}\"", kept.join(";"))));
            }
        }
        if let Some(n) = new {
            out.push_str(&svg[last..k]);
            out.push_str(&n);
            last = e;
        }
        at = e;
    }
    out.push_str(&svg[last..]);
    out
}

/// Raises the div's `width` and `max-width` to `width` where they are
/// narrower; leaves every other style alone.
fn widen_div(div: &str, width: f64) -> String {
    let mut out = div.to_string();
    for prop in ["max-width: ", " width: "] {
        let Some(at) = out.find(prop) else { continue };
        let num = at + prop.len();
        let Some(px) = out[num..].find("px").map(|p| num + p) else { continue };
        let Ok(current) = out[num..px].parse::<f64>() else { continue };
        if current < width {
            out.replace_range(num..px, &format!("{}", width.ceil()));
        }
    }
    out
}

// Arial's advance widths, in thousandths of an em, for ' ' to '~'.
const ARIAL: [u16; 95] = [
    278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556,
    556, 556, 556, 556, 556, 556, 556, 278, 278, 584, 584, 584, 556, 1015, 667, 667, 722, 722, 667,
    611, 778, 722, 278, 500, 667, 556, 833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667,
    667, 611, 278, 278, 278, 469, 556, 333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500,
    222, 833, 556, 556, 556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584,
];
const ARIAL_BOLD: [u16; 95] = [
    278, 333, 474, 556, 556, 889, 722, 238, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556,
    556, 556, 556, 556, 556, 556, 556, 333, 333, 584, 584, 584, 611, 975, 722, 722, 722, 722, 667,
    611, 778, 722, 278, 556, 722, 611, 833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667,
    667, 611, 333, 278, 333, 584, 556, 333, 556, 611, 556, 611, 556, 333, 611, 611, 278, 278, 556,
    278, 889, 611, 611, 611, 611, 389, 556, 333, 611, 556, 778, 556, 556, 500, 389, 280, 389, 584,
];

fn arial_width_px(text: &str, style: &TextStyle) -> f64 {
    let bold = style
        .font_weight
        .as_deref()
        .is_some_and(|w| w == "bold" || w == "bolder" || w.parse::<u16>().is_ok_and(|n| n >= 600));
    let table = if bold { &ARIAL_BOLD } else { &ARIAL };
    // Each line is measured with a space after it: the label's HTML wraps
    // with white-space: break-spaces, where the space before the next word
    // stays on the line and must fit in it too.
    let em: u32 = text
        .chars()
        .map(|c| match c as u32 {
            0x00ad | 0x200b => 0,
            n @ 0x20..=0x7e => table[(n - 0x20) as usize] as u32,
            0x00a0 => 278,
            // Past U+1100 (CJK and the like) a full em; anything else outside
            // ASCII is taken as a wide Latin letter.
            0x1100.. => 1000,
            _ => 667,
        })
        .sum::<u32>()
        + if text.ends_with(' ') { 0 } else { table[0] as u32 };
    em as f64 / 1000.0 * style.font_size
}

fn arial_widths() -> TextMeasurementPolicy {
    let id = MeasurementProfileId::new("n2.arial-widths").expect("a valid id");
    let identity = TextMeasurementProfileIdentity::new(id, "1").expect("a valid version");
    let measurer = DeterministicTextMeasurer::default().with_width_callback(arial_width_px);
    TextMeasurementPolicy::uniform(TextMeasurementProfile::new(identity, measurer))
}
