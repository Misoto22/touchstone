//! Where every request comes in.

use std::collections::HashSet;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use http_body_util::combinators::BoxBody;
use http_body_util::{BodyExt, Empty, Full};
use hyper::body::{Body, Bytes, Incoming};
use hyper::client::conn::http1;
use hyper::header::{ACCEPT_ENCODING, CONTENT_ENCODING, CONTENT_TYPE, ETAG, HOST, HeaderValue, IF_NONE_MATCH, UPGRADE};
use hyper::{HeaderMap, Method, Request, Response, StatusCode, upgrade};
use hyper_util::rt::TokioIo;
use tokio::io::copy_bidirectional;

use crate::behind::Behind;
use crate::kept::{Answer, Kept, is_kept};
use crate::settings::Who;

type Told = BoxBody<Bytes, hyper::Error>;

/// How long somebody waits for Python to start.
const PATIENCE: Duration = Duration::from_secs(30);
/// An answer that changes often is asked for whole only so often.
const SETTLES: Duration = Duration::from_secs(10);
const PARTS: &str = "touchstone-parts";
const PREFER: &str = "prefer";

pub struct Door {
    who: Who,
    behind: Behind,
    kept: Kept,
    /// Answers that are about to be asked for whole.
    renewed: Mutex<HashSet<String>>,
}

impl Door {
    pub fn new(who: Who, behind: Behind, kept: Kept) -> Self {
        Self { who, behind, kept, renewed: Mutex::default() }
    }

    pub async fn answer(self: Arc<Self>, request: Request<Incoming>) -> Response<Told> {
        if !self.behind.is_there()
            && let Some(answer) = self.meanwhile(&request)
        {
            return answer;
        }
        let path = request.uri().path_and_query().map(ToString::to_string).unwrap_or_default();
        if request.method() != Method::GET || !is_kept(&path) {
            return self.pass(request).await.unwrap_or_else(|problem| problem);
        }
        let asked = request.headers().clone();
        match self.pass(request).await {
            Ok(response) => self.learn(path, asked, response).await,
            Err(problem) => problem,
        }
    }

    /// What was last said, for somebody who has nothing yet. Whoever has an answer already is better
    /// off with the next one, since theirs may be newer than the one that is kept.
    fn meanwhile(&self, request: &Request<Incoming>) -> Option<Response<Told>> {
        let asked = request.headers();
        if request.method() != Method::GET || !is_ours(asked) || !self.who.admits(asked) {
            return None;
        }
        let kept = self.kept.of(request.uri().path_and_query()?.as_str())?;
        if kept.header(&CONTENT_ENCODING).is_some() && !takes_gzip(asked) {
            return None;
        }
        let is_known = match asked.get(IF_NONE_MATCH) {
            None => false,
            Some(tag) if !asked.contains_key(PREFER) && is_same(tag, kept.header(&ETAG)) => true,
            Some(_) => return None,
        };
        Some(told(&kept, is_known))
    }

    /// To Python and back, as it is. `Err` is an answer too: that there is none.
    async fn pass(&self, mut request: Request<Incoming>) -> Result<Response<Told>, Response<Told>> {
        let asker = request.headers().contains_key(UPGRADE).then(|| upgrade::on(&mut request));
        let mut response = self.send(request).await?;
        if response.status() == StatusCode::SWITCHING_PROTOCOLS
            && let Some(asker) = asker
        {
            let python = upgrade::on(&mut response);
            tokio::spawn(async move {
                if let (Ok(python), Ok(asker)) = (python.await, asker.await) {
                    // It ends when either hangs up.
                    let _ = copy_bidirectional(&mut TokioIo::new(asker), &mut TokioIo::new(python)).await;
                }
            });
        }
        Ok(response.map(BodyExt::boxed))
    }

    async fn send<B>(&self, request: Request<B>) -> Result<Response<Incoming>, Response<Told>>
    where
        B: Body + Send + 'static,
        B::Data: Send,
        B::Error: Into<Box<dyn std::error::Error + Send + Sync>>,
    {
        let stream =
            self.behind.reach(PATIENCE).await.ok_or_else(|| {
                problem(StatusCode::SERVICE_UNAVAILABLE, "Touchstone does not start; its log says why")
            })?;
        let lost = |_| problem(StatusCode::BAD_GATEWAY, "Touchstone was started again meanwhile");
        let (mut python, line) = http1::handshake(TokioIo::new(stream)).await.map_err(lost)?;
        tokio::spawn(line.with_upgrades());
        python.send_request(request).await.map_err(lost)
    }

    /// Keep what is whole, and ask for it where only what was new came by.
    async fn learn(self: Arc<Self>, path: String, asked: HeaderMap, response: Response<Told>) -> Response<Told> {
        let is_part = asked.contains_key(PARTS) && asked.contains_key(IF_NONE_MATCH);
        if response.status() == StatusCode::OK && !is_part {
            let (head, body) = response.into_parts();
            return match body.collect().await {
                Ok(body) => {
                    let body = body.to_bytes();
                    self.kept.keep(&path, &head.headers, &body);
                    Response::from_parts(head, whole(body))
                }
                Err(_) => problem(StatusCode::BAD_GATEWAY, "Touchstone was started again meanwhile"),
            };
        }
        if matches!(response.status(), StatusCode::OK | StatusCode::NOT_MODIFIED)
            && let Some(tag) = response.headers().get(ETAG)
            && !self.kept.of(&path).is_some_and(|kept| is_same(tag, kept.header(&ETAG)))
            && self.renewed.lock().expect("nobody fails while holding it").insert(path.clone())
        {
            tokio::spawn(Arc::clone(&self).renew(path, asked));
        }
        response
    }

    /// As the same person, and without what they have.
    async fn renew(self: Arc<Self>, path: String, mut asked: HeaderMap) {
        tokio::time::sleep(SETTLES).await;
        self.renewed.lock().expect("nobody fails while holding it").remove(&path);
        for name in [IF_NONE_MATCH.as_str(), PREFER, PARTS] {
            asked.remove(name);
        }
        let Ok(mut request) = Request::get(&path).body(Empty::<Bytes>::new()) else { return };
        *request.headers_mut() = asked;
        if let Ok(response) = self.send(request).await
            && response.status() == StatusCode::OK
        {
            let (head, body) = response.into_parts();
            if let Ok(body) = body.collect().await {
                self.kept.keep(&path, &head.headers, &body.to_bytes());
            }
        }
    }
}

/// Another name means that a web page has led a browser here. Python says so.
fn is_ours(headers: &HeaderMap) -> bool {
    let host = headers.get(HOST).and_then(|host| host.to_str().ok()).unwrap_or_default();
    let name = host.rsplit_once(':').map_or(host, |(name, _)| name);
    matches!(name, "127.0.0.1" | "localhost") || name.ends_with(".ts.net")
}

fn takes_gzip(headers: &HeaderMap) -> bool {
    headers.get(ACCEPT_ENCODING).and_then(|given| given.to_str().ok()).is_some_and(|given| given.contains("gzip"))
}

/// Whatever a proxy may have put around it.
fn is_same(tag: &HeaderValue, other: Option<&str>) -> bool {
    let bare = |tag: &str| tag.trim_start_matches("W/").trim_matches('"').to_owned();
    tag.to_str().is_ok_and(|tag| other.is_some_and(|other| bare(tag) == bare(other)))
}

fn told(kept: &Answer, is_known: bool) -> Response<Told> {
    let mut response = Response::new(whole(if is_known { Bytes::new() } else { kept.body.clone() }));
    if is_known {
        *response.status_mut() = StatusCode::NOT_MODIFIED;
    }
    for (name, value) in &kept.head.headers {
        if let (Ok(name), Ok(value)) = (name.parse::<hyper::header::HeaderName>(), HeaderValue::from_str(value)) {
            response.headers_mut().insert(name, value);
        }
    }
    response
}

fn problem(status: StatusCode, words: &str) -> Response<Told> {
    let mut response = Response::new(whole(serde_json::json!({ "problem": words }).to_string().into()));
    *response.status_mut() = status;
    response.headers_mut().insert(CONTENT_TYPE, HeaderValue::from_static("application/json"));
    response
}

fn whole(body: Bytes) -> Told {
    Full::new(body).map_err(|never| match never {}).boxed()
}
