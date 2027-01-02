use serde::{Deserialize, Serialize};
use serde_json::json;

use crate::http::{Reply, Request, part, repository};
use crate::trouble::{Trouble, read};
use crate::wire::automations::AutomationPlan;
use crate::wire::basic::Whole;
use crate::wire::control::SimulatorWish;
use crate::wire::conventions::{Rules, RunnersChange};
use crate::wire::kit::{KitKind, McpServer};
use crate::wire::models::Choice;
use crate::wire::outside::Belonging;
use crate::wire::projects::{CiDeploy, CiHelpAsked, ProjectShelf};
use crate::wire::pulls::PullManner;
use crate::wire::sessions::{Manner, Opened, Opening, TalkKey, TalkVerdict};
use crate::wire::studios::PictureWish;

/// Something the owner wants done.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum Deed {
    /// Asks for something in words, or with empty ones for one run of an agent.
    SetTask {
        repository: String,
        text: String,
        agent: String,
    },
    /// Takes back a task that no run has begun with.
    WithdrawTask {
        repository: String,
        task: String,
    },
    /// Keeps the project with the main ones, aside, or out of sight.
    PlaceProject {
        project: String,
        shelf: ProjectShelf,
    },
    /// A new repository at GitHub. Without an owner it is for whoever is signed in there.
    FoundProject {
        name: String,
        owner: String,
        description: String,
        is_private: bool,
    },
    AddSubject {
        repository: String,
        agent: String,
        title: String,
        focus: String,
    },
    TurnSubject {
        repository: String,
        agent: String,
        subject: String,
        is_on: bool,
    },
    RemoveSubject {
        repository: String,
        agent: String,
        subject: String,
    },
    /// Without a picture, back to the one in the repository.
    SetIcon {
        name: String,
        png: Option<Vec<u8>>,
    },

    TellSimulator {
        simulator: String,
        wish: SimulatorWish,
    },
    CreateSimulator {
        name: String,
        model: String,
        system: String,
    },
    Build {
        app: String,
        simulator: String,
    },
    FindApps,
    Survey {
        machine: String,
    },
    /// Without a name, all of that source.
    Update {
        machine: String,
        source: String,
        name: String,
    },
    Restart {
        machine: String,
    },
    /// Removes worktrees in which nothing is that is not elsewhere too, and their branches where those went in.
    PutTreesAway {
        machine: String,
        folders: Vec<String>,
    },
    Stop {
        job: String,
    },
    /// What the page said that a job asked to have opened.
    Answer {
        job: String,
        text: String,
    },
    Program {
        machine: String,
        provider: String,
        deed: ProgramDeed,
        account: String,
    },
    /// Who works on a machine where nothing else was chosen.
    SetUsual {
        machine: String,
        manner: Manner,
    },

    UseAccount {
        provider: String,
        account: String,
    },
    /// Room for another Claude account.
    AddAccount {
        name: String,
    },
    /// An empty name takes the given one away.
    NameAccount {
        provider: String,
        machine: String,
        account: String,
        name: String,
    },
    /// Without a choice, the role goes back to what the project's own settings say.
    GiveRole {
        repository: String,
        role: String,
        choice: Option<Choice>,
    },

    Begin {
        machine: String,
        opening: Opening,
    },
    /// Brings a file there, for what will be said.
    SendAlong {
        name: String,
        data: Vec<u8>,
    },
    Say {
        to: TalkKey,
        opening: Opening,
    },
    /// Somebody is about to say something: what will hear it is started, so that it answers at once.
    Ready {
        machine: String,
        /// None: a new one.
        to: Option<TalkKey>,
        opening: Opening,
    },
    Halt {
        talk: TalkKey,
    },
    /// Answers what it asked.
    Decide {
        talk: TalkKey,
        verdict: TalkVerdict,
    },
    /// Puts it away, or brings it back. Nothing of it is removed.
    Archive {
        talk: TalkKey,
        away: bool,
    },
    /// Finds a name for it by the rules, from what was written there.
    NameAgain {
        talk: TalkKey,
    },
    Label {
        talk: TalkKey,
        name: String,
        is_pinned: bool,
        category: String,
    },
    TakeBack {
        number: Whole,
    },
    /// Has the agent of a session open a pull request.
    CreatePull {
        talk: TalkKey,
        manner: PullManner,
    },
    /// Has it mend what is wrong with the one that is there.
    MendPull {
        talk: TalkKey,
        manner: PullManner,
    },
    /// Merges it, as long as it is still at this commit.
    MergePull {
        talk: TalkKey,
        head: String,
    },
    /// Has an agent mend a failure, look through the CI or set up what is missing.
    AskHelper {
        repository: String,
        asked: CiHelpAsked,
    },
    /// Brings a version out. Once, and never again by itself.
    Deploy {
        repository: String,
        asked: CiDeploy,
    },
    /// Begins a run again, all of it or only what failed.
    RunAgain {
        repository: String,
        run: Whole,
        is_all: bool,
    },
    CancelRun {
        repository: String,
        run: Whole,
    },
    /// Says yes or no to environments that a run waits for.
    AnswerRun {
        repository: String,
        run: Whole,
        environments: Vec<String>,
        is_yes: bool,
    },
    /// Writes an automation, or with an empty id a new one.
    KeepAutomation {
        id: String,
        plan: AutomationPlan,
    },
    TurnAutomation {
        id: String,
        is_on: bool,
    },
    /// Now, whatever its condition says.
    RunAutomation {
        id: String,
    },
    /// The sessions it began stay.
    RemoveAutomation {
        id: String,
    },
    /// Lets nothing more through between two sessions, or lets them write again.
    StopMail {
        pair: String,
        is_stopped: bool,
    },
    /// Changes something that waits. What is not named stays as it is.
    Rewrite {
        number: Whole,
        text: Option<String>,
        /// How many wait for the same session before it.
        place: Option<Whole>,
        /// Into what the session does now, and before all others.
        now: bool,
    },
    /// Lets an earlier version of a Worker run again, as long as the one that was seen still does.
    ReturnWorker {
        id: String,
        version: String,
        instead_of: String,
    },
    /// Has everything fetched anew that Cloudflare keeps of a site.
    PurgeSite {
        id: String,
    },
    /// Without words, for a new report.
    AskSteward {
        project: String,
        text: String,
        language: String,
    },
    CarryOut {
        project: String,
        order: Whole,
    },

    /// Has pictures made.
    Draw {
        studio: String,
        wish: PictureWish,
    },
    /// Once more as it was, from the same seed or another one.
    DrawAgain {
        studio: String,
        work: String,
        is_same: bool,
        agreed: bool,
        cost: Option<f64>,
    },
    StopDrawing {
        studio: String,
        work: String,
    },
    /// Before all others that wait.
    DrawFirst {
        studio: String,
        work: String,
    },
    /// Takes a language model into the memory of its machine, or out of it.
    HoldModel {
        machine: String,
        url: String,
        model: String,
        is_loaded: bool,
    },
    /// Gives the service the key of a provider, and where it answers if that is the owner's choice.
    SetUp {
        provider: String,
        key: String,
        address: String,
    },
    /// Forgets its key.
    TakeSetupAway {
        provider: String,
    },

    Belongs {
        belonging: Belonging,
    },
    ChangeRunners {
        change: RunnersChange,
    },
    /// Without rules, they are given up again. With an empty project, those of all.
    KeepRules {
        project: String,
        rules: Option<Rules>,
    },
    /// Puts a server into the list that all share, or changes the one that was called `was`.
    PutServer {
        server: McpServer,
        was: String,
    },
    RemoveServer {
        name: String,
    },
    /// Keep the skills that a machine has for all of them.
    TakeSkills {
        machine: String,
        names: Vec<String>,
    },
    /// What this machine has of its own gives way to what is kept for all.
    ReplaceKit {
        machine: String,
        names: Vec<String>,
    },
    LeaveSkills {
        names: Vec<String>,
    },
    /// Ask all machines again.
    LookAtKit,
    /// Everywhere, or in one project. Without `is_on`, it is there as it is elsewhere.
    TurnKit {
        kind: KitKind,
        names: Vec<String>,
        is_on: Option<bool>,
        project: String,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
#[serde(rename_all = "snake_case")]
pub enum ProgramDeed {
    Install,
    Update,
    SignIn,
    SignOut,
}

/// Where everything about a session is.
pub(crate) fn talk(key: &TalkKey) -> String {
    format!("v1/sessions/{}/{}/{}", part(&key.machine), part(&key.provider), part(&key.id))
}

fn made(studio: &str, work: &str, what: &str) -> String {
    format!("v1/pictures/{}/{}/{what}", part(studio), part(work))
}

/// A wish as the service takes it, which counts its seed.
#[derive(Serialize)]
struct Drawing {
    #[serde(flatten)]
    wish: PictureWish,
    seed: Option<u64>,
}

impl Drawing {
    fn of(wish: PictureWish) -> Self {
        let seed = wish.seed.as_deref().and_then(|it| it.parse().ok());
        Drawing { wish: PictureWish { seed: None, ..wish }, seed }
    }
}

fn sent(method: &str, path: String, body: impl Serialize) -> Request {
    // Nothing that is sent has a key that is no text, which is all that could go wrong.
    Request::send(method, path, serde_json::to_vec(&body).unwrap_or_default(), "application/json")
}

fn post(path: String, body: impl Serialize) -> Request {
    sent("POST", path, body)
}

fn bare(method: &str, path: String) -> Request {
    sent(method, path, json!({}))
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn deed_request(deed: Deed) -> Request {
    let subjects =
        |place: &str, agent: &str| format!("v1/repositories/{}/agents/{}/subjects", repository(place), part(agent));
    let machine = |machine: &str, what: &str| format!("v1/control/machines/{}/{what}", part(machine));
    const BYTES: &str = "application/octet-stream";
    match deed {
        Deed::SetTask { repository: place, text, agent } => {
            post(format!("v1/repositories/{}/tasks", repository(&place)), json!({"text": text, "agent": agent}))
        }
        Deed::WithdrawTask { repository: place, task } => {
            bare("DELETE", format!("v1/repositories/{}/tasks/{}", repository(&place), part(&task)))
        }
        Deed::PlaceProject { project, shelf } => {
            post(format!("v1/projects/{}/shelf", part(&project)), json!({"shelf": shelf}))
        }
        Deed::FoundProject { name, owner, description, is_private } => post(
            "v1/projects".into(),
            json!({"name": name, "owner": owner, "description": description, "is_private": is_private}),
        ),
        Deed::AddSubject { repository, agent, title, focus } => {
            post(subjects(&repository, &agent), json!({"title": title, "focus": focus}))
        }
        Deed::TurnSubject { repository, agent, subject, is_on } => {
            post(format!("{}/{}", subjects(&repository, &agent), part(&subject)), json!({"is_on": is_on}))
        }
        Deed::RemoveSubject { repository, agent, subject } => {
            bare("DELETE", format!("{}/{}", subjects(&repository, &agent), part(&subject)))
        }
        Deed::SetIcon { name, png: Some(png) } => Request::send("PUT", format!("v1/icons/{}", part(&name)), png, BYTES),
        Deed::SetIcon { name, png: None } => bare("DELETE", format!("v1/icons/{}", part(&name))),

        Deed::TellSimulator { simulator, wish } => {
            post(format!("v1/control/simulators/{}/{}", part(&simulator), part(&wish.action)), wish)
        }
        Deed::CreateSimulator { name, model, system } => {
            post("v1/control/simulators".into(), json!({"name": name, "model": model, "system": system}))
        }
        Deed::Build { app, simulator } => post("v1/control/builds".into(), json!({"app": app, "simulator": simulator})),
        Deed::FindApps => bare("POST", "v1/control/apps".into()),
        Deed::Survey { machine: id } => bare("POST", machine(&id, "survey")),
        Deed::Update { machine: id, source, name } => {
            post(machine(&id, "updates"), json!({"source": source, "name": name}))
        }
        Deed::Restart { machine: id } => bare("POST", machine(&id, "restart")),
        Deed::PutTreesAway { machine: id, folders } => post(machine(&id, "trees/away"), json!({"folders": folders})),
        Deed::Stop { job } => bare("DELETE", format!("v1/control/jobs/{}", part(&job))),
        Deed::Answer { job, text } => post(format!("v1/control/jobs/{}/answer", part(&job)), json!({"text": text})),
        Deed::Program { machine: id, provider, deed, account } => {
            post(machine(&id, &format!("programs/{}", part(&provider))), json!({"deed": deed, "account": account}))
        }
        Deed::SetUsual { machine: id, manner } => post(machine(&id, "usual"), manner),

        Deed::UseAccount { provider, account } => {
            post(format!("v1/models/{}/account", part(&provider)), json!({"account": account}))
        }
        Deed::AddAccount { name } => post("v1/models/claude/accounts".into(), json!({"name": name})),
        Deed::NameAccount { provider, machine, account, name } => post(
            format!("v1/models/{}/name", part(&provider)),
            json!({"machine": machine, "account": account, "name": name}),
        ),
        Deed::GiveRole { repository: place, role, choice } => {
            let path = format!("v1/repositories/{}/models/{}", repository(&place), part(&role));
            choice.map_or_else(|| bare("DELETE", path.clone()), |choice| post(path.clone(), choice))
        }

        Deed::Begin { machine, opening } => post(format!("v1/sessions/{}", part(&machine)), opening),
        Deed::SendAlong { name, data } => Request::send("POST", format!("v1/sent?name={}", part(&name)), data, BYTES),
        Deed::Say { to, opening } => post(talk(&to), opening),
        Deed::Ready { machine, to, opening } => {
            #[derive(Serialize)]
            struct Ready {
                #[serde(flatten)]
                opening: Opening,
                ready: bool,
            }
            let path = to.map_or_else(|| format!("v1/sessions/{}", part(&machine)), |key| talk(&key));
            post(path, Ready { opening: Opening { text: String::new(), ..opening }, ready: true })
        }
        Deed::Halt { talk: key } => bare("POST", format!("{}/stop", talk(&key))),
        Deed::Decide { talk: key, verdict } => post(format!("{}/answers", talk(&key)), verdict),
        Deed::Archive { talk: key, away } => {
            bare(if away { "PUT" } else { "DELETE" }, format!("{}/archive", talk(&key)))
        }
        Deed::Label { talk: key, name, is_pinned, category } => sent(
            "PUT",
            format!("{}/label", talk(&key)),
            json!({"label": name, "is_pinned": is_pinned, "category": category}),
        ),
        Deed::NameAgain { talk: key } => bare("POST", format!("{}/name", talk(&key))),
        Deed::TakeBack { number } => bare("DELETE", format!("v1/sessions/waiting/{}", number.0)),
        Deed::CreatePull { talk: key, manner } => post(format!("{}/pull", talk(&key)), manner),
        Deed::MendPull { talk: key, manner } => post(format!("{}/pull/mend", talk(&key)), manner),
        Deed::MergePull { talk: key, head } => post(format!("{}/pull/merge", talk(&key)), json!({"head": head})),
        Deed::AskHelper { repository: place, asked } => {
            post(format!("v1/repositories/{}/helpers", repository(&place)), asked)
        }
        Deed::Deploy { repository: place, asked } => {
            post(format!("v1/repositories/{}/deploys", repository(&place)), asked)
        }
        Deed::RunAgain { repository: place, run, is_all } => {
            bare("POST", run_path(&place, run, if is_all { "all" } else { "failed" }))
        }
        Deed::CancelRun { repository: place, run } => bare("POST", run_path(&place, run, "cancel")),
        Deed::AnswerRun { repository: place, run, environments, is_yes } => {
            post(run_path(&place, run, "approval"), json!({"environments": environments, "is_yes": is_yes}))
        }
        Deed::KeepAutomation { id, plan } if id.is_empty() => post("v1/automations".into(), plan),
        Deed::KeepAutomation { id, plan } => sent("PUT", format!("v1/automations/{}", part(&id)), plan),
        Deed::TurnAutomation { id, is_on } => {
            bare(if is_on { "PUT" } else { "DELETE" }, format!("v1/automations/{}/on", part(&id)))
        }
        Deed::RunAutomation { id } => bare("POST", format!("v1/automations/{}/run", part(&id))),
        Deed::RemoveAutomation { id } => bare("DELETE", format!("v1/automations/{}", part(&id))),
        Deed::StopMail { pair, is_stopped } => {
            bare(if is_stopped { "PUT" } else { "DELETE" }, format!("v1/mail/{}/stop", part(&pair)))
        }
        Deed::Rewrite { number, text, place, now } => {
            sent("PUT", format!("v1/sessions/waiting/{}", number.0), json!({"text": text, "place": place, "now": now}))
        }
        Deed::ReturnWorker { id, version, instead_of } => post(
            format!("v1/cloudflare/workers/{}/version", part(&id)),
            json!({"version": version, "instead_of": instead_of}),
        ),
        Deed::PurgeSite { id } => bare("POST", format!("v1/cloudflare/sites/{}/purge", part(&id))),
        Deed::AskSteward { project, text, language } => {
            post(format!("v1/stewards/{}", part(&project)), json!({"text": text, "language": language}))
        }
        Deed::CarryOut { project, order } => bare("POST", format!("v1/stewards/{}/orders/{}", part(&project), order.0)),

        Deed::Draw { studio, wish } => post(format!("v1/pictures/{}", part(&studio)), Drawing::of(wish)),
        Deed::DrawAgain { studio, work, is_same, agreed, cost } => {
            post(made(&studio, &work, "again"), json!({"same": is_same, "agreed": agreed, "cost": cost}))
        }
        Deed::StopDrawing { studio, work } => bare("POST", made(&studio, &work, "stop")),
        Deed::DrawFirst { studio, work } => bare("POST", made(&studio, &work, "front")),
        Deed::HoldModel { machine: id, url, model, is_loaded } => {
            post(format!("v1/local/{}", part(&id)), json!({"url": url, "model": model, "load": is_loaded}))
        }
        Deed::SetUp { provider, key, address } => {
            post(format!("v1/setups/{}", part(&provider)), json!({"key": key, "address": address}))
        }
        Deed::TakeSetupAway { provider } => bare("DELETE", format!("v1/setups/{}", part(&provider))),

        Deed::Belongs { belonging } => post("v1/links".into(), belonging),
        Deed::ChangeRunners { change } => post("v1/ci".into(), change),
        Deed::KeepRules { project, rules } => {
            post("v1/conventions".into(), json!({"project": project, "rules": rules}))
        }
        Deed::PutServer { server, was } => post("v1/kit".into(), json!({"put": server, "was": was})),
        Deed::RemoveServer { name } => post("v1/kit".into(), json!({"remove": name})),
        Deed::TakeSkills { machine, names } => {
            post("v1/kit".into(), json!({"take": {"machine": machine, "names": names}}))
        }
        Deed::ReplaceKit { machine, names } => {
            post("v1/kit".into(), json!({"replace": {"machine": machine, "names": names}}))
        }
        Deed::LeaveSkills { names } => post("v1/kit".into(), json!({"leave": names})),
        Deed::LookAtKit => post("v1/kit".into(), json!({"look": true})),
        Deed::TurnKit { kind, names, is_on, project } => {
            post("v1/kit".into(), json!({"turn": {"kind": kind, "names": names, "on": is_on, "project": project}}))
        }
    }
}

/// What came of it, which only some deeds say.
#[derive(Debug, Clone, Default, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Done {
    /// Of the session or project that was begun, of the file that was sent, or of the account that was added.
    pub id: Option<String>,
    /// The number of what waits for its machine.
    pub waiting: Option<Whole>,
}

/// Whether it was taken. Whoever only refuses says why.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn deed_done(reply: Reply) -> Result<Done, Trouble> {
    #[derive(Deserialize)]
    struct Account {
        account: String,
    }
    match reply.status {
        200..=299 => {
            if let Ok(Account { account }) = read(&reply.body) {
                return Ok(Done { id: Some(account), waiting: None });
            }
            let opened = read::<Opened>(&reply.body).ok();
            Ok(opened.map_or_else(Done::default, |it| Done { id: it.id, waiting: it.waiting }))
        }
        status => match Trouble::of(&reply) {
            // Here only what it says counts: anything else is a service that is not there.
            Trouble::Told { problem } if status < 500 => Err(Trouble::Told { problem }),
            trouble @ (Trouble::Unnamed | Trouble::Refused) => {
                let told = Trouble::of(&Reply { status: 400, ..reply });
                Err(if matches!(told, Trouble::Told { .. }) { told } else { trouble })
            }
            _ => Err(Trouble::Away),
        },
    }
}

fn run_path(place: &str, run: Whole, deed: &str) -> String {
    format!("v1/repositories/{}/workflows/{}/{deed}", repository(place), run.0)
}
