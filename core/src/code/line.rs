//! One line of a language that is made of words, texts and comments.
use super::language::{Form, Language};
use super::{CodeTint, Runs, marked};

/// What is open from one line to the next: which kind in the low byte, and how deep or which one above it.
pub(super) const COMMENT: u32 = 1;
pub(super) const QUOTE: u32 = 2;
/// Within the braces of a rule of CSS.
const RULE: u32 = 3;
/// The words under a `|` of YAML, which stand further in than this.
const WORDS: u32 = 4;
/// The kinds from here on are those of `marked`.
pub(super) const MARKED: u32 = 8;

pub(super) fn read(line: &str, language: Language, open: u32, runs: &mut Runs) -> u32 {
    match language.form() {
        Some(form) => Reader { line, bytes: line.as_bytes(), at: 0, language, form, runs }.read(open),
        None => marked::read(line, language, open, runs),
    }
}

struct Reader<'a> {
    line: &'a str,
    bytes: &'a [u8],
    at: usize,
    language: Language,
    form: &'static Form,
    runs: &'a mut Runs,
}

fn is_word(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || byte == b'_' || byte >= 0x80
}

impl Reader<'_> {
    fn read(mut self, open: u32) -> u32 {
        let (kind, deep) = (open & 0xff, open >> 8);
        let mut depth = if kind == RULE { deep } else { 0 };
        match kind {
            COMMENT => {
                let left = self.comment(deep & 0xffff);
                if left > 0 {
                    return COMMENT | (deep & 0xffff_0000 | left) << 8;
                }
                // A comment in a rule of CSS.
                depth = deep >> 16;
            }
            QUOTE => {
                if !self.quote(deep as usize) {
                    return open;
                }
            }
            WORDS => {
                let inset = self.bytes.iter().take_while(|byte| **byte == b' ').count();
                if inset == self.bytes.len() || inset > deep as usize {
                    self.take(self.bytes.len(), CodeTint::Text);
                    return open;
                }
            }
            _ => {}
        }
        if self.language == Language::Yaml && self.key_of_yaml() {
            return WORDS | (self.bytes.iter().take_while(|byte| **byte == b' ').count() as u32) << 8;
        }
        while self.at < self.bytes.len() {
            if let Some(open) = self.step(&mut depth) {
                return open;
            }
        }
        if depth > 0 { RULE | depth << 8 } else { 0 }
    }

    fn take(&mut self, until: usize, tint: CodeTint) {
        self.runs.add(until - self.at, tint);
        self.at = until;
    }

    fn rest(&self) -> &[u8] {
        &self.bytes[self.at..]
    }

    /// One thing. Gives what is open where the line ends in it.
    fn step(&mut self, depth: &mut u32) -> Option<u32> {
        let (form, byte) = (self.form, self.bytes[self.at]);
        let before = self.at.checked_sub(1).map(|at| self.bytes[at]);
        if form.comment.iter().any(|mark| self.rest().starts_with(mark.as_bytes())) && self.may_begin_comment(before) {
            self.take(self.bytes.len(), CodeTint::Comment);
            return None;
        }
        if let Some((begins, _)) = form.block
            && self.rest().starts_with(begins.as_bytes())
        {
            self.take(self.at + begins.len(), CodeTint::Comment);
            let left = self.comment(1);
            return (left > 0).then_some(COMMENT | (*depth << 16 | left) << 8);
        }
        if let Some(which) = form.quotes.iter().position(|quote| self.rest().starts_with(quote.begins.as_bytes()))
            && self.may_begin_text(which, before)
        {
            return self.text(which);
        }
        match byte {
            b'\'' if self.language == Language::Rust => self.letter_or_life(),
            b'$' if self.language == Language::Shell => self.variable(),
            b'#' if self.language == Language::Css => {
                let end = self.word_end(self.at + 1, b"-");
                // A colour in a rule, or a name before it.
                self.take(end, if *depth > 0 { CodeTint::Number } else { CodeTint::Name });
            }
            b'{' | b'}' => {
                if self.language == Language::Css {
                    *depth = if byte == b'{' { (*depth + 1).min(0xff) } else { depth.saturating_sub(1) };
                }
                self.take(self.at + 1, CodeTint::Plain);
            }
            _ if form.marks.contains(&byte) && self.is_mark(before) => self.mark(),
            _ if byte.is_ascii_digit() && !before.is_some_and(is_word) => self.number(),
            _ if is_word(byte) => self.word(*depth),
            _ => self.take(self.at + 1, CodeTint::Plain),
        }
        None
    }

    /// `#` is a part of a word in a shell, and `//` one of an address.
    fn may_begin_comment(&self, before: Option<u8>) -> bool {
        match self.language {
            Language::Shell | Language::Yaml => before.is_none_or(|byte| byte.is_ascii_whitespace() || byte == b';'),
            _ => before != Some(b':'),
        }
    }

    /// Neither the end of a word, as in `var"`, nor the sign in `don't`, which is said in the middle of JSX.
    fn may_begin_text(&self, which: usize, before: Option<u8>) -> bool {
        let is_after_word = before.is_some_and(is_word);
        match self.language {
            Language::Rust => !is_after_word || self.form.quotes[which].begins == "\"",
            Language::TypeScript | Language::JavaScript => !is_after_word || self.bytes[self.at] != b'\'',
            _ => true,
        }
    }

    /// To the end of a comment that is open so often. Gives how often it still is.
    fn comment(&mut self, mut depth: u32) -> u32 {
        let Some((begins, ends)) = self.form.block else { return 0 };
        let mut at = self.at;
        while depth > 0 && at < self.bytes.len() {
            if self.bytes[at..].starts_with(ends.as_bytes()) {
                (at, depth) = (at + ends.len(), depth - 1);
            } else if self.form.nests && self.bytes[at..].starts_with(begins.as_bytes()) {
                (at, depth) = (at + begins.len(), (depth + 1).min(0xffff));
            } else {
                at += 1;
            }
        }
        self.take(at, CodeTint::Comment);
        depth
    }

    fn text(&mut self, which: usize) -> Option<u32> {
        let quote = &self.form.quotes[which];
        let start = self.at;
        let is_key = self.language == Language::Json && self.names_what_follows(start);
        if is_key {
            let end = self.end_of_quote(start + 1, which).unwrap_or(self.bytes.len());
            self.take(end, CodeTint::Key);
            return None;
        }
        self.take(start + quote.begins.len(), CodeTint::Text);
        (!self.quote(which) && quote.goes_on).then_some(QUOTE | (which as u32) << 8)
    }

    /// To the end of a text. Gives whether it ends in this line.
    fn quote(&mut self, which: usize) -> bool {
        let Some(quote) = self.form.quotes.get(which) else { return true };
        // A variable in a text of a shell is still one.
        let has_variables = self.language == Language::Shell && quote.escapes;
        let end = self.end_of_quote(self.at, which);
        let until = end.unwrap_or(self.bytes.len());
        while has_variables && self.at < until {
            match self.bytes[self.at..until].iter().position(|byte| *byte == b'$') {
                Some(next) => {
                    self.take(self.at + next, CodeTint::Text);
                    self.variable_until(until);
                }
                None => break,
            }
        }
        self.take(until, CodeTint::Text);
        end.is_some()
    }

    fn end_of_quote(&self, from: usize, which: usize) -> Option<usize> {
        let (quote, mut at) = (&self.form.quotes[which], from);
        while at < self.bytes.len() {
            if quote.escapes && self.bytes[at] == b'\\' {
                // What Swift puts into a text may have texts of its own.
                at = match (self.language, self.bytes.get(at + 1)) {
                    (Language::Swift, Some(b'(')) => self.end_of_bracket(at + 1),
                    _ => at + 2,
                };
            } else if self.bytes[at..].starts_with(quote.ends.as_bytes()) {
                return Some(at + quote.ends.len());
            } else {
                at += 1;
            }
        }
        None
    }

    fn end_of_bracket(&self, from: usize) -> usize {
        let mut depth = 0;
        for (at, byte) in self.bytes.iter().enumerate().skip(from) {
            match byte {
                b'(' => depth += 1,
                b')' if depth == 1 => return at + 1,
                b')' => depth -= 1,
                _ => {}
            }
        }
        self.bytes.len()
    }

    /// Whether a text of JSON is the name of what comes after it.
    fn names_what_follows(&self, start: usize) -> bool {
        let Some(end) = self.end_of_quote(start + 1, 0) else { return false };
        self.bytes[end..].iter().find(|byte| !byte.is_ascii_whitespace()) == Some(&b':')
    }

    /// A letter, as in `'a'`, or how long something lives, as in `&'a str`.
    fn letter_or_life(&mut self) {
        let next = self.bytes.get(self.at + 1).copied();
        let letters = self.line[self.at + 1..].chars().next().map_or(1, char::len_utf8);
        let end = match next {
            Some(b'\\') => {
                self.bytes.iter().skip(self.at + 3).position(|byte| *byte == b'\'').map(|more| self.at + 4 + more)
            }
            _ => (self.bytes.get(self.at + 1 + letters) == Some(&b'\'')).then_some(self.at + 2 + letters),
        };
        match end {
            Some(end) => self.take(end, CodeTint::Text),
            None => self.take(self.word_end(self.at + 1, b""), CodeTint::Key),
        }
    }

    fn variable(&mut self) {
        self.variable_until(self.bytes.len());
    }

    fn variable_until(&mut self, until: usize) {
        let end = match self.bytes.get(self.at + 1) {
            Some(b'{') => {
                self.bytes[self.at..until].iter().position(|byte| *byte == b'}').map_or(until, |end| self.at + end + 1)
            }
            // What is in the brackets is read by itself.
            Some(b'(') | None => self.at + 1,
            Some(byte) if is_word(*byte) => self.word_end(self.at + 1, b""),
            Some(byte) if b"@*#?$!-".contains(byte) => self.at + 2,
            Some(_) => self.at + 1,
        };
        self.take(end.clamp(self.at + 1, until.max(self.at + 1)), CodeTint::Key);
    }

    fn word_end(&self, from: usize, more: &[u8]) -> usize {
        self.bytes[from..]
            .iter()
            .position(|byte| !is_word(*byte) && !more.contains(byte))
            .map_or(self.bytes.len(), |end| from + end)
    }

    /// An attribute, and not something else that is written with the same sign.
    fn is_mark(&self, before: Option<u8>) -> bool {
        let next = self.bytes.get(self.at + 1).copied();
        match self.language {
            Language::Rust => matches!(next, Some(b'[' | b'!')),
            Language::Python => self.line[..self.at].trim().is_empty() && next.is_some_and(is_word),
            Language::Yaml => before.is_none_or(|byte| byte.is_ascii_whitespace()) && next.is_some_and(is_word),
            _ => !before.is_some_and(is_word) && next.is_some_and(is_word),
        }
    }

    fn mark(&mut self) {
        let end = if self.language == Language::Rust {
            self.bytes[self.at..]
                .iter()
                .position(|byte| *byte == b']')
                .map_or(self.bytes.len(), |end| self.at + end + 1)
        } else {
            self.word_end(self.at + 1, if self.language == Language::Css { b"-" } else { b"." })
        };
        self.take(end, CodeTint::Key);
    }

    fn number(&mut self) {
        let mut end = self.at + 1;
        while end < self.bytes.len() {
            let byte = self.bytes[end];
            let goes_on = byte.is_ascii_alphanumeric()
                || byte == b'_'
                || byte == b'%' && self.language == Language::Css
                // `1.5`, and neither `1...5` nor `1.max(2)`.
                || byte == b'.' && self.bytes.get(end + 1).is_some_and(u8::is_ascii_digit) && self.bytes[end - 1] != b'.';
            if !goes_on {
                break;
            }
            end += 1;
        }
        self.take(end, CodeTint::Number);
    }

    fn word(&mut self, depth: u32) {
        let more: &[u8] = match self.language {
            Language::Css | Language::Shell | Language::Yaml => b"-",
            _ => b"",
        };
        let end = self.word_end(self.at, more);
        let (word, next) = (&self.line[self.at..end], self.bytes.get(end).copied());
        let before = self.at.checked_sub(1).map(|at| self.bytes[at]);
        let is_keyword = if self.form.ignores_case {
            word.len() < 16 && self.form.keywords.binary_search(&word.to_ascii_lowercase().as_str()).is_ok()
        } else {
            self.form.keywords.binary_search(&word).is_ok()
        };
        let tint = match self.language {
            // What a thing has may be called like a keyword.
            _ if is_keyword && (before != Some(b'.') || self.bytes[..self.at].ends_with(b"..")) => CodeTint::Keyword,
            Language::Json | Language::Yaml => CodeTint::Plain,
            Language::Css if depth == 0 => CodeTint::Name,
            Language::Css if self.names_rule(end) => CodeTint::Key,
            Language::Css if next == Some(b'(') => CodeTint::Name,
            Language::Css => CodeTint::Plain,
            Language::Shell if next == Some(b'=') => CodeTint::Key,
            Language::Shell if self.begins_command() => CodeTint::Name,
            Language::Shell => CodeTint::Plain,
            _ if next == Some(b'(')
                || next == Some(b'!') && self.language == Language::Rust && self.bytes.get(end + 1) != Some(&b'=') =>
            {
                CodeTint::Name
            }
            Language::Sql => CodeTint::Plain,
            _ if word.starts_with(|first: char| first.is_ascii_uppercase()) => CodeTint::Name,
            _ => CodeTint::Plain,
        };
        self.take(end, tint);
    }

    /// Whether a word of CSS is what is set, as in `color: red`.
    fn names_rule(&self, end: usize) -> bool {
        self.bytes[end..].iter().find(|byte| **byte != b' ') == Some(&b':')
            && self.bytes[..self.at]
                .iter()
                .rfind(|byte| **byte != b' ')
                .is_none_or(|byte| matches!(byte, b'{' | b';' | b'-'))
    }

    /// Whether the word before this one, if any, is the end of something else.
    fn begins_command(&self) -> bool {
        let before = self.line[..self.at].trim_end();
        before.is_empty()
            || before == "$"
            || before.ends_with(['|', '&', ';', '(', '`'])
            || ["then", "do", "else", "sudo"].iter().any(|word| {
                before.ends_with(word) && before[..before.len() - word.len()].ends_with([' ', ';']) || before == *word
            })
    }

    /// The name before a colon. Gives whether what stands under it is a text that goes over several lines.
    fn key_of_yaml(&mut self) -> bool {
        let inset = self.line.len() - self.line.trim_start_matches([' ', '-']).len();
        let rest = &self.line[inset..];
        if rest.starts_with(['#', '"', '\'', '{', '[']) {
            self.take(inset, CodeTint::Plain);
            return false;
        }
        let Some(colon) = rest.find(": ").or_else(|| rest.ends_with(':').then(|| rest.len() - 1)) else { return false };
        if rest[..colon].contains(" #") {
            return false;
        }
        self.take(inset, CodeTint::Plain);
        self.take(inset + colon, CodeTint::Key);
        let value = rest[colon + 1..].trim();
        let is_long = value.starts_with(['|', '>']) && value.len() < 4;
        if is_long {
            self.take(self.bytes.len(), CodeTint::Plain);
        }
        is_long
    }
}
