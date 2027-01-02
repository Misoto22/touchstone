use crate::wire::basic::Whole;

/// How the lines of a file end.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum FileEnding {
    Plain,
    /// As on Windows, each of them.
    Windows,
}

/// The words of a file as they are shown and written in, with what is needed to put them back as they were.
#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct FileText {
    pub text: String,
    pub ending: FileEnding,
    /// It begins with a mark of its encoding.
    pub has_mark: bool,
    /// Nothing was lost, so that it can be written again. Not where it is in another encoding.
    pub is_whole: bool,
    /// Bytes that were read. Less than there are where the last line or letter goes on in the next part.
    pub length: Whole,
    /// What the Tab key writes: as many spaces as the file uses, or nil for a tab.
    pub indent: Option<u32>,
}

const MARK: &[u8] = b"\xEF\xBB\xBF";

/// - `is_end`: nothing comes after it. Otherwise it is read to the end of its last line.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn file_text(data: Vec<u8>, is_end: bool) -> FileText {
    let has_mark = data.starts_with(MARK);
    let end = if is_end {
        data.len()
    } else {
        match data.iter().rposition(|byte| *byte == b'\n') {
            Some(last) => last + 1,
            // One endless line: only a letter must not be cut.
            None => match std::str::from_utf8(&data) {
                Err(cut) if cut.error_len().is_none() => cut.valid_up_to(),
                _ => data.len(),
            },
        }
    };
    let said = &data[if has_mark { MARK.len() } else { 0 }..end];
    let (text, is_whole) = match std::str::from_utf8(said) {
        Ok(text) => (text.to_owned(), true),
        Err(_) => (String::from_utf8_lossy(said).into_owned(), false),
    };
    // Only where all of them are so: in a mixed one each stays as it is.
    let windows = text.matches("\r\n").count();
    let is_windows = windows > 0 && windows == text.matches('\n').count();
    let text = if is_windows { text.replace("\r\n", "\n") } else { text };
    FileText {
        indent: indent(&text),
        text,
        ending: if is_windows { FileEnding::Windows } else { FileEnding::Plain },
        has_mark,
        is_whole,
        length: Whole(end as i64),
    }
}

/// What is written for it.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn file_bytes(text: &str, ending: FileEnding, has_mark: bool) -> Vec<u8> {
    let mut data = if has_mark { MARK.to_vec() } else { Vec::new() };
    match ending {
        FileEnding::Plain => data.extend_from_slice(text.as_bytes()),
        FileEnding::Windows => data.extend_from_slice(text.replace('\n', "\r\n").as_bytes()),
    }
    data
}

/// The least step in which its first lines go in.
fn indent(text: &str) -> Option<u32> {
    let (mut tabs, mut steps) = (0, [0u32; 9]);
    let mut before = 0;
    for line in text.lines().take(2_000) {
        if line.starts_with('\t') {
            tabs += 1;
            continue;
        }
        let spaces = line.bytes().take_while(|byte| *byte == b' ').count();
        if spaces < line.len() {
            if spaces > before && spaces - before < steps.len() {
                steps[spaces - before] += 1;
            }
            before = spaces;
        }
    }
    let (step, count) =
        [2, 4, 8, 3].into_iter().map(|step| (step, steps[step])).max_by_key(|(step, count)| (*count, 9 - step))?;
    (count > 0 && count >= tabs).then_some(step as u32)
}

/// The lines of two texts, from and to, in which they differ: what is before and after them is the same.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct FileGap {
    pub start: Whole,
    /// After the last one.
    pub one_end: Whole,
    pub other_end: Whole,
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn files_differ(one: &str, other: &str) -> FileGap {
    let (one, other): (Vec<_>, Vec<_>) = (one.split('\n').collect(), other.split('\n').collect());
    let least = one.len().min(other.len());
    let start = one.iter().zip(&other).take_while(|(a, b)| a == b).count();
    let after = one.iter().rev().zip(other.iter().rev()).take(least - start).take_while(|(a, b)| a == b).count();
    FileGap {
        start: Whole(start as i64),
        one_end: Whole((one.len() - after) as i64),
        other_end: Whole((other.len() - after) as i64),
    }
}
