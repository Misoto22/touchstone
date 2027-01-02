use touchstone_core::line::{
    FlowTold, Line, MacScreenTold, dictation_heard, flow_told, line_path, mac_screen_told, mac_screen_wish,
    terminal_has_ended,
};
use touchstone_core::wire::basic::Whole;
use touchstone_core::wire::control::MacScreenWish;
use touchstone_core::wire::sessions::TalkKey;

#[test]
fn a_line_is_opened_with_its_size() {
    let line = Line::Terminal { machine: "studio".into(), columns: Whole(80), rows: Whole(24) };
    assert_eq!(line_path(line), "v1/control/machines/studio/terminal?size=%7B%22columns%22%3A80%2C%22rows%22%3A24%7D");
}

#[test]
fn a_mac_tells_how_it_is_or_why_not() {
    let screen = r#"{"sees": true, "touches": true, "is_locked": false, "front": "Safari", "screens": []}"#;
    assert!(matches!(mac_screen_told(screen), Some(MacScreenTold::Screen(screen)) if screen.front == "Safari"));
    let refused = r#"{"problem": "nobody is signed in", "code": 201}"#;
    assert!(matches!(mac_screen_told(refused), Some(MacScreenTold::Refused(it)) if it.code == Some(Whole(201))));
    assert_eq!(mac_screen_told("?"), None);
}

#[test]
fn only_what_matters_for_a_wish_is_sent() {
    let wish = MacScreenWish { at: Some(vec![0.5, 0.25]), ..wish("tap") };
    assert_eq!(mac_screen_wish(&wish), r#"{"act":"tap","at":[0.5,0.25]}"#);
}

fn wish(act: &str) -> MacScreenWish {
    MacScreenWish { act: act.into(), ..Default::default() }
}

#[test]
fn a_shell_that_ended_says_so() {
    assert!(terminal_has_ended(r#"{"ended": 0}"#) && !terminal_has_ended("{}"));
}

#[test]
fn what_was_heard_may_still_change() {
    let heard = dictation_heard(r#"{"settled": "The cart", "live": "hangs", "is_settled": false}"#).unwrap();
    assert_eq!((heard.live.as_deref(), heard.is_settled, heard.problem), (Some("hangs"), Some(false), None));
}

#[test]
fn what_a_session_writes_is_put_together() {
    let talk = TalkKey { machine: "studio".into(), provider: "claude".into(), id: "s1".into() };
    assert_eq!(line_path(Line::Flow { talk, after: Whole(90) }), "v1/sessions/studio/claude/s1/flow?after=90");
    let flown = |told| match flow_told(told) {
        Some(FlowTold::Flown(it)) => it,
        other => panic!("{other:?}"),
    };
    let begun = flown(r#"{"id": 2, "from": 0, "text": "The c", "is_whole": false}"#);
    assert!(begun.is_first && !begun.is_whole);
    let ended = flown(r#"{"id": 2, "from": 5, "text": "art", "is_whole": true}"#);
    assert!(!ended.is_first && ended.is_whole);
    let read =
        r#"{"session": null, "items": [], "start": 90, "next": 120, "is_running": true, "problem": "", "asks": []}"#;
    assert!(matches!(flow_told(read), Some(FlowTold::Saying(it)) if it.next == Whole(120)));
    assert_eq!(flow_told("{}"), None);
}
