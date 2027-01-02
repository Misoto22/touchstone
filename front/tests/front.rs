//! The whole process with something in the place of Python behind it, asked as an app would ask.

use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, ExitStatus};
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::{Duration, Instant};

const ME: &str = "Tailscale-User-Login: me@example.com\r\n";

struct Front {
    process: Child,
    port: u16,
    place: PathBuf,
}

impl Front {
    fn start(place: &Path, slow: &str) -> Self {
        fs::create_dir_all(place).unwrap();
        fs::write(place.join("slow"), slow).unwrap();
        let port = TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
        let process = Command::new(env!("CARGO_BIN_EXE_touchstone-front"))
            .args(["--place", place.join("front").to_str().unwrap(), "--", "python3"])
            .arg(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/behind.py"))
            .args(["--port", &port.to_string(), "--allow", "me@example.com"])
            .env("SLOW", place.join("slow"))
            .env("RUNS", place.join("runs"))
            .spawn()
            .unwrap();
        let front = Self { process, port, place: place.into() };
        until(|| TcpStream::connect(("127.0.0.1", port)).is_ok());
        front
    }

    fn line(&self) -> TcpStream {
        let line = TcpStream::connect(("127.0.0.1", self.port)).unwrap();
        line.set_read_timeout(Some(Duration::from_secs(20))).unwrap();
        line
    }

    fn ask(&self, path: &str, more: &str) -> (u16, String) {
        let mut line = self.line();
        write!(line, "GET {path} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n{more}\r\n").unwrap();
        answer(line)
    }

    fn runs(&self) -> Vec<i32> {
        let runs = fs::read_to_string(self.place.join("runs")).unwrap_or_default();
        runs.lines().map(|line| line.parse().unwrap()).collect()
    }

    fn end(mut self) -> ExitStatus {
        unsafe { libc::kill(self.process.id() as i32, libc::SIGTERM) };
        self.process.wait().unwrap()
    }
}

impl Drop for Front {
    fn drop(&mut self) {
        // Also after a test that failed. It takes its Python with it.
        unsafe { libc::kill(self.process.id() as i32, libc::SIGTERM) };
        let _ = self.process.wait();
        // Still there only for the test that starts a second one.
        if std::thread::panicking() {
            eprintln!("what it left is in {}", self.place.display());
        }
    }
}

fn answer(mut line: TcpStream) -> (u16, String) {
    let mut all = String::new();
    line.read_to_string(&mut all).unwrap();
    let (head, body) = all.split_once("\r\n\r\n").unwrap();
    (head.split(' ').nth(1).unwrap().parse().unwrap(), body.into())
}

fn until(is_so: impl Fn() -> bool) {
    let began = Instant::now();
    while !is_so() {
        assert!(began.elapsed() < Duration::from_secs(15), "it did not come");
        std::thread::sleep(Duration::from_millis(10));
    }
}

fn place() -> PathBuf {
    static COUNT: AtomicU32 = AtomicU32::new(0);
    // Short: the name of a socket may not be long.
    let place = PathBuf::from(format!("/tmp/tf-{}-{}", std::process::id(), COUNT.fetch_add(1, Ordering::Relaxed)));
    let _ = fs::remove_dir_all(&place);
    place
}

fn is_running(process: i32) -> bool {
    unsafe { libc::kill(process, 0) == 0 }
}

#[test]
fn whoever_comes_first_waits_until_python_is_there() {
    let place = place();
    let front = Front::start(&place, "0.5");
    let began = Instant::now();
    let (status, body) = front.ask("/v1/projects", ME);
    assert_eq!((status, body.as_str()), (200, r#"{"path": "/v1/projects", "run": 1}"#));
    assert!(began.elapsed() > Duration::from_millis(200));
    let mut line = front.line();
    write!(line, "POST /v1/tasks HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Length: 5\r\n\r\nhello")
        .unwrap();
    assert_eq!(answer(line), (201, r#"{"sent": "hello"}"#.into()));
    drop(front);
    fs::remove_dir_all(place).unwrap();
}

#[test]
fn what_was_last_said_is_told_while_python_starts_again() {
    let place = place();
    let front = Front::start(&place, "0");
    front.ask("/v1/projects", ME);
    front.ask("/v1/sessions/one/two", ME);
    let kept: Vec<_> = fs::read_dir(place.join("front"))
        .unwrap()
        .flatten()
        .filter(|entry| entry.path().extension().is_some_and(|end| end == "answer"))
        .collect();
    assert_eq!(kept.len(), 1, "what was said in a session is not written down");
    assert_eq!(kept[0].metadata().unwrap().permissions().mode() & 0o777, 0o600);
    assert_eq!(fs::metadata(place.join("front")).unwrap().permissions().mode() & 0o777, 0o700);
    drop(front);

    let front = Front::start(&place, "1.5");
    let began = Instant::now();
    let (status, body) = front.ask("/v1/projects", ME);
    assert!(began.elapsed() < Duration::from_millis(500), "it waited for Python");
    assert_eq!((status, body.as_str()), (200, r#"{"path": "/v1/projects", "run": 1}"#));
    // Nobody gets that whom Python would not answer, and no web page that led a browser here.
    for (host, more) in
        [("localhost", "Tailscale-User-Login: other@example.com\r\n"), ("localhost", ""), ("evil.example", ME)]
    {
        let mut line = front.line();
        write!(line, "GET /v1/projects HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n{more}\r\n").unwrap();
        line.set_read_timeout(Some(Duration::from_millis(100))).unwrap();
        assert!(line.read(&mut [0; 1]).is_err(), "{host} {more:?} was answered without Python");
    }
    // Who has one already waits for the next.
    let (_, body) = front.ask("/v1/projects", &format!("{ME}If-None-Match: \"other\"\r\n"));
    assert!(body.contains(r#""run": 2"#));
    assert_eq!(front.ask("/v1/projects", "Tailscale-User-Login: other@example.com\r\n").0, 403);
    drop(front);
    fs::remove_dir_all(place).unwrap();
}

#[test]
fn a_line_that_stays_open_goes_both_ways() {
    let place = place();
    let front = Front::start(&place, "0");
    let mut line = front.line();
    write!(line, "GET /v1/screen HTTP/1.1\r\nHost: localhost\r\nConnection: Upgrade\r\nUpgrade: echo\r\n\r\n").unwrap();
    let mut answers = BufReader::new(line.try_clone().unwrap());
    let mut next = || {
        let mut text = String::new();
        answers.read_line(&mut text).unwrap();
        text.trim_end().to_owned()
    };
    assert!(next().contains("101"));
    while !next().is_empty() {}
    for (sent, back) in [("one", "ONE"), ("two", "TWO")] {
        writeln!(line, "{sent}").unwrap();
        assert_eq!(next(), back);
    }
    drop(front);
    fs::remove_dir_all(place).unwrap();
}

#[test]
fn python_is_started_again_and_ends_with_the_front() {
    let place = place();
    let front = Front::start(&place, "0");
    assert_eq!(front.ask("/v1/models", ME).0, 200);
    assert_eq!(front.ask("/v1/end", ME).0, 502);
    let (status, body) = front.ask("/v1/other", ME);
    assert_eq!((status, body.contains(r#""run": 2"#)), (200, true));
    let runs = front.runs();
    assert_eq!(front.end().code(), Some(143));
    until(|| !runs.iter().any(|process| is_running(*process)));
    fs::remove_dir_all(place).unwrap();
}
