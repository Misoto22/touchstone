use std::collections::HashMap;

use serde::Deserialize;

use crate::derive::Settle;
use crate::http::{Reply, Request, part, repository};
use crate::trouble::{Trouble, read};
use crate::wire::basic::Whole;
use crate::wire::changes::{Changes, Sought};
use crate::wire::control::{SimulatorApps, SimulatorInstalled, SimulatorSystem, SimulatorSystems};
use crate::wire::projects::{CiBetween, CiFinding, CiJobs, CiLog, CiOffer, CiSteps, CiWaiting};
use crate::wire::sessions::{Saying, SayingUse, TalkCommand, TalkKey, TalkPlan};

/// Something that one page asks for once.
#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum Question {
    /// What was said in a session: the latest, or what comes after or before a place in it.
    Saying {
        talk: TalkKey,
        after: Option<Whole>,
        before: Option<Whole>,
        /// Seconds that what comes after may take until there is some.
        wait: Option<u32>,
        /// As much of what was before as there is in one answer, for who needs all of it.
        is_far: bool,
    },
    /// What one tool did there, by the id that it has in what was said.
    Use {
        talk: TalkKey,
        r#use: String,
    },
    /// What the agent wants to do there.
    Tasks {
        talk: TalkKey,
    },
    /// A picture that came with what was said there, no wider than this where it can be made smaller.
    Said {
        talk: TalkKey,
        picture: String,
        width: Whole,
    },
    /// What is different in its folder: since its branch began, or only since the last commit.
    Changes {
        talk: TalkKey,
        is_last: bool,
    },
    /// The sessions in which these words were said.
    Seek {
        words: String,
    },
    /// What can be written after a `/` in a folder. With a session, as its account has it.
    Commands {
        machine: String,
        folder: String,
        session: String,
    },
    /// The files of a folder that are meant most likely by these letters.
    Files {
        machine: String,
        folder: String,
        words: String,
    },
    /// The jobs of a run on GitHub.
    Jobs {
        repository: String,
        run: Whole,
    },
    /// What one of them does, step by step.
    Steps {
        repository: String,
        run: Whole,
        job: Whole,
    },
    /// What it wrote: the end of what failed, or what comes before or after a line.
    JobLog {
        repository: String,
        run: Whole,
        job: Whole,
        before: Option<Whole>,
        after: Option<Whole>,
    },
    /// What an audit of the CI found, from the last words of its session.
    Findings {
        talk: TalkKey,
    },
    /// What can be deployed, where to, and how.
    Offer {
        repository: String,
    },
    /// What is in one version and not in another.
    Between {
        repository: String,
        base: String,
        head: String,
    },
    /// The environments that a run waits for a yes to.
    Waiting {
        repository: String,
        run: Whole,
    },
    /// What a new simulator can be made of.
    Systems,
    /// What is installed on a simulator.
    Apps {
        simulator: String,
    },
    /// Icons that the owner chose: by name, a word that changes with the picture.
    OwnIcons,
    OwnIcon {
        name: String,
    },
    Icon {
        repository: String,
    },
    /// What is on the screen of a simulator now, as a JPEG.
    Picture {
        simulator: String,
        width: Whole,
    },
    /// What is around the screen of a kind of simulator.
    Shell {
        model: String,
        mark: String,
    },
    /// Something that a studio made, whole or small.
    Made {
        studio: String,
        work: String,
        number: Whole,
        is_small: bool,
    },
    /// How a picture looks by now that is still being made.
    Look {
        studio: String,
        work: String,
    },
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn question_request(question: Question) -> Request {
    let wait = match &question {
        Question::Saying { after: Some(_), wait, .. } => *wait,
        _ => None,
    };
    let request = Request::get(match question {
        Question::Saying { talk, after, before, is_far, .. } => {
            let path = path(&talk);
            match (after, before) {
                (Some(after), _) => format!("{path}?after={}", after.0),
                (None, Some(before)) => format!("{path}?before={}{}", before.0, if is_far { "&far=1" } else { "" }),
                (None, None) => path,
            }
        }
        Question::Use { talk, r#use } => format!("{}/uses/{}", path(&talk), part(&r#use)),
        Question::Tasks { talk } => format!("{}/tasks", path(&talk)),
        Question::Said { talk, picture, width } => {
            format!("{}/pictures/{}?width={}", path(&talk), part(&picture), width.0)
        }
        Question::Changes { talk, is_last } => {
            format!("{}/changes?scope={}", path(&talk), if is_last { "last" } else { "all" })
        }
        Question::Seek { words } => format!("v1/sessions/found?words={}", part(&words)),
        Question::Commands { machine, folder, session } => {
            format!("v1/sessions/{}/commands?folder={}&session={}", part(&machine), part(&folder), part(&session))
        }
        Question::Files { machine, folder, words } => {
            format!("v1/sessions/{}/files?folder={}&words={}", part(&machine), part(&folder), part(&words))
        }
        Question::Jobs { repository: place, run } => {
            format!("v1/repositories/{}/workflows/{}/jobs", repository(&place), run.0)
        }
        Question::Steps { repository: place, run, job } => job_path(&place, run, job),
        Question::JobLog { repository: place, run, job, before, after } => {
            let path = format!("{}/log", job_path(&place, run, job));
            match (before, after) {
                (Some(before), _) => format!("{path}?before={}", before.0),
                (None, Some(after)) => format!("{path}?after={}", after.0),
                (None, None) => path,
            }
        }
        Question::Findings { talk } => {
            format!("v1/helpers/{}/{}/{}/findings", part(&talk.machine), part(&talk.provider), part(&talk.id))
        }
        Question::Offer { repository: place } => format!("v1/repositories/{}/deploys", repository(&place)),
        Question::Between { repository: place, base, head } => {
            format!("v1/repositories/{}/between?base={}&head={}", repository(&place), part(&base), part(&head))
        }
        Question::Waiting { repository: place, run } => {
            format!("v1/repositories/{}/workflows/{}/approval", repository(&place), run.0)
        }
        Question::Systems => "v1/control/systems".into(),
        Question::Apps { simulator } => format!("v1/control/simulators/{}/apps", part(&simulator)),
        Question::OwnIcons => "v1/icons".into(),
        Question::OwnIcon { name } => format!("v1/icons/{}", part(&name)),
        Question::Icon { repository: place } => {
            format!("v1/repositories/{}/icon", repository(&place))
        }
        Question::Picture { simulator, width } => {
            format!("v1/control/simulators/{}/picture?width={}", part(&simulator), width.0)
        }
        Question::Shell { model, mark } => {
            format!("v1/control/shells/{}?mark={}", part(&model), part(&mark))
        }
        Question::Made { studio, work, number, is_small } => {
            let small = if is_small { "?small=1" } else { "" };
            format!("v1/pictures/{}/{}/{}{small}", part(&studio), part(&work), number.0)
        }
        Question::Look { studio, work } => format!("v1/pictures/{}/{}/look", part(&studio), part(&work)),
    });
    match wait {
        Some(wait) => request.waiting(wait),
        None => request,
    }
}

fn path(talk: &TalkKey) -> String {
    format!("v1/sessions/{}/{}/{}", part(&talk.machine), part(&talk.provider), part(&talk.id))
}

fn job_path(place: &str, run: Whole, job: Whole) -> String {
    format!("v1/repositories/{}/workflows/{}/jobs/{}", repository(place), run.0, job.0)
}

fn told<Answer: serde::de::DeserializeOwned>(reply: &Reply) -> Result<Answer, Trouble> {
    if reply.status == 200 { read(&reply.body) } else { Err(Trouble::of(reply)) }
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_saying(reply: Reply) -> Result<Saying, Trouble> {
    told(&reply)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_use(reply: Reply) -> Result<SayingUse, Trouble> {
    told(&reply)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_tasks(reply: Reply) -> Result<TalkPlan, Trouble> {
    told(&reply)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_changes(reply: Reply) -> Result<Changes, Trouble> {
    told(&reply)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_sought(reply: Reply) -> Result<Sought, Trouble> {
    told(&reply)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_commands(reply: Reply) -> Result<Vec<TalkCommand>, Trouble> {
    #[derive(Deserialize)]
    struct Answer {
        commands: Vec<TalkCommand>,
    }
    Ok(told::<Answer>(&reply)?.commands)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_files(reply: Reply) -> Result<Vec<String>, Trouble> {
    #[derive(Deserialize)]
    struct Answer {
        files: Vec<String>,
    }
    Ok(told::<Answer>(&reply)?.files)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_jobs(reply: Reply) -> Result<CiJobs, Trouble> {
    let mut jobs: CiJobs = told(&reply)?;
    jobs.settle();
    Ok(jobs)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_steps(reply: Reply) -> Result<CiSteps, Trouble> {
    told(&reply)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_job_log(reply: Reply) -> Result<CiLog, Trouble> {
    told(&reply)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_findings(reply: Reply) -> Result<Vec<CiFinding>, Trouble> {
    #[derive(Deserialize)]
    struct Answer {
        findings: Vec<CiFinding>,
    }
    Ok(told::<Answer>(&reply)?.findings)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_offer(reply: Reply) -> Result<CiOffer, Trouble> {
    told(&reply)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_between(reply: Reply) -> Result<CiBetween, Trouble> {
    told(&reply)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_waiting(reply: Reply) -> Result<Vec<CiWaiting>, Trouble> {
    #[derive(Deserialize)]
    struct Answer {
        environments: Vec<CiWaiting>,
    }
    Ok(told::<Answer>(&reply)?.environments)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_systems(reply: Reply) -> Result<Vec<SimulatorSystem>, Trouble> {
    Ok(told::<SimulatorSystems>(&reply)?.systems)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_apps(reply: Reply) -> Result<Vec<SimulatorInstalled>, Trouble> {
    Ok(told::<SimulatorApps>(&reply)?.apps)
}

#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_own_icons(reply: Reply) -> Result<HashMap<String, String>, Trouble> {
    #[derive(Deserialize)]
    struct Answer {
        icons: HashMap<String, String>,
    }
    Ok(told::<Answer>(&reply)?.icons)
}

/// A picture, or nil where there is none.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn read_picture(reply: Reply) -> Result<Option<Vec<u8>>, Trouble> {
    match reply.status {
        200 => Ok(Some(reply.body)),
        404 => Ok(None),
        _ => Err(Trouble::of(&reply)),
    }
}
