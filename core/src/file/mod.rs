//! The files of a folder that somebody works in: how they are asked for, what each of them is, and what a page shows of them.
mod data;
mod markdown;
mod pages;
mod table;
mod text;
mod tree;

use serde::Deserialize;

pub use data::{DataKind, DataLine, DataTree};
pub use markdown::{MarkdownPart, markdown_parts};
pub use pages::{FilePolicy, file_address, file_beside, file_media, file_policy};
pub use table::{FileTable, TableColumn};
pub use text::{FileEnding, FileText, file_bytes, file_text, files_differ};
pub use tree::{FileChange, FileEntry, FileTree};

use crate::http::{Reply, Request, part};
use crate::trouble::Trouble;
use crate::wire::basic::{Time, Whole};
use crate::wire::sessions::TalkKey;

/// Whose files they are.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum FilesOf {
    /// Of the folder that a session works in.
    Session { talk: TalkKey },
    /// Of a checkout, by its place on a machine.
    Checkout { machine: String, folder: String },
}

impl FilesOf {
    fn path(&self, what: &str) -> String {
        match self {
            FilesOf::Session { talk } => format!(
                "v1/files/{}/{what}?provider={}&session={}",
                part(&talk.machine),
                part(&talk.provider),
                part(&talk.id)
            ),
            FilesOf::Checkout { machine, folder } => {
                format!("v1/files/{}/{what}?folder={}", part(machine), part(folder))
            }
        }
    }
}

/// Seconds for a machine that is far away, and for a part of a file on its way from there.
const PATIENCE: f64 = 60.0;

fn patient(mut request: Request) -> Request {
    request.timeout = PATIENCE;
    request
}

/// Every file by its name.
/// - `tag`: of the names that are known already, so that nothing is sent where they are the same.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn names_request(of: FilesOf, tag: Option<String>) -> Request {
    let request = patient(Request::get(of.path("names")));
    match tag {
        Some(tag) => request.with("If-None-Match", tag),
        None => request,
    }
}

/// A part of a file, from a place in it.
/// - `tag`: of the version that is known already.
/// - `is_meant`: also where it often holds a secret. Its owner was told.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn file_request(of: FilesOf, path: &str, start: Whole, tag: Option<String>, is_meant: bool) -> Request {
    let tag = tag.map(|tag| format!("&tag={}", part(&tag))).unwrap_or_default();
    let meant = if is_meant { "&meant=1" } else { "" };
    patient(Request::get(format!("{}&path={}&start={}{tag}{meant}", of.path("content"), part(path), start.0)))
}

/// Puts this in the place of the version with that tag.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn save_request(of: FilesOf, path: &str, tag: &str, data: Vec<u8>, is_meant: bool) -> Request {
    let meant = if is_meant { "&meant=1" } else { "" };
    let path = format!("{}&path={}&tag={}{meant}", of.path("content"), part(path), part(tag));
    patient(Request::send("PUT", path, data, "application/octet-stream"))
}

/// What a file is, and a part of what is in it.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum FileAnswer {
    /// It is as it was.
    Same,
    Part {
        about: FileAbout,
        data: Vec<u8>,
    },
    /// It was asked for by the end of its name, which these have.
    Several {
        paths: Vec<String>,
    },
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct FileAbout {
    /// Below the folder that all of it is in.
    pub path: String,
    /// On its machine.
    pub place: String,
    pub size: Whole,
    pub changed: Time,
    pub tag: String,
    pub kind: FileKind,
    pub is_text: bool,
    /// It often holds a secret, and nothing of it was sent.
    pub is_held: bool,
    pub is_writable: bool,
}

#[derive(Deserialize)]
struct About {
    #[serde(default)]
    places: Vec<String>,
    #[serde(default)]
    path: String,
    #[serde(default)]
    place: String,
    #[serde(default)]
    size: i64,
    #[serde(default)]
    changed: f64,
    #[serde(default)]
    tag: String,
    #[serde(default)]
    form: String,
    #[serde(default)]
    is_held: bool,
    #[serde(default)]
    is_writable: bool,
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_file(reply: Reply) -> Result<FileAnswer, Trouble> {
    match reply.status {
        200 => {}
        304 => return Ok(FileAnswer::Same),
        _ => return Err(Trouble::of(&reply)),
    }
    let end = reply.body.iter().position(|byte| *byte == b'\n').ok_or(Trouble::Stranger)?;
    let about: About = crate::trouble::read(&reply.body[..end])?;
    if !about.places.is_empty() {
        return Ok(FileAnswer::Several { paths: about.places });
    }
    let is_text = about.form == "text";
    let about = FileAbout {
        kind: file_kind(&about.path, is_text),
        path: about.path,
        place: about.place,
        size: Whole(about.size),
        changed: Time(about.changed),
        tag: about.tag,
        is_text,
        is_held: about.is_held,
        is_writable: about.is_writable,
    };
    let mut body = reply.body;
    Ok(FileAnswer::Part { about, data: body.split_off(end + 1) })
}

/// What came of saving.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum FileSaved {
    Done {
        tag: String,
    },
    /// Somebody else changed it since it was read, and nothing was written.
    Changed,
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_saved(reply: Reply) -> Result<FileSaved, Trouble> {
    #[derive(Deserialize)]
    struct Saved {
        tag: String,
    }
    match reply.status {
        200 => Ok(FileSaved::Done { tag: crate::trouble::read::<Saved>(&reply.body)?.tag }),
        409 => Ok(FileSaved::Changed),
        _ => Err(Trouble::of(&reply)),
    }
}

/// How a file is shown.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum FileKind {
    Markdown,
    Page,
    Pdf,
    Picture,
    /// Drawn by the system that draws pages: lines and not points, or one that moves.
    Drawing,
    Film,
    Sound,
    Table,
    Data,
    Text,
    /// What the system itself can show.
    Office,
    Other,
}

/// By the end of its name, and by whether it is text.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn file_kind(path: &str, is_text: bool) -> FileKind {
    let known = match ending(path).as_str() {
        "pdf" => FileKind::Pdf,
        "png" | "jpg" | "jpeg" | "webp" | "heic" | "heif" | "tif" | "tiff" | "bmp" | "ico" | "icns" | "avif" => {
            FileKind::Picture
        }
        "gif" => FileKind::Drawing,
        "mp4" | "mov" | "m4v" => FileKind::Film,
        "mp3" | "m4a" | "wav" | "aac" | "aif" | "aiff" | "flac" | "caf" => FileKind::Sound,
        "docx" | "doc" | "xlsx" | "xls" | "pptx" | "ppt" | "pages" | "numbers" | "key" | "rtf" | "odt" => {
            FileKind::Office
        }
        "svg" if is_text => FileKind::Drawing,
        "md" | "markdown" | "mdx" if is_text => FileKind::Markdown,
        "html" | "htm" | "xhtml" if is_text => FileKind::Page,
        "csv" | "tsv" if is_text => FileKind::Table,
        "json" | "webmanifest" | "xcstrings" | "geojson" | "ipynb" if is_text => FileKind::Data,
        _ => FileKind::Text,
    };
    match known {
        FileKind::Text if !is_text => FileKind::Other,
        // A file of words may be called so too.
        FileKind::Office | FileKind::Film | FileKind::Sound if is_text && ending(path) != "rtf" => FileKind::Text,
        known => known,
    }
}

pub(super) fn ending(path: &str) -> String {
    let name = path.rsplit('/').next().unwrap_or(path);
    name.rsplit_once('.').map(|(_, ending)| ending.to_ascii_lowercase()).unwrap_or_default()
}

/// A file as it is named in what somebody wrote: `src/a.py:42`, `a.py#L42-L50` or a whole path.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct FileMention {
    pub path: String,
    pub line: Option<Whole>,
}

/// Nil where it is no name of a file.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn file_mention(words: &str) -> Option<FileMention> {
    let words = words.strip_prefix("file://").unwrap_or(words);
    let (path, line) = split_line(words);
    let is_named = path.len() > 2
        && path.len() < 400
        && !path.contains("://")
        && !path.ends_with('/')
        && path.chars().all(|sign| sign.is_alphanumeric() || "._-/@+~()[]$ ".contains(sign));
    let name = path.rsplit('/').next().unwrap_or(path);
    let (stem, ending) = name.rsplit_once('.').unwrap_or((name, ""));
    // `e.g`, `1.2.3` and `array.map` are no files: what has no folder before it needs an ending that files have.
    let is_file = !ending.is_empty()
        && ending.len() <= 12
        && ending.chars().all(|sign| sign.is_ascii_alphanumeric())
        && ending.chars().any(|sign| sign.is_ascii_alphabetic());
    let is_known = is_file && (stem.is_empty() || ENDINGS.contains(&ending.to_ascii_lowercase().as_str()));
    let is_plain = PLAIN.contains(&name);
    let has_folder = path.contains('/') && !path.contains(' ');
    (is_named && (is_known && !path.contains(' ') || is_plain || has_folder && is_file))
        .then(|| FileMention { path: path.to_owned(), line })
}

/// The line at the end: `:42`, `:42:7`, `:42-50`, `#L42` or `#L42-L50`.
fn split_line(words: &str) -> (&str, Option<Whole>) {
    let number = |text: &str| {
        let digits = text.bytes().take_while(u8::is_ascii_digit).count();
        text[..digits].parse().ok().filter(|line| *line > 0).map(Whole)
    };
    let is_range =
        |text: &str| !text.is_empty() && text.bytes().all(|byte| byte.is_ascii_digit() || b"-:L".contains(&byte));
    if let Some((path, rest)) = words.split_once("#L")
        && is_range(rest)
    {
        return (path, number(rest));
    }
    match words.split_once(':') {
        Some((path, rest)) if is_range(rest) => (path, number(rest)),
        _ => (words, None),
    }
}

const PLAIN: &[&str] =
    &["Dockerfile", "Makefile", "Podfile", "Gemfile", "Procfile", "Justfile", "LICENSE", "CODEOWNERS"];

const ENDINGS: &[&str] = &[
    "astro",
    "bash",
    "c",
    "cc",
    "cfg",
    "cjs",
    "conf",
    "cpp",
    "cs",
    "css",
    "csv",
    "cts",
    "dart",
    "diff",
    "docx",
    "env",
    "gif",
    "go",
    "gradle",
    "graphql",
    "h",
    "heic",
    "hpp",
    "html",
    "ico",
    "ini",
    "ipynb",
    "java",
    "jpeg",
    "jpg",
    "js",
    "json",
    "jsonl",
    "jsx",
    "kt",
    "kts",
    "less",
    "lock",
    "log",
    "lua",
    "m",
    "m4a",
    "md",
    "mdx",
    "mjs",
    "mov",
    "mp3",
    "mp4",
    "mts",
    "pdf",
    "php",
    "plist",
    "png",
    "pptx",
    "prisma",
    "proto",
    "ps1",
    "py",
    "pyi",
    "rb",
    "rs",
    "scss",
    "sh",
    "sql",
    "svelte",
    "svg",
    "swift",
    "tf",
    "toml",
    "ts",
    "tsv",
    "tsx",
    "txt",
    "vue",
    "wav",
    "webp",
    "xcstrings",
    "xlsx",
    "xml",
    "yaml",
    "yml",
    "zsh",
];
