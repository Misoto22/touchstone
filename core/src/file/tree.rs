use std::collections::{BTreeMap, HashMap, HashSet};

use serde::Deserialize;

use crate::http::Reply;
use crate::trouble::{Trouble, read};
use crate::wire::basic::Whole;

/// How a file differs from where the branch began.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Deserialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum FileChange {
    New,
    Gone,
    #[default]
    #[serde(other)]
    Changed,
}

/// A line of the tree, or something that was looked for.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct FileEntry {
    pub path: String,
    /// Folders with nothing but one folder in them are one line: `src/main/java`.
    pub name: String,
    pub depth: Whole,
    pub is_folder: bool,
    pub is_open: bool,
    /// Of a folder: something in it is different.
    pub change: Option<FileChange>,
}

#[derive(Deserialize)]
struct Names {
    root: String,
    branch: String,
    names: Vec<String>,
    changed: HashMap<String, FileChange>,
    is_cut: bool,
}

#[derive(Debug, Default)]
struct Folder {
    folders: BTreeMap<(String, String), Folder>,
    /// Places among the names, in the order in which they are shown.
    files: Vec<usize>,
}

/// All files of a folder by their names. What is not shown stays here, so that a page with a few lines of a large repository only
/// ever holds those.
#[derive(Debug)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Object))]
pub struct FileTree {
    told: Names,
    tag: Option<String>,
    /// In small letters, to look for something in them.
    small: Vec<String>,
    top: Folder,
    /// Folders in which something is different.
    touched: HashSet<String>,
}

impl std::fmt::Debug for Names {
    fn fmt(&self, to: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(to, "{} names", self.names.len())
    }
}

/// Of the same letters, the large one comes first.
fn order(name: &str) -> (String, String) {
    (name.to_lowercase(), name.to_owned())
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
impl FileTree {
    /// Nil: the names are as they were.
    #[cfg_attr(feature = "uniffi", uniffi::constructor)]
    pub fn read(reply: Reply) -> Result<Self, Trouble> {
        if reply.status != 200 {
            return Err(Trouble::of(&reply));
        }
        let told: Names = read(&reply.body)?;
        let small = told.names.iter().map(|name| name.to_lowercase()).collect();
        let mut top = Folder::default();
        for (place, name) in told.names.iter().enumerate() {
            let mut at = &mut top;
            let mut parts = name.split('/').peekable();
            while let Some(part) = parts.next() {
                if parts.peek().is_none() {
                    at.files.push(place);
                } else {
                    at = at.folders.entry(order(part)).or_default();
                }
            }
        }
        sort(&mut top, &told.names);
        let mut touched = HashSet::new();
        for name in told.changed.keys() {
            let mut rest = name.as_str();
            while let Some((folder, _)) = rest.rsplit_once('/') {
                if !touched.insert(folder.to_owned()) {
                    break;
                }
                rest = folder;
            }
        }
        Ok(FileTree { told, tag: reply.tag, small, top, touched })
    }

    pub fn tag(&self) -> Option<String> {
        self.tag.clone()
    }

    /// Where all of them are, on their machine.
    pub fn root(&self) -> String {
        self.told.root.clone()
    }

    pub fn branch(&self) -> String {
        self.told.branch.clone()
    }

    pub fn count(&self) -> Whole {
        Whole(self.told.names.len() as i64)
    }

    /// There are more than are known here.
    pub fn is_cut(&self) -> bool {
        self.told.is_cut
    }

    pub fn change(&self, path: &str) -> Option<FileChange> {
        self.told.changed.get(path).copied()
    }

    /// The lines of the tree where these folders are open.
    pub fn rows(&self, open: Vec<String>) -> Vec<FileEntry> {
        let open = open.iter().map(String::as_str).collect();
        let mut rows = Vec::new();
        self.list(&self.top, "", 0, &open, &mut rows);
        rows
    }

    /// Those that are different, which also names files that are gone.
    pub fn changed(&self) -> Vec<FileEntry> {
        let mut names: Vec<_> = self.told.changed.iter().collect();
        names.sort_by_key(|(name, _)| order(name));
        names.into_iter().map(|(name, change)| row(name, 0, Some(*change))).collect()
    }

    /// The files that are meant with these words, the likeliest first: each word is in the path, or its letters are in this order.
    pub fn sought(&self, words: &str, most: Whole) -> Vec<FileEntry> {
        let words: Vec<String> = words.to_lowercase().split_whitespace().map(str::to_owned).collect();
        if words.is_empty() {
            return Vec::new();
        }
        let mut found: Vec<(u32, usize, usize)> = self
            .small
            .iter()
            .enumerate()
            .filter_map(|(place, path)| Some((rank(path, &words)?, path.len(), place)))
            .collect();
        found.sort_unstable();
        let most = usize::try_from(most.0).unwrap_or(0);
        found.into_iter().take(most).map(|(_, _, place)| self.file(place, 0)).collect()
    }

    /// The folders that lead to a file, so that it can be seen.
    pub fn way(&self, path: &str) -> Vec<String> {
        path.match_indices('/').map(|(at, _)| path[..at].to_owned()).collect()
    }
}

impl FileTree {
    fn file(&self, place: usize, depth: i64) -> FileEntry {
        let name = &self.told.names[place];
        row(name, depth, self.told.changed.get(name).copied())
    }

    fn list(&self, folder: &Folder, path: &str, depth: i64, open: &HashSet<&str>, rows: &mut Vec<FileEntry>) {
        for ((_, name), inner) in &folder.folders {
            let (mut inner, mut name) = (inner, name.clone());
            while inner.files.is_empty()
                && inner.folders.len() == 1
                && let Some(((_, next), only)) = inner.folders.first_key_value()
            {
                name = format!("{name}/{next}");
                inner = only;
            }
            let path = if path.is_empty() { name.clone() } else { format!("{path}/{name}") };
            let is_open = open.contains(path.as_str());
            let change = self.touched.contains(&path).then_some(FileChange::Changed);
            rows.push(FileEntry { path: path.clone(), name, depth: Whole(depth), is_folder: true, is_open, change });
            if is_open {
                self.list(inner, &path, depth + 1, open, rows);
            }
        }
        rows.extend(folder.files.iter().map(|place| self.file(*place, depth)));
    }
}

fn row(path: &str, depth: i64, change: Option<FileChange>) -> FileEntry {
    let name = path.rsplit('/').next().unwrap_or(path).to_owned();
    FileEntry { path: path.to_owned(), name, depth: Whole(depth), is_folder: false, is_open: false, change }
}

fn sort(folder: &mut Folder, names: &[String]) {
    folder.files.sort_by_cached_key(|place| order(&names[*place]));
    for inner in folder.folders.values_mut() {
        sort(inner, names);
    }
}

/// How far a path is from what was written, or nil where it is something else.
fn rank(path: &str, words: &[String]) -> Option<u32> {
    let name = path.rsplit('/').next().unwrap_or(path);
    let mut all = 0;
    for word in words {
        all += if name == word {
            0
        } else if name.starts_with(word.as_str()) {
            1
        } else if name.contains(word.as_str()) {
            2
        } else if path.contains(word.as_str()) {
            4
        } else if is_spread(name, word) {
            8
        } else if word.len() > 2 && is_spread(path, word) {
            16
        } else {
            return None;
        };
    }
    Some(all)
}

/// All letters are there, one after the other.
fn is_spread(text: &str, word: &str) -> bool {
    let mut text = text.chars();
    word.chars().all(|letter| text.any(|other| other == letter))
}
