use std::fmt;
use std::sync::{Mutex, PoisonError};

use serde::de::{Deserialize, Deserializer, MapAccess, SeqAccess, Visitor};

use crate::trouble::Trouble;
use crate::wire::basic::Whole;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum DataKind {
    Object,
    List,
    Text,
    Number,
    /// True, false or nothing.
    Word,
}

/// A line of JSON, one for each value.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct DataLine {
    /// Of the value, for as long as the file is the same.
    pub id: Whole,
    pub depth: Whole,
    /// What it stands under: a name, or its place in a list.
    pub key: String,
    pub is_place: bool,
    pub kind: DataKind,
    /// As it was written. Of a folded one: nothing.
    pub value: String,
    /// What is in an object or a list.
    pub count: Whole,
    pub is_open: bool,
}

#[derive(Debug)]
struct Node {
    key: String,
    is_place: bool,
    depth: u32,
    kind: DataKind,
    value: String,
    count: u32,
    /// The place after the last one that is in it.
    end: u32,
}

/// What is in a file of JSON, folded where it is long. The page asks for the lines that it shows.
#[derive(Debug)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Object))]
pub struct DataTree {
    nodes: Vec<Node>,
    state: Mutex<State>,
}

#[derive(Debug, Default)]
struct State {
    open: Vec<bool>,
    /// The nodes that can be seen, from above to below.
    shown: Vec<u32>,
}

/// Lines that are open at once in a file that is opened.
const OPEN: usize = 120;

#[cfg_attr(feature = "uniffi", uniffi::export)]
impl DataTree {
    /// Fails where it is not JSON, such as one with remarks in it.
    #[cfg_attr(feature = "uniffi", uniffi::constructor)]
    pub fn read(text: &str) -> Result<Self, Trouble> {
        let mut all = Nodes::default();
        let mut reader = serde_json::Deserializer::from_str(text);
        serde::de::DeserializeSeed::deserialize(
            Filling { all: &mut all, key: String::new(), is_place: false, depth: 0 },
            &mut reader,
        )
        .map_err(|_| Trouble::Stranger)?;
        reader.end().map_err(|_| Trouble::Stranger)?;
        let nodes = all.0;
        let mut state = State { open: vec![false; nodes.len()], shown: Vec::new() };
        // Level by level, for as long as it can be read without scrolling far.
        let (mut seen, mut depth) = (1, 0);
        while seen < OPEN {
            let level: Vec<usize> =
                (0..nodes.len()).filter(|at| nodes[*at].depth == depth && nodes[*at].count > 0).collect();
            let more: usize = level.iter().map(|at| nodes[*at].count as usize).sum();
            if level.is_empty() || depth > 0 && seen + more > OPEN {
                break;
            }
            level.iter().for_each(|at| state.open[*at] = true);
            seen += more;
            depth += 1;
        }
        let tree = DataTree { nodes, state: Mutex::new(state) };
        tree.show();
        Ok(tree)
    }

    pub fn count(&self) -> Whole {
        Whole(self.lock().shown.len() as i64)
    }

    pub fn lines(&self, start: Whole, count: Whole) -> Vec<DataLine> {
        let state = self.lock();
        let start = usize::try_from(start.0).unwrap_or(0).min(state.shown.len());
        let end = (start + usize::try_from(count.0).unwrap_or(0)).min(state.shown.len());
        let lines = state.shown[start..end].iter().map(|at| {
            let node = &self.nodes[*at as usize];
            DataLine {
                id: Whole(i64::from(*at)),
                depth: Whole(i64::from(node.depth)),
                key: node.key.clone(),
                is_place: node.is_place,
                kind: node.kind,
                value: node.value.clone(),
                count: Whole(i64::from(node.count)),
                is_open: state.open[*at as usize],
            }
        });
        lines.collect()
    }

    /// Opens it, or folds it again.
    pub fn turn(&self, id: Whole) {
        let Ok(at) = usize::try_from(id.0) else { return };
        if let Some(open) = self.lock().open.get_mut(at) {
            *open = !*open;
        }
        self.show();
    }

    /// All of it, or nothing but the first level.
    pub fn turn_all(&self, is_open: bool) {
        for (at, open) in self.lock().open.iter_mut().enumerate() {
            *open = is_open || at == 0;
        }
        self.show();
    }
}

impl DataTree {
    fn lock(&self) -> std::sync::MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn show(&self) {
        let mut state = self.lock();
        let (mut shown, mut at) = (Vec::new(), 0);
        while let Some(node) = self.nodes.get(at) {
            shown.push(at as u32);
            at = if state.open[at] || node.count == 0 { at + 1 } else { node.end as usize };
        }
        state.shown = shown;
    }
}

#[derive(Default)]
struct Nodes(Vec<Node>);

/// One value, which goes to the end of all with what is in it.
struct Filling<'a> {
    all: &'a mut Nodes,
    key: String,
    is_place: bool,
    depth: u32,
}

impl Filling<'_> {
    fn put(self, kind: DataKind, value: String) {
        let end = self.all.0.len() as u32 + 1;
        self.all.0.push(Node { key: self.key, is_place: self.is_place, depth: self.depth, kind, value, count: 0, end });
    }
}

impl<'de> serde::de::DeserializeSeed<'de> for Filling<'_> {
    type Value = ();
    fn deserialize<D: Deserializer<'de>>(self, from: D) -> Result<(), D::Error> {
        from.deserialize_any(self)
    }
}

impl<'de> Visitor<'de> for Filling<'_> {
    type Value = ();

    fn expecting(&self, to: &mut fmt::Formatter<'_>) -> fmt::Result {
        to.write_str("JSON")
    }

    fn visit_bool<E>(self, it: bool) -> Result<(), E> {
        self.put(DataKind::Word, it.to_string());
        Ok(())
    }

    fn visit_unit<E>(self) -> Result<(), E> {
        self.put(DataKind::Word, "null".into());
        Ok(())
    }

    fn visit_i64<E>(self, it: i64) -> Result<(), E> {
        self.put(DataKind::Number, it.to_string());
        Ok(())
    }

    fn visit_u64<E>(self, it: u64) -> Result<(), E> {
        self.put(DataKind::Number, it.to_string());
        Ok(())
    }

    fn visit_f64<E>(self, it: f64) -> Result<(), E> {
        self.put(DataKind::Number, it.to_string());
        Ok(())
    }

    fn visit_str<E>(self, it: &str) -> Result<(), E> {
        self.put(DataKind::Text, it.to_owned());
        Ok(())
    }

    fn visit_seq<A: SeqAccess<'de>>(self, mut from: A) -> Result<(), A::Error> {
        let (at, depth, mut count) = (self.all.0.len(), self.depth + 1, 0);
        let Filling { all, key, is_place, depth: own } = self;
        Filling { all, key, is_place, depth: own }.put(DataKind::List, String::new());
        while from.next_element_seed(Filling { all, key: count.to_string(), is_place: true, depth })?.is_some() {
            count += 1;
        }
        all.close(at, count);
        Ok(())
    }

    fn visit_map<A: MapAccess<'de>>(self, mut from: A) -> Result<(), A::Error> {
        let (at, depth, mut count) = (self.all.0.len(), self.depth + 1, 0);
        let Filling { all, key, is_place, depth: own } = self;
        Filling { all, key, is_place, depth: own }.put(DataKind::Object, String::new());
        while let Some(Key(key)) = from.next_key()? {
            from.next_value_seed(Filling { all, key, is_place: false, depth })?;
            count += 1;
        }
        all.close(at, count);
        Ok(())
    }
}

impl Nodes {
    fn close(&mut self, at: usize, count: u32) {
        let end = self.0.len() as u32;
        (self.0[at].count, self.0[at].end) = (count, end);
    }
}

struct Key(String);

impl<'de> Deserialize<'de> for Key {
    fn deserialize<D: Deserializer<'de>>(from: D) -> Result<Self, D::Error> {
        String::deserialize(from).map(Key)
    }
}
