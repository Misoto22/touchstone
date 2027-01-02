//! One line for each MCP server and each skill, out of what all machines and the shared list say.
use std::collections::{BTreeMap, HashMap};

use super::Settle;
use crate::wire::basic::Whole;
use crate::wire::kit::{Kit, KitAbout, KitFound, KitFoundSkill, KitKind, KitMachine, KitSwitches, McpServer};

impl Settle for Kit {}

/// For whom it is looked at. Empty: everywhere.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitScope {
    pub project: String,
    pub machine: String,
    pub provider: String,
    /// What is chosen for one session alone.
    pub own: Option<KitSwitches>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum KitState {
    /// Nobody has started it yet.
    Unknown,
    Ready,
    /// Its owner has to sign in, with the program that has it.
    SignIn,
    /// A variable is not laid down on a machine.
    Missing,
    /// Something of its owner has the same name there, and stays.
    Own,
    Failed,
}

/// Where something is, and how it stands there.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitPlace {
    pub machine: String,
    pub provider: String,
    pub state: KitState,
    /// What is missing there.
    pub missing: Vec<String>,
    /// Why it could not be put there, in the words of its program.
    pub problem: String,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitServer {
    pub name: String,
    /// Each name by which a program knows it, as a switch has to say it.
    pub names: Vec<String>,
    /// As people say it.
    pub title: String,
    /// A PNG, by its address or as it is. Empty: none.
    pub icon: String,
    /// It came with the account of its owner, and brings their login along.
    pub is_connector: bool,
    pub tools: Whole,
    /// Skills that it brings along.
    pub skills: Vec<KitAbout>,
    pub line: String,
    pub is_remote: bool,
    /// It is in the shared list.
    pub shared: Option<McpServer>,
    /// What the shared list would take over. Nil where it is there, or cannot be.
    pub offer: Option<McpServer>,
    pub places: Vec<KitPlace>,
    /// The worst of its places, which its owner can do something about.
    pub state: KitState,
    pub providers: Vec<String>,
    pub uses: Option<Whole>,
    pub last: Option<f64>,
    pub is_on: bool,
    /// Switched in this very place, and not further out.
    pub is_own: bool,
    /// How it would be without a switch in this place.
    pub is_on_else: bool,
    /// Its own program has it switched off, which no switch here changes.
    pub is_off: bool,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitSkill {
    pub name: String,
    pub about: String,
    pub machines: Vec<String>,
    pub providers: Vec<String>,
    /// It is kept for all machines and programs.
    pub is_shared: bool,
    /// Where it can be taken from to be kept for all. Empty: it is, or something else keeps it.
    pub source: String,
    /// Machines on which something else of that name stays, or on which somebody wrote on.
    pub differs: Vec<String>,
    /// Its folders on one machine are not the same.
    pub has_versions: bool,
    /// The folder from which something else keeps it up to date.
    pub kept_by: String,
    pub uses: Option<Whole>,
    pub last: Option<f64>,
    pub is_on: bool,
    pub is_own: bool,
    pub is_on_else: bool,
    pub is_off: bool,
}

/// All of it as one page shows it.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitView {
    pub servers: Vec<KitServer>,
    pub skills: Vec<KitSkill>,
    /// Skills that are on and were not used in 90 days. Empty as long as something is still counted.
    pub unused: Vec<String>,
    /// Skills that could be kept for all and are not, each with a machine that has it.
    pub loose: Vec<KitTake>,
}

/// Skills of one machine.
#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct KitTake {
    pub machine: String,
    pub names: Vec<String>,
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn kit_view(kit: &Kit, scope: KitScope) -> KitView {
    let machines: Vec<&KitMachine> =
        kit.machines.iter().filter(|it| scope.machine.is_empty() || it.machine == scope.machine).collect();
    let fits = |provider: &str| scope.provider.is_empty() || provider == scope.provider;
    let on = Reach::new(kit, &scope);

    let mut found: BTreeMap<String, Vec<(&KitMachine, &KitFound)>> = BTreeMap::new();
    for machine in &machines {
        for each in machine.servers.iter().filter(|it| fits(&it.provider)) {
            found.entry(each.name.clone()).or_default().push((machine, each));
        }
    }
    let shared = kit.servers.iter().map(|it| {
        let mut own = found.remove(&it.name).unwrap_or_default();
        // The same one with the login of the account is no second one.
        let is_it = |name: &String, own: &mut Vec<(&KitMachine, &KitFound)>| {
            name.starts_with(ACCOUNT) && !it.url.is_empty() && own.iter().any(|(_, each)| each.line == it.url)
        };
        own.extend(found.extract_if(.., is_it).flat_map(|(_, own)| own));
        server(&it.name, Some(it), &own, &machines, &scope.provider, &on)
    });
    let mut servers: Vec<KitServer> = shared.collect();
    servers.extend(found.iter().map(|(name, own)| server(name, None, own, &machines, &scope.provider, &on)));

    let mut skills: BTreeMap<String, Vec<(&KitMachine, &KitFoundSkill)>> = BTreeMap::new();
    for machine in &machines {
        for each in machine.skills.iter().filter(|it| it.providers.iter().any(|it| fits(it))) {
            skills.entry(each.name.clone()).or_default().push((machine, each));
        }
    }
    for each in &kit.skills {
        skills.entry(each.name.clone()).or_default();
    }
    let skills: Vec<KitSkill> =
        skills.into_iter().map(|(name, there)| skill(name, &there, kit, &machines, &on)).collect();
    let mut loose: BTreeMap<String, Vec<String>> = BTreeMap::new();
    for each in skills.iter().filter(|it| !it.source.is_empty() && !it.has_versions) {
        loose.entry(each.source.clone()).or_default().push(each.name.clone());
    }
    let loose = loose.into_iter().map(|(machine, names)| KitTake { machine, names }).collect();
    let is_counted = machines.iter().all(|it| !it.is_asked || it.is_counted);
    let idle = |it: &&KitSkill| it.is_on && !it.is_off && it.uses == Some(Whole(0));
    let unused = if is_counted { skills.iter().filter(idle).map(|it| it.name.clone()).collect() } else { vec![] };
    KitView { servers, skills, unused, loose }
}

/// The switches from the outside in: everywhere, in the project, in the session.
struct Reach<'a> {
    layers: Vec<&'a KitSwitches>,
    /// The one that a switch on this page turns.
    here: Option<&'a KitSwitches>,
}

impl<'a> Reach<'a> {
    fn new(kit: &'a Kit, scope: &'a KitScope) -> Self {
        let project = kit.projects.get(&scope.project);
        let layers = [Some(&kit.usual), project, scope.own.as_ref()].into_iter().flatten().collect();
        let here = match (&scope.own, scope.project.is_empty()) {
            (Some(own), _) => Some(own),
            (None, false) => project,
            (None, true) => Some(&kit.usual),
        };
        Reach { layers, here }
    }

    fn of(all: &KitSwitches, kind: KitKind) -> &HashMap<String, bool> {
        match kind {
            KitKind::Servers => &all.servers,
            KitKind::Skills => &all.skills,
        }
    }

    fn is_on(&self, kind: KitKind, name: &str) -> bool {
        self.layers.iter().rev().find_map(|it| Self::of(it, kind).get(name)).copied().unwrap_or(true)
    }

    fn is_on_else(&self, kind: KitKind, name: &str) -> bool {
        let here = self.here.map(std::ptr::from_ref);
        let outer = self.layers.iter().rev().filter(|it| here != Some(std::ptr::from_ref(**it)));
        outer.into_iter().find_map(|it| Self::of(it, kind).get(name)).copied().unwrap_or(true)
    }

    fn is_own(&self, kind: KitKind, name: &str) -> bool {
        self.here.is_some_and(|it| Self::of(it, kind).contains_key(name))
    }
}

fn server(
    name: &str,
    shared: Option<&McpServer>,
    own: &[(&KitMachine, &KitFound)],
    machines: &[&KitMachine],
    provider: &str,
    on: &Reach,
) -> KitServer {
    let mut places: Vec<KitPlace> = own
        .iter()
        .map(|(machine, it)| KitPlace {
            machine: machine.machine.clone(),
            provider: it.provider.clone(),
            state: state(&it.state),
            missing: vec![],
            problem: String::new(),
        })
        .collect();
    if let Some(it) = shared {
        let wants: Vec<&String> = it.variables.iter().chain([&it.bearer]).filter(|it| !it.is_empty()).collect();
        for machine in machines.iter().filter(|it| it.is_asked) {
            for each in SHARING.iter().filter(|it| provider.is_empty() || **it == provider) {
                // A program that has one of this name keeps its own.
                if places.iter().any(|it| it.machine == machine.machine && it.provider == *each) {
                    continue;
                }
                let missing: Vec<String> = machine.missing.iter().filter(|it| wants.contains(it)).cloned().collect();
                let known = if *each == "claude" { machine.states.get(name).map_or("", String::as_str) } else { "" };
                let state = if missing.is_empty() { state(known) } else { KitState::Missing };
                places.push(KitPlace {
                    machine: machine.machine.clone(),
                    provider: (*each).into(),
                    state,
                    missing,
                    problem: String::new(),
                });
            }
        }
    }
    if shared.is_some() {
        for place in &mut places {
            let told = machines.iter().filter(|it| it.machine == place.machine).flat_map(|it| &it.laid.servers);
            for it in told.filter(|it| it.name == name && it.provider == place.provider) {
                match it.state.as_str() {
                    "own" => place.state = KitState::Own,
                    "failed" => (place.state, place.problem) = (KitState::Failed, it.problem.clone()),
                    _ => {}
                }
            }
        }
    }
    let first = own.first().map(|(_, it)| *it);
    let of = |text: fn(&KitFound) -> &str| {
        own.iter().map(|(_, it)| text(it)).find(|it| !it.is_empty()).unwrap_or_default().to_owned()
    };
    let connector = own.iter().find_map(|(_, it)| it.name.strip_prefix(ACCOUNT));
    let mut names = vec![name.to_owned()];
    for (_, each) in own {
        if !names.contains(&each.name) {
            names.push(each.name.clone());
        }
    }
    let mut skills: Vec<KitAbout> = vec![];
    for each in own.iter().flat_map(|(_, it)| &it.skills) {
        match skills.iter_mut().find(|it| it.name == each.name) {
            Some(it) if it.about.is_empty() => it.about.clone_from(&each.about),
            Some(_) => {}
            None => skills.push(each.clone()),
        }
    }
    let (line, is_remote) = match shared {
        Some(it) if it.url.is_empty() => (command_line(it), false),
        Some(it) => (it.url.clone(), true),
        None => first.map_or_else(Default::default, |it| (it.line.clone(), it.is_remote)),
    };
    let counted = own.iter().map(|(_, it)| (it.uses, it.last));
    let (uses, last) = used(counted);
    KitServer {
        name: name.into(),
        names,
        title: connector.unwrap_or(name).into(),
        icon: of(|it| &it.icon),
        is_connector: connector.is_some(),
        tools: own.iter().map(|(_, it)| it.tools).max_by_key(|it| it.0).unwrap_or_default(),
        skills,
        line,
        is_remote,
        shared: shared.cloned(),
        offer: if shared.is_none() { first.and_then(offer) } else { None },
        state: places.iter().map(|it| it.state).max_by_key(|it| weight(*it)).unwrap_or(KitState::Unknown),
        providers: providers(places.iter().map(|it| it.provider.as_str())),
        places,
        uses,
        last,
        is_on: on.is_on(KitKind::Servers, name),
        is_own: on.is_own(KitKind::Servers, name),
        is_on_else: on.is_on_else(KitKind::Servers, name),
        is_off: !own.is_empty() && shared.is_none() && own.iter().all(|(_, it)| it.is_off),
    }
}

/// What Claude Code puts before the names of connectors.
const ACCOUNT: &str = "claude.ai ";

/// The programs whose sessions are given the shared list.
const SHARING: [&str; 2] = ["claude", "codex"];

/// What can be taken over as it stands. A login that only its own program has cannot.
fn offer(it: &KitFound) -> Option<McpServer> {
    // A connector is known by its address, at which others sign in by themselves.
    let name = match it.name.strip_prefix(ACCOUNT) {
        Some(name) => name.to_lowercase().split_whitespace().collect::<Vec<_>>().join("-"),
        None => it.name.clone(),
    };
    let is_plain = name.starts_with(|it: char| it.is_ascii_alphabetic())
        && name.len() <= 48
        && name.chars().all(|it| it.is_ascii_alphanumeric() || "_-".contains(it));
    let is_known = it.is_whole && !it.line.is_empty() && (!it.has_login || !it.bearer.is_empty());
    (is_plain && is_known).then(|| McpServer {
        name,
        command: it.command.clone(),
        args: it.args.clone(),
        url: if it.is_remote { it.line.clone() } else { String::new() },
        variables: if it.is_remote { vec![] } else { it.variables.clone() },
        bearer: it.bearer.clone(),
    })
}

fn skill(
    name: String,
    there: &[(&KitMachine, &KitFoundSkill)],
    kit: &Kit,
    machines: &[&KitMachine],
    on: &Reach,
) -> KitSkill {
    let shared = kit.skills.iter().find(|it| it.name == name);
    let kept_by = there.iter().map(|(_, it)| it.kept_by.as_str()).find(|it| !it.is_empty()).unwrap_or_default();
    let has_versions = there.iter().any(|(_, it)| it.versions.0 > 1);
    let is_loose = shared.is_none() && kept_by.is_empty();
    let stays = |it: &&&KitMachine| it.laid.skills.get(&name).is_some_and(|it| it != "laid");
    let (uses, last) = used(there.iter().map(|(_, it)| (it.uses, it.last)));
    KitSkill {
        about: shared
            .map(|it| it.about.as_str())
            .into_iter()
            .chain(there.iter().map(|(_, it)| it.about.as_str()))
            .find(|it| !it.is_empty())
            .unwrap_or_default()
            .into(),
        is_shared: shared.is_some(),
        source: there.first().filter(|_| is_loose).map(|(it, _)| it.machine.clone()).unwrap_or_default(),
        differs: machines.iter().filter(stays).map(|it| it.machine.clone()).collect(),
        has_versions: shared.is_none() && has_versions,
        kept_by: if shared.is_none() { kept_by.into() } else { String::new() },
        machines: there.iter().map(|(it, _)| it.machine.clone()).collect(),
        providers: providers(there.iter().flat_map(|(_, it)| it.providers.iter().map(String::as_str))),
        uses,
        last,
        is_on: on.is_on(KitKind::Skills, &name),
        is_own: on.is_own(KitKind::Skills, &name),
        is_on_else: on.is_on_else(KitKind::Skills, &name),
        is_off: !there.is_empty() && there.iter().all(|(_, it)| it.is_off),
        name,
    }
}

fn used(all: impl Iterator<Item = (Option<Whole>, Option<f64>)>) -> (Option<Whole>, Option<f64>) {
    all.fold((None, None), |(uses, last), (more, later)| {
        let sum = match (uses, more) {
            (Some(Whole(one)), Some(Whole(other))) => Some(Whole(one + other)),
            (one, other) => one.or(other),
        };
        (sum, [last, later].into_iter().flatten().reduce(f64::max))
    })
}

fn providers<'a>(all: impl Iterator<Item = &'a str>) -> Vec<String> {
    let mut found: Vec<String> = vec![];
    for each in all {
        if !found.iter().any(|it| it == each) {
            found.push(each.into());
        }
    }
    found.sort();
    found
}

/// In the words of Claude Code.
fn state(said: &str) -> KitState {
    match said {
        "connected" => KitState::Ready,
        "needs-auth" => KitState::SignIn,
        "failed" => KitState::Failed,
        _ => KitState::Unknown,
    }
}

fn weight(it: KitState) -> u8 {
    match it {
        KitState::Unknown => 0,
        KitState::Ready => 1,
        KitState::SignIn => 2,
        KitState::Missing => 3,
        KitState::Own => 4,
        KitState::Failed => 5,
    }
}

/// The command of a server as one would write it in a terminal.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn command_line(server: &McpServer) -> String {
    let all = std::iter::once(&server.command).chain(&server.args).filter(|it| !it.is_empty());
    let quoted = all.map(|it| {
        let is_plain = !it.contains(|it: char| it.is_whitespace() || "\"'\\".contains(it));
        if is_plain { it.clone() } else { format!("'{}'", it.replace('\'', "'\\''")) }
    });
    quoted.collect::<Vec<_>>().join(" ")
}

/// A line as it is written in a terminal, in its words. Nothing in it is filled in. Nil where a quote is left open.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn command_words(line: &str) -> Option<Vec<String>> {
    let (mut words, mut word, mut quote) = (vec![], None::<String>, None::<char>);
    let mut signs = line.chars();
    while let Some(sign) = signs.next() {
        match (quote, sign) {
            (Some(open), it) if it == open => quote = None,
            (Some('\''), it) => word.get_or_insert_default().push(it),
            (_, '\\') => word.get_or_insert_default().push(signs.next()?),
            (Some(_), it) => word.get_or_insert_default().push(it),
            (None, '"' | '\'') => {
                quote = Some(sign);
                word.get_or_insert_default();
            }
            (None, it) if it.is_whitespace() => words.extend(word.take()),
            (None, it) => word.get_or_insert_default().push(it),
        }
    }
    words.extend(word);
    quote.is_none().then_some(words)
}
