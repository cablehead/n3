//! One Mermaid diagram to SVG, for n2's cards and pages: the diagram's text
//! on stdin, the SVG on stdout. A treemap comes out as HTML instead. The first argument, if any, is the diagram's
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
    if text.trim_start().starts_with("treemap") {
        return match treemap_html(&text) {
            Ok(html) if io::stdout().write_all(html.as_bytes()).is_ok() => ExitCode::SUCCESS,
            Ok(_) => ExitCode::FAILURE,
            Err(e) => {
                eprintln!("{e}");
                ExitCode::FAILURE
            }
        };
    }
    let mut svg_request = SvgRequest::default();
    svg_request.options.diagram_id = std::env::args().nth(1);
    svg_request.environment = SvgEnvironment::deterministic().with_text_measurement_policy(arial_widths());
    let request = RenderRequest::svg(&text, OperationControl::new(), svg_request);
    match Renderer::new().render(request) {
        Ok(RenderOutput::Svg(Some(svg))) => {
            let svg = pie_colours_left_to_the_page(&thin_crowded_labels(&bars_from_zero_side_by_side(&widen_labels(svg.svg()), &text)));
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

/// A pie chart's colours are the page's: common.css gives its slices and
/// legend the chart palette and its words the page's text colour (n3 #780).
/// Mermaid writes colours of its own that beat any rule of the page's: rules
/// under the diagram's id, for the slices, the rim, the title, the slice
/// labels and the legend's words, and an inline style on each legend swatch.
/// Take the colours out of those rules (a fill of none stays), and make
/// each swatch's style plain attributes, which any rule beats. Where no stylesheet says otherwise, the
/// pie keeps Mermaid's colours, from the slices' own attributes.
fn pie_colours_left_to_the_page(svg: &str) -> String {
    if !svg.contains("class=\"pieCircle\"") {
        return svg.to_string();
    }
    let mut out = svg.to_string();
    if let (Some(a), Some(z)) = (out.find("<style>"), out.find("</style>")) {
        let css: String = out[a + 7..z]
            .split_inclusive('}')
            .map(|rule| {
                let Some(open) = rule.find('{') else { return rule.to_string() };
                let selector = rule[..open].trim();
                let parts = [".pieCircle", ".pieOuterCircle", ".pieTitleText", ".slice", ".legend text"];
                if !parts.iter().any(|p| selector.ends_with(p)) || !rule.ends_with('}') {
                    return rule.to_string();
                }
                let kept: String = rule[open + 1..rule.len() - 1]
                    .split(';')
                    .filter(|d| match d.split_once(':') {
                        Some((p, v)) => !["fill", "stroke", "opacity"].contains(&p.trim()) || v.trim() == "none",
                        None => false,
                    })
                    .map(|d| format!("{d};"))
                    .collect();
                format!("{}{{{kept}}}", &rule[..open])
            })
            .collect();
        out = format!("{}{css}{}", &out[..a + 7], &out[z..]);
    }
    let mut plain = String::with_capacity(out.len());
    let mut rest = out.as_str();
    while let Some(g) = rest.find("<g class=\"legend\"") {
        let Some(r) = rest[g..].find("<rect").map(|r| g + r) else { break };
        let Some(end) = rest[r..].find('>').map(|e| r + e) else { break };
        let tag = &rest[r..end];
        plain.push_str(&rest[..r]);
        match tag.find(" style=\"").and_then(|s| tag[s + 8..].find('"').map(|e| (s, s + 8 + e))) {
            Some((s, e)) => {
                let attrs: String = tag[s + 8..e]
                    .split(';')
                    .filter_map(|d| d.split_once(':'))
                    .map(|(k, v)| format!(" {}=\"{}\"", k.trim(), v.trim()))
                    .collect();
                plain.push_str(&tag[..s]);
                plain.push_str(&attrs);
                plain.push_str(&tag[e + 1..]);
            }
            None => plain.push_str(tag),
        }
        rest = &rest[end..];
    }
    plain.push_str(rest);
    plain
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

/// A treemap as HTML: a box for each section and each part, placed where
/// merman's layout puts it, in percent of the whole, so the words are the
/// page's own text at its own size, not a picture scaled down to fit a
/// narrow column (n3 #2640). Each box carries its top section's place in
/// the chart palette (`k1` to `k12`), and its name and value as a title.
/// A box named as a Markdown link, `"[peer.rs](/2569/2700)": 222`, is that
/// link, named by its text (n3 #2650).
fn treemap_html(text: &str) -> Result<String, String> {
    let request = RenderRequest::layout_json(text, OperationControl::new(), SvgRequest::default());
    let out = match Renderer::new().render(request) {
        Ok(RenderOutput::LayoutJson(Some(out))) => out,
        Ok(_) => return Err("not a treemap".into()),
        Err(e) => return Err(e.to_string()),
    };
    let t = &out.layout().as_value()["layout"]["TreemapDiagram"];
    struct B { name: String, value: f64, x0: f64, y0: f64, x1: f64, y1: f64, depth: i64, leaf: bool }
    let boxes = |key: &str, leaf: bool| -> Vec<B> {
        t[key].as_array().map(|a| a.iter().map(|v| B {
            name: v["name"].as_str().unwrap_or("").to_string(),
            value: v["value"].as_f64().unwrap_or(0.0),
            x0: v["x0"].as_f64().unwrap_or(0.0), y0: v["y0"].as_f64().unwrap_or(0.0),
            x1: v["x1"].as_f64().unwrap_or(0.0), y1: v["y1"].as_f64().unwrap_or(0.0),
            depth: v["depth"].as_i64().unwrap_or(1), leaf,
        }).collect()).unwrap_or_default()
    };
    // the root section is the whole, its own header empty: leave it out
    let all: Vec<B> = boxes("sections", false).into_iter().filter(|b| b.depth > 0).chain(boxes("leaves", true)).collect();
    if all.is_empty() { return Err("the treemap has nothing in it".into()) }
    let (fx0, fy0) = all.iter().fold((f64::MAX, f64::MAX), |a, b| (a.0.min(b.x0), a.1.min(b.y0)));
    let (fx1, fy1) = all.iter().fold((f64::MIN, f64::MIN), |a, b| (a.0.max(b.x1), a.1.max(b.y1)));
    let (fw, fh) = (fx1 - fx0, fy1 - fy0);
    let tops: Vec<&B> = all.iter().filter(|b| !b.leaf && b.depth == 1).collect();
    let k = |b: &B| {
        let (cx, cy) = ((b.x0 + b.x1) / 2.0, (b.y0 + b.y1) / 2.0);
        tops.iter().position(|s| s.x0 <= cx && cx <= s.x1 && s.y0 <= cy && cy <= s.y1).unwrap_or(0) % 12 + 1
    };
    let show = t["show_values"].as_bool().unwrap_or(true);
    // a picture to a screen reader, unless its boxes link somewhere
    let role = if all.iter().any(|b| link(&b.name).1.is_some()) { "group" } else { "img" };
    let mut html = format!("<div class=\"treemap\" role=\"{role}\" aria-label=\"{}\" style=\"--tm-aspect: {:.0} / {:.0}\">",
        esc(t["title"].as_str().unwrap_or("treemap")), fw, fh);
    for b in &all {
        let value = if show { format!("<span class=\"tm-value\">{}</span>", thousands(b.value)) } else { String::new() };
        let (name, href) = link(&b.name);
        let (tag, attr) = match href { Some(h) => ("a", format!(" href=\"{}\"", esc(h))), None => ("div", String::new()) };
        html.push_str(&format!(
            "<{tag}{attr} class=\"{} k{}\" style=\"--x: {:.3}; --y: {:.3}; --w: {:.3}; --h: {:.3}\" title=\"{}: {}\"><span class=\"tm-name\">{}</span>{}</{tag}>",
            if b.leaf { "tm-leaf" } else { "tm-section" }, k(b),
            (b.x0 - fx0) / fw * 100.0, (b.y0 - fy0) / fh * 100.0, (b.x1 - b.x0) / fw * 100.0, (b.y1 - b.y0) / fh * 100.0,
            esc(name), thousands(b.value), esc(name), value));
    }
    html.push_str("</div>");
    Ok(html)
}

/// A box's name, and where it links when it is written `[name](url)`.
fn link(name: &str) -> (&str, Option<&str>) {
    name.strip_prefix('[').and_then(|r| r.strip_suffix(')')).and_then(|r| r.split_once("]("))
        .filter(|(text, url)| !text.is_empty() && !url.is_empty() && !url.contains(char::is_whitespace))
        .map_or((name, None), |(text, url)| (text, Some(url)))
}

/// A value as the treemap shows it: whole numbers with commas (1,355).
fn thousands(v: f64) -> String {
    if v.fract() != 0.0 { return format!("{v}") }
    let digits = format!("{}", v.abs() as u64);
    let mut out = String::new();
    for (i, c) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i) % 3 == 0 { out.push(',') }
        out.push(c);
    }
    if v < 0.0 { format!("-{out}") } else { out }
}

fn esc(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}
