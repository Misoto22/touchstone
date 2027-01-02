//! Python, which knows the answers: started, started again when it fails, and ended with this process.

use std::io;
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};
use std::time::{Duration, Instant};

use tokio::net::UnixStream;
use tokio::process::Command;
use tokio::signal::unix::{SignalKind, signal};
use tokio::sync::watch;
use tokio::time::{sleep, timeout};

/// Between two looks whether it is there.
const LOOK: Duration = Duration::from_millis(20);
/// Before it is started again, twice as long each time, until it has held for a while.
const PAUSE: Duration = Duration::from_millis(500);
const LONGEST: Duration = Duration::from_secs(20);
const HELD: Duration = Duration::from_secs(60);
/// What a shell says of a program that SIGTERM ended. The system starts the service again after it.
const ENDED: u8 = 143;

#[derive(Clone)]
pub struct Behind {
    socket: Arc<PathBuf>,
    is_there: Arc<watch::Sender<bool>>,
}

impl Behind {
    pub fn new(socket: PathBuf) -> Self {
        Self { socket: Arc::new(socket), is_there: Arc::new(watch::Sender::new(false)) }
    }

    pub fn is_there(&self) -> bool {
        *self.is_there.borrow()
    }

    /// A line to it, waited for while it starts.
    pub async fn reach(&self, patience: Duration) -> Option<UnixStream> {
        timeout(patience, async {
            loop {
                let mut there = self.is_there.subscribe();
                if there.wait_for(|is_there| *is_there).await.is_err() {
                    return None;
                }
                if let Ok(stream) = UnixStream::connect(&*self.socket).await {
                    return Some(stream);
                }
                // It ended just now, and nobody has noticed yet.
                sleep(LOOK).await;
            }
        })
        .await
        .ok()
        .flatten()
    }

    /// Until it ends without a failure, or this process is told to end.
    pub async fn keep(&self, command: &[String]) -> io::Result<u8> {
        let running = Arc::new(AtomicI32::new(0));
        let leaves = Arc::new(AtomicBool::new(false));
        for kind in [SignalKind::terminate(), SignalKind::interrupt()] {
            tokio::spawn(leave(signal(kind)?, Arc::clone(&running), Arc::clone(&leaves)));
        }
        let mut pause = PAUSE;
        loop {
            // One that is left from before would look like a Python that is there.
            let _ = std::fs::remove_file(&*self.socket);
            let began = Instant::now();
            let mut child = Command::new(&command[0])
                .args(&command[1..])
                .arg("--socket")
                .arg(&*self.socket)
                .kill_on_drop(true)
                .spawn()?;
            running.store(child.id().map_or(0, |id| id as i32), Ordering::SeqCst);
            let looks = tokio::spawn(self.clone().look());
            let ended = child.wait().await?;
            running.store(0, Ordering::SeqCst);
            looks.abort();
            self.is_there.send_replace(false);
            if leaves.load(Ordering::SeqCst) {
                return Ok(ENDED);
            }
            if ended.success() {
                return Ok(0);
            }
            if began.elapsed() > HELD {
                pause = PAUSE;
            }
            eprintln!("touchstone-front: the service ended ({ended}), and is started again");
            sleep(pause).await;
            if leaves.load(Ordering::SeqCst) {
                return Ok(ENDED);
            }
            pause = (pause * 2).min(LONGEST);
        }
    }

    async fn look(self) {
        while UnixStream::connect(&*self.socket).await.is_err() {
            sleep(LOOK).await;
        }
        self.is_there.send_replace(true);
    }
}

async fn leave(mut told: tokio::signal::unix::Signal, running: Arc<AtomicI32>, leaves: Arc<AtomicBool>) {
    while told.recv().await.is_some() {
        leaves.store(true, Ordering::SeqCst);
        let child = running.load(Ordering::SeqCst);
        if child > 0 {
            // SAFETY: it takes two numbers. The child is not waited for before it has ended, so that no
            // other process can have its number.
            unsafe { libc::kill(child, libc::SIGTERM) };
        }
    }
}
