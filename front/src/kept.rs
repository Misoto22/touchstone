//! What Python last said to questions about the whole, for the moment in which it cannot.

use std::collections::HashMap;
use std::fs::{self, DirBuilder, OpenOptions};
use std::hash::{DefaultHasher, Hash, Hasher};
use std::io::{self, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use hyper::HeaderMap;
use hyper::body::Bytes;
use hyper::header::{CACHE_CONTROL, CONTENT_ENCODING, CONTENT_TYPE, ETAG, HeaderName, VARY};
use serde::{Deserialize, Serialize};

/// When an answer was true.
pub const AT: HeaderName = HeaderName::from_static("touchstone-at");
const TOLD: [HeaderName; 6] = [CONTENT_TYPE, CONTENT_ENCODING, VARY, ETAG, CACHE_CONTROL, AT];
const MOST: usize = 64;
const LARGEST: usize = 4 << 20;

#[derive(Clone)]
pub struct Answer {
    pub head: Head,
    pub body: Bytes,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Head {
    path: String,
    pub headers: Vec<(String, String)>,
}

pub struct Kept {
    place: PathBuf,
    answers: Mutex<HashMap<String, Arc<Answer>>>,
}

/// Lists and overviews. What was said in a session, or is about one machine, is not written down.
pub fn is_kept(path: &str) -> bool {
    let plain = path.split('?').next().unwrap_or_default();
    let rest = plain.strip_prefix("/v1/").unwrap_or_default();
    let rest = rest.strip_prefix("control/").unwrap_or(rest);
    !rest.is_empty() && !rest.contains('/')
}

impl Kept {
    pub fn open(place: &Path) -> io::Result<Self> {
        DirBuilder::new().recursive(true).mode(0o700).create(place)?;
        // One that was there already may be open to others.
        fs::set_permissions(place, fs::Permissions::from_mode(0o700))?;
        let mut answers = HashMap::new();
        for entry in fs::read_dir(place)?.flatten() {
            let path = entry.path();
            if path.extension().is_some_and(|end| end == "answer")
                && let Some(answer) = read(&path).filter(|_| answers.len() < MOST)
            {
                answers.insert(answer.head.path.clone(), Arc::new(answer));
            }
        }
        Ok(Self { place: place.into(), answers: Mutex::new(answers) })
    }

    pub fn of(&self, path: &str) -> Option<Arc<Answer>> {
        self.answers.lock().expect("nobody fails while holding it").get(path).cloned()
    }

    /// Nothing that does not say when it was true and what it is.
    pub fn keep(&self, path: &str, headers: &HeaderMap, body: &Bytes) {
        if !headers.contains_key(AT) || !headers.contains_key(ETAG) || body.len() > LARGEST {
            return;
        }
        let headers = TOLD
            .iter()
            .filter_map(|name| Some((name.to_string(), headers.get(name)?.to_str().ok()?.to_owned())))
            .collect();
        let answer = Answer { head: Head { path: path.into(), headers }, body: body.clone() };
        {
            let mut answers = self.answers.lock().expect("nobody fails while holding it");
            if answers.len() >= MOST && !answers.contains_key(path) {
                return;
            }
            answers.insert(path.into(), Arc::new(answer.clone()));
        }
        if let Err(error) = write(&self.place, &answer) {
            eprintln!("touchstone-front: an answer could not be kept: {error}");
        }
    }
}

impl Answer {
    pub fn header(&self, name: &HeaderName) -> Option<&str> {
        self.head.headers.iter().find(|(each, _)| each == name.as_str()).map(|(_, value)| value.as_str())
    }
}

/// A line about it, and then the answer as it was sent.
fn read(path: &Path) -> Option<Answer> {
    let all = Bytes::from(fs::read(path).ok()?);
    let end = all.iter().position(|each| *each == b'\n')?;
    let head = serde_json::from_slice(&all[..end]).ok()?;
    Some(Answer { head, body: all.slice(end + 1..) })
}

fn write(place: &Path, answer: &Answer) -> io::Result<()> {
    let mut name = DefaultHasher::new();
    answer.head.path.hash(&mut name);
    let path = place.join(format!("{:016x}.answer", name.finish()));
    let new = path.with_extension("new");
    let mut file = OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&new)?;
    serde_json::to_writer(&mut file, &answer.head)?;
    file.write_all(b"\n")?;
    file.write_all(&answer.body)?;
    drop(file);
    fs::rename(new, path)
}
