use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::wire::basic::Time;

/// An answer as it came. A list that came in parts is the first one, and then what was new each time.
#[derive(Debug, Clone, Default, PartialEq)]
pub(crate) struct Answer {
    pub tag: Option<String>,
    pub at: Time,
    pub parts: Vec<Vec<u8>>,
}

/// The first line of the file, before the parts one after the other.
#[derive(Serialize, Deserialize)]
struct Head {
    /// Of the service and what it was asked for: another one might have the same name.
    of: String,
    tag: Option<String>,
    at: f64,
    sizes: Vec<usize>,
}

/// The last answers on this device: pages show them at once, and with no connection, until newer ones are there.
#[derive(Debug, Clone)]
pub(crate) struct Keeper {
    folder: PathBuf,
}

const ENDING: &str = "answer";

impl Keeper {
    pub fn new(folder: &str) -> Keeper {
        Keeper { folder: PathBuf::from(folder) }
    }

    fn file(&self, of: &str) -> PathBuf {
        // FNV-1a, which stays the same from one version to the next.
        let hash = of
            .bytes()
            .fold(0xcbf2_9ce4_8422_2325_u64, |sum, byte| (sum ^ u64::from(byte)).wrapping_mul(0x0100_0000_01b3));
        self.folder.join(format!("{hash:016x}.{ENDING}"))
    }

    /// Nil where there is none, or where it is damaged.
    pub fn read(&self, of: &str) -> Option<Answer> {
        let data = fs::read(self.file(of)).ok()?;
        let end = data.iter().position(|byte| *byte == b'\n')?;
        let head: Head = serde_json::from_slice(&data[..end]).ok()?;
        let (mut rest, mut parts) = (&data[end + 1..], Vec::with_capacity(head.sizes.len()));
        for size in head.sizes {
            let (part, more) = rest.split_at_checked(size)?;
            parts.push(part.to_vec());
            rest = more;
        }
        (head.of == of && !parts.is_empty()).then_some(Answer { tag: head.tag, at: Time(head.at), parts })
    }

    pub fn write(&self, of: &str, answer: &Answer) -> io::Result<()> {
        let sizes = answer.parts.iter().map(Vec::len).collect();
        let head = Head { of: of.to_owned(), tag: answer.tag.clone(), at: answer.at.0, sizes };
        let mut data = serde_json::to_vec(&head)?;
        data.push(b'\n');
        answer.parts.iter().for_each(|part| data.extend_from_slice(part));
        fs::create_dir_all(&self.folder)?;
        // Somebody may read it meanwhile, or the app may end.
        let (file, draft) = (self.file(of), self.file(of).with_extension("draft"));
        fs::write(&draft, data)?;
        fs::rename(draft, file)
    }

    /// Only what was written here: others may have their files in the same folder.
    pub fn clear(&self) {
        let ours = |path: &Path| path.extension().is_some_and(|ending| ending == ENDING || ending == "draft");
        for entry in fs::read_dir(&self.folder).into_iter().flatten().flatten() {
            if ours(&entry.path()) {
                let _ = fs::remove_file(entry.path());
            }
        }
    }
}
