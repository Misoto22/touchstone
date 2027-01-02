//! Holds the port of the service, from the first moment on.
//!
//! Python needs seconds until it can answer. This process starts it, passes everything on to it,
//! and until it is there tells what it last said. It decides nothing else: who may ask, and what
//! for, is known to Python alone.

mod behind;
mod door;
mod kept;
mod settings;

use std::process::ExitCode;
use std::sync::Arc;
use std::time::Duration;

use hyper::server::conn::http1;
use hyper::service::service_fn;
use hyper_util::rt::TokioIo;
use tokio::net::TcpListener;

use crate::behind::Behind;
use crate::door::Door;
use crate::kept::Kept;
use crate::settings::Settings;

/// An older one may still be leaving.
const TRIES: u32 = 50;
const BETWEEN: Duration = Duration::from_millis(200);

fn main() -> ExitCode {
    let settings = match Settings::read(std::env::args().skip(1)) {
        Ok(settings) => settings,
        Err(problem) => {
            eprintln!("touchstone-front: {problem}");
            return ExitCode::from(2);
        }
    };
    let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build();
    match runtime.and_then(|runtime| runtime.block_on(stand(settings))) {
        Ok(code) => ExitCode::from(code),
        Err(error) => {
            eprintln!("touchstone-front: {error}");
            ExitCode::FAILURE
        }
    }
}

/// Until Python ends by itself, or somebody ends both.
async fn stand(settings: Settings) -> std::io::Result<u8> {
    let kept = Kept::open(&settings.place)?;
    let listener = listen(settings.port).await?;
    let behind = Behind::new(settings.socket());
    let door = Arc::new(Door::new(settings.who, behind.clone(), kept));
    tokio::spawn(welcome(listener, door));
    behind.keep(&settings.command).await
}

async fn listen(port: u16) -> std::io::Result<TcpListener> {
    let mut tries = 0;
    loop {
        match TcpListener::bind(("127.0.0.1", port)).await {
            Err(error) if error.kind() == std::io::ErrorKind::AddrInUse && tries < TRIES => tries += 1,
            other => return other,
        }
        tokio::time::sleep(BETWEEN).await;
    }
}

async fn welcome(listener: TcpListener, door: Arc<Door>) {
    loop {
        let Ok((stream, _)) = listener.accept().await else {
            // Too many open files, for one. It passes.
            tokio::time::sleep(BETWEEN).await;
            continue;
        };
        // Keys and pictures of a screen are small, and wait for nothing.
        let _ = stream.set_nodelay(true);
        let door = Arc::clone(&door);
        tokio::spawn(async move {
            let service = service_fn(move |request| {
                let door = Arc::clone(&door);
                async move { Ok::<_, std::convert::Infallible>(door.answer(request).await) }
            });
            // Whoever hangs up in the middle is no trouble.
            let _ = http1::Builder::new().serve_connection(TokioIo::new(stream), service).with_upgrades().await;
        });
    }
}
