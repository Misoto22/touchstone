use std::collections::{BTreeMap, BTreeSet, HashMap};

use crate::wire::projects::{Need, NeedKind, Project};

/// Which projects use which, in rows: what nothing else is needed for stands at the top, and everything below what it uses.
#[derive(Debug, Clone, Default, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Graph {
    pub rows: Vec<Vec<String>>,
    pub edges: Vec<GraphEdge>,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct GraphEdge {
    /// Who needs it, and what is needed.
    pub from: String,
    pub to: String,
    pub kinds: Vec<NeedKind>,
    pub is_behind: bool,
}

const KINDS: [NeedKind; 5] = [NeedKind::Package, NeedKind::Image, NeedKind::Source, NeedKind::Ci, NeedKind::Other];

impl Graph {
    pub fn new<'a>(projects: impl Iterator<Item = &'a Project> + Clone, kinds: &[NeedKind]) -> Graph {
        let names: BTreeSet<&str> = projects.clone().map(|project| project.name.as_str()).collect();
        let mut needs: BTreeMap<(&str, &str), Vec<&Need>> = BTreeMap::new();
        for project in projects {
            for need in project.needs.iter().flatten() {
                if kinds.contains(&need.kind) && need.on != project.name && names.contains(need.on.as_str()) {
                    needs.entry((&project.name, &need.on)).or_default().push(need);
                }
            }
        }
        let mut depth = HashMap::new();
        let shown: BTreeSet<&str> = needs.keys().flat_map(|(from, to)| [*from, *to]).collect();
        for name in &shown {
            settle(name, &needs, &mut vec![name], &mut depth);
        }
        let users = |name: &str| needs.keys().filter(|(_, to)| *to == name).count();
        let mut rows: BTreeMap<usize, Vec<&str>> = BTreeMap::new();
        for name in shown {
            rows.entry(depth.get(name).copied().unwrap_or(0)).or_default().push(name);
        }
        let in_row = |mut row: Vec<&str>| {
            row.sort_by(|one, other| users(other).cmp(&users(one)).then_with(|| one.cmp(other)));
            row.into_iter().map(str::to_owned).collect()
        };
        Graph {
            rows: rows.into_values().map(in_row).collect(),
            edges: needs
                .iter()
                .map(|((from, to), needs)| GraphEdge {
                    from: (*from).to_owned(),
                    to: (*to).to_owned(),
                    kinds: KINDS.into_iter().filter(|kind| needs.iter().any(|need| need.kind == *kind)).collect(),
                    is_behind: needs.iter().any(|need| need.is_behind),
                })
                .collect(),
        }
    }
}

fn settle<'a>(
    name: &'a str,
    needs: &BTreeMap<(&'a str, &'a str), Vec<&Need>>,
    above: &mut Vec<&'a str>,
    depth: &mut HashMap<&'a str, usize>,
) -> usize {
    if let Some(known) = depth.get(name) {
        return *known;
    }
    let mut found = 0;
    for (_, to) in needs.keys().filter(|(from, _)| *from == name) {
        // Two that use each other end here.
        if above.contains(to) {
            continue;
        }
        above.push(to);
        found = found.max(settle(to, needs, above, depth) + 1);
        above.pop();
    }
    depth.insert(name, found);
    found
}
