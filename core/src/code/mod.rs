//! Code by its words: what is a comment, a text, a number or a name, in the languages that agents write.
//!
//! It goes through the letters once, line by line, and knows from one line to the next only a number: what is still open. So a
//! block that is being written, or the two sides of a change, can go on from where they were.
mod language;
mod line;
mod marked;

pub use language::{Language, code_language};

use crate::wire::changes::ChangesPiece;

/// What a stretch of code is. What needs no colour is plain.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum CodeTint {
    Plain,
    Comment,
    Keyword,
    Text,
    Number,
    /// Of a type, or of something that is called.
    Name,
    /// What something stands under, such as a key, an attribute or a variable of a shell.
    Key,
}

/// So many bytes of UTF-8 that are the same. They begin where those before them end.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CodeRun {
    pub length: u32,
    pub tint: CodeTint,
}

#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct CodeLit {
    /// Together as long as the code.
    pub runs: Vec<CodeRun>,
    /// What is open at its end, for the code that goes on after it. 0: nothing.
    pub open: u32,
}

/// The stretches of some lines of code, of which `open` is what was open before them.
///
/// Where more of it is still to come, the last word may become another one and stays plain until it is known.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn code_lit(code: &str, language: Language, open: u32, is_growing: bool) -> CodeLit {
    let (mut runs, mut open) = (Runs::default(), open);
    for line in code.split_inclusive('\n') {
        let words = line.strip_suffix('\n').unwrap_or(line);
        open = line::read(words, language, open, &mut runs);
        runs.add(line.len() - words.len(), CodeTint::Plain);
    }
    if is_growing {
        runs.forget_last_word();
    }
    CodeLit { runs: runs.0, open }
}

/// The lines of a piece of a change, each by itself. What came and what went are two texts that go on side by side.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn piece_lit(piece: &ChangesPiece, language: Language) -> Vec<Vec<CodeRun>> {
    let (mut before, mut now) = (0, 0);
    let lit = piece.lines.iter().map(|line| {
        let mut runs = Runs::default();
        if line.new.is_some() {
            now = line::read(&line.text, language, now, &mut runs);
            if line.old.is_some() {
                before = now;
            }
        } else {
            before = line::read(&line.text, language, before, &mut runs);
        }
        runs.0
    });
    lit.collect()
}

#[derive(Default)]
struct Runs(Vec<CodeRun>);

impl Runs {
    fn add(&mut self, length: usize, tint: CodeTint) {
        let length = u32::try_from(length).unwrap_or(u32::MAX);
        match self.0.last_mut() {
            _ if length == 0 => {}
            Some(last) if last.tint == tint => last.length += length,
            _ => self.0.push(CodeRun { length, tint }),
        }
    }

    fn forget_last_word(&mut self) {
        if self.0.last().is_some_and(|last| !matches!(last.tint, CodeTint::Plain | CodeTint::Comment | CodeTint::Text))
        {
            let last = self.0.pop().map_or(0, |last| last.length);
            self.add(last as usize, CodeTint::Plain);
        }
    }
}
