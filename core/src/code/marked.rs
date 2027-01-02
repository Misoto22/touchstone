//! One line of HTML or Markdown, which are words with marks in them. In both there is code of other languages.
use super::language::{Language, code_language};
use super::line::MARKED;
use super::{CodeTint, Runs, line};

/// A tag whose end is not there yet, and a comment.
const TAG: u32 = MARKED;
const REMARK: u32 = MARKED + 1;
/// What is in `<script>` and `<style>`, with what is open in it above.
const SCRIPT: u32 = MARKED + 2;
const STYLE: u32 = MARKED + 3;
/// Code in Markdown: which language, in the second byte, and what is open in it above.
const FENCE: u32 = MARKED + 4;

const LANGUAGES: [Language; 13] = [
    Language::Swift,
    Language::TypeScript,
    Language::JavaScript,
    Language::Python,
    Language::Rust,
    Language::Go,
    Language::Shell,
    Language::Json,
    Language::Yaml,
    Language::Css,
    Language::Html,
    Language::Sql,
    Language::Markdown,
];

pub(super) fn read(line: &str, language: Language, open: u32, runs: &mut Runs) -> u32 {
    if language == Language::Html { html(line, open, runs) } else { markdown(line, open, runs) }
}

fn html(line: &str, open: u32, runs: &mut Runs) -> u32 {
    let (mut at, mut open) = (0, open);
    while at < line.len() {
        let rest = &line[at..];
        at += match open & 0xff {
            REMARK => match rest.find("-->") {
                Some(end) => {
                    open = 0;
                    put(runs, end + 3, CodeTint::Comment)
                }
                None => put(runs, rest.len(), CodeTint::Comment),
            },
            kind @ (SCRIPT | STYLE) => {
                let (end, language) =
                    if kind == SCRIPT { ("</script", Language::JavaScript) } else { ("</style", Language::Css) };
                let until = rest.find(end);
                let inner = line::read(&rest[..until.unwrap_or(rest.len())], language, open >> 8, runs);
                open = if until.is_some() { 0 } else { kind | inner << 8 };
                match until {
                    // Its own tag comes next, and is not looked for again.
                    Some(until) => until + tag(&rest[until..], &mut open, runs),
                    None => rest.len(),
                }
            }
            TAG => inside(rest, &mut open, runs),
            _ if rest.starts_with("<!--") => {
                open = REMARK;
                put(runs, 4, CodeTint::Comment)
            }
            _ if rest.starts_with('<') => tag(rest, &mut open, runs),
            _ => put(runs, rest.find('<').unwrap_or(rest.len()), CodeTint::Plain),
        };
    }
    // An empty line in a script leaves it as it is.
    open
}

fn put(runs: &mut Runs, length: usize, tint: CodeTint) -> usize {
    runs.add(length, tint);
    length
}

fn end_of_name(text: &str, from: usize) -> usize {
    text[from..].find(|c: char| !c.is_alphanumeric() && !"-:_.@".contains(c)).map_or(text.len(), |end| from + end)
}

/// The name of a tag, up to where what it has begins.
fn tag(rest: &str, open: &mut u32, runs: &mut Runs) -> usize {
    let begins = 1 + usize::from(rest[1..].starts_with(['/', '!', '?']));
    let end = end_of_name(rest, begins);
    runs.add(begins, CodeTint::Plain);
    runs.add(end - begins, CodeTint::Keyword);
    if end > begins {
        let holds = if begins > 1 {
            0
        } else {
            match &rest[begins..end] {
                "script" => SCRIPT,
                "style" => STYLE,
                _ => 0,
            }
        };
        *open = TAG | holds << 8;
    }
    end
}

/// One thing in a tag: its end, a name or a text.
fn inside(rest: &str, open: &mut u32, runs: &mut Runs) -> usize {
    let first = rest.chars().next().unwrap_or(' ');
    match first {
        '>' => {
            *open >>= 8;
            put(runs, 1, CodeTint::Plain)
        }
        '"' | '\'' => put(runs, rest[1..].find(first).map_or(rest.len(), |end| end + 2), CodeTint::Text),
        _ if first.is_alphanumeric() || first == '@' || first == ':' => {
            put(runs, end_of_name(rest, first.len_utf8()), CodeTint::Key)
        }
        _ => put(runs, first.len_utf8(), CodeTint::Plain),
    }
}

fn markdown(line: &str, open: u32, runs: &mut Runs) -> u32 {
    let plain = line.trim_start();
    let is_fence = plain.starts_with("```") || plain.starts_with("~~~");
    if open & 0xff == FENCE {
        if is_fence {
            runs.add(line.len(), CodeTint::Key);
            return 0;
        }
        let which = open >> 8 & 0xff;
        let Some(language) = LANGUAGES.get(which as usize).filter(|language| language.form().is_some()) else {
            runs.add(line.len(), CodeTint::Plain);
            return open;
        };
        return FENCE | which << 8 | line::read(line, *language, open >> 16, runs) << 16;
    }
    if is_fence {
        runs.add(line.len(), CodeTint::Key);
        let named = code_language(plain.trim_start_matches(['`', '~']).split([' ', '{']).next().unwrap_or_default());
        return FENCE
            | (named.and_then(|named| LANGUAGES.iter().position(|each| *each == named)).unwrap_or(0xff) as u32) << 8;
    }
    let inset = line.len() - plain.len();
    if plain.starts_with('#') && plain.trim_start_matches('#').starts_with(' ') {
        runs.add(line.len(), CodeTint::Keyword);
        return 0;
    }
    if plain.starts_with('>') {
        runs.add(line.len(), CodeTint::Comment);
        return 0;
    }
    runs.add(inset, CodeTint::Plain);
    let digits = plain.bytes().take_while(u8::is_ascii_digit).count();
    let point = if plain.starts_with(['-', '*', '+']) && plain[1..].starts_with(' ') {
        1
    } else if digits > 0 && plain[digits..].starts_with(". ") {
        digits + 1
    } else {
        0
    };
    runs.add(point, CodeTint::Key);
    spoken(&plain[point..], runs);
    0
}

/// Words with code, strong words and links in them. What has no end in this line is not looked for a second time.
fn spoken(text: &str, runs: &mut Runs) {
    let (mut at, mut ends) = (0, [true; 3]);
    while at < text.len() {
        let rest = &text[at..];
        let found = [("`", "`", CodeTint::Text), ("**", "**", CodeTint::Name), ("](", ")", CodeTint::Key)]
            .iter()
            .enumerate()
            .find_map(|(which, (begins, until, tint))| {
                if !ends[which] || !rest.starts_with(begins) {
                    return None;
                }
                let end = rest[begins.len()..].find(until).map(|end| begins.len() + end + until.len());
                ends[which] = end.is_some();
                end.map(|end| (end, *tint))
            });
        at += match found {
            Some((end, tint)) => put(runs, end, tint),
            None => {
                let first = rest.chars().next().map_or(1, char::len_utf8);
                put(runs, rest[first..].find(['`', '*', ']']).map_or(rest.len(), |next| first + next), CodeTint::Plain)
            }
        };
    }
}
