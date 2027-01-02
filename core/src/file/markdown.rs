/// A part of a page in Markdown, short enough to be drawn only when it is come to.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum MarkdownPart {
    /// Markdown as it was written, mostly a heading with what is under it.
    Words {
        text: String,
    },
    /// What is said about the file before its first line.
    Facts {
        text: String,
    },
    Picture {
        path: String,
        name: String,
    },
}

/// Lines after which a part ends at the next gap.
const LONG: usize = 24;

/// What a README has besides words: pictures on lines of their own, and a few tags of HTML around them, which are left out.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn markdown_parts(text: &str) -> Vec<MarkdownPart> {
    let (mut parts, mut lines) = (Vec::new(), Vec::<String>::new());
    let mut text = text;
    if let Some(rest) = text.strip_prefix("---\n")
        && let Some((facts, after)) = rest.split_once("\n---\n")
        && facts.lines().count() < 60
    {
        parts.push(MarkdownPart::Facts { text: facts.to_owned() });
        text = after;
    }
    let (mut fence, mut in_note) = (None::<String>, false);
    for line in text.lines() {
        let plain = line.trim();
        if let Some(mark) = &fence {
            if plain.starts_with(mark.as_str()) && plain.trim_matches(['`', '~']).is_empty() {
                fence = None;
            }
            lines.push(line.to_owned());
            continue;
        }
        if plain.starts_with("```") || plain.starts_with("~~~") {
            fence = Some(plain.chars().take_while(|sign| "`~".contains(*sign)).collect());
            lines.push(line.to_owned());
            continue;
        }
        if in_note || plain.starts_with("<!--") {
            in_note = !plain.contains("-->");
            continue;
        }
        if plain.starts_with('#') || plain.is_empty() && lines.len() >= LONG {
            close(&mut parts, &mut lines);
        }
        let (rest, pictures) = without_pictures(line);
        let rest = if rest.contains('<') { without_tags(&rest) } else { rest };
        if pictures.is_empty() {
            // A line of nothing but tags is not there.
            if !rest.trim().is_empty() || plain.is_empty() {
                lines.push(rest);
            }
            continue;
        }
        if rest.trim().is_empty() {
            close(&mut parts, &mut lines);
            parts.extend(pictures.into_iter().map(|(name, path)| MarkdownPart::Picture { path, name }));
        } else {
            // In the middle of a sentence its name says enough.
            lines.push(rest);
            close(&mut parts, &mut lines);
            parts.extend(pictures.into_iter().map(|(name, path)| MarkdownPart::Picture { path, name }));
        }
    }
    close(&mut parts, &mut lines);
    parts
}

fn close(parts: &mut Vec<MarkdownPart>, lines: &mut Vec<String>) {
    let text = lines.join("\n");
    let text = text.trim_matches('\n');
    if !text.trim().is_empty() {
        parts.push(MarkdownPart::Words { text: text.to_owned() });
    }
    lines.clear();
}

/// The line without `![name](path)`, a link around it, and `<img src="path">`, and what these were.
fn without_pictures(line: &str) -> (String, Vec<(String, String)>) {
    let (mut rest, mut found, mut at) = (String::new(), Vec::new(), line);
    loop {
        let sign = at.find("![");
        let tag = find_tag(at, "img");
        let next = match (sign, tag) {
            (None, None) => break,
            (sign, tag) => sign.unwrap_or(usize::MAX).min(tag.unwrap_or(usize::MAX)),
        };
        let taken = if Some(next) == sign { picture(&at[next..]) } else { image_tag(&at[next..]) };
        let Some((name, path, length)) = taken else {
            rest.push_str(&at[..next + 2]);
            at = &at[next + 2..];
            continue;
        };
        let before = &at[..next];
        let after = &at[next + length..];
        // `[![name](picture)](where it leads)`
        let linked = before
            .ends_with('[')
            .then(|| after.strip_prefix("]("))
            .flatten()
            .and_then(|to| to.find(')').map(|end| &to[end + 1..]));
        rest.push_str(if linked.is_some() { &before[..before.len() - 1] } else { before });
        at = linked.unwrap_or(after);
        found.push((name, path));
    }
    rest.push_str(at);
    (rest, found)
}

/// Name, path and how long it is.
fn picture(text: &str) -> Option<(String, String, usize)> {
    let middle = text.find("](")?;
    let end = middle + text[middle..].find(')')?;
    let inner = text[middle + 2..end].trim();
    // It may have a title after it.
    let path = inner.split_once(" \"").map_or(inner, |(path, _)| path).trim_matches(['<', '>']);
    (!path.is_empty()).then(|| (text[2..middle].to_owned(), path.to_owned(), end + 1))
}

fn image_tag(text: &str) -> Option<(String, String, usize)> {
    let end = text.find('>')?;
    let path = attribute(&text[..end], "src")?;
    Some((attribute(&text[..end], "alt").unwrap_or_default(), path, end + 1))
}

fn attribute(tag: &str, name: &str) -> Option<String> {
    let at = tag.find(&format!(" {name}="))? + name.len() + 2;
    let mark = tag[at..].chars().next().filter(|sign| "\"'".contains(*sign))?;
    let inner = &tag[at + 1..];
    Some(inner[..inner.find(mark)?].to_owned())
}

fn find_tag(text: &str, name: &str) -> Option<usize> {
    text.match_indices('<').map(|(at, _)| at).find(|at| {
        let rest = &text.as_bytes()[at + 1..];
        rest.len() > name.len()
            && rest[..name.len()].eq_ignore_ascii_case(name.as_bytes())
            && b" />".contains(&rest[name.len()])
    })
}

const TAGS: &[&str] = &[
    "a", "b", "br", "center", "code", "details", "div", "em", "h1", "h2", "h3", "h4", "hr", "i", "kbd", "li", "ol",
    "p", "picture", "source", "span", "strong", "sub", "summary", "sup", "table", "tbody", "td", "th", "thead", "tr",
    "u", "ul",
];

/// Only tags that are known: `<T>` in a sentence is meant as it stands, and so is anything in code.
fn without_tags(line: &str) -> String {
    let (mut rest, mut at, mut in_code) = (String::new(), line, false);
    while let Some(next) = at.find(['<', '`']) {
        rest.push_str(&at[..next]);
        at = &at[next..];
        if at.starts_with('`') {
            in_code = !in_code;
            rest.push('`');
            at = &at[1..];
            continue;
        }
        let name: String = at[1..]
            .trim_start_matches('/')
            .chars()
            .take_while(char::is_ascii_alphanumeric)
            .collect::<String>()
            .to_ascii_lowercase();
        match at.find('>') {
            Some(end) if !in_code && TAGS.contains(&name.as_str()) => {
                let heading = name.strip_prefix('h').and_then(|level| level.parse::<usize>().ok());
                if let (Some(level), true, true) = (heading, rest.trim().is_empty(), !at.starts_with("</")) {
                    rest = format!("{} ", "#".repeat(level));
                }
                at = &at[end + 1..];
            }
            _ => {
                rest.push('<');
                at = &at[1..];
            }
        }
    }
    rest.push_str(at);
    rest
}
