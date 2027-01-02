//! What the app sends and gets. The app itself does so, with what its system has for it.

/// A request below the address of the service.
#[derive(Debug, Clone, Default, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Request {
    pub method: String,
    /// With its query, without a slash at the front.
    pub path: String,
    pub headers: Vec<Header>,
    pub body: Option<Vec<u8>>,
    /// Seconds until it is given up.
    pub timeout: f64,
}

#[derive(Debug, Clone, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Header {
    pub name: String,
    pub value: String,
}

/// What came back.
#[derive(Debug, Clone, Default, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct Reply {
    pub status: u16,
    pub body: Vec<u8>,
    /// Its `ETag`.
    pub tag: Option<String>,
    /// Its `Touchstone-At`.
    pub at: Option<String>,
    /// It has a `Preference-Applied`.
    pub waited: bool,
}

const TIMEOUT: f64 = 20.0;
/// Seconds on top of what the service may wait, for the way.
const WAY: f64 = 15.0;

impl Request {
    pub(crate) fn get(path: String) -> Request {
        Request { method: "GET".into(), path, timeout: TIMEOUT, ..Default::default() }
    }

    pub(crate) fn send(method: &str, path: String, body: Vec<u8>, kind: &str) -> Request {
        Request {
            method: method.into(),
            path,
            headers: vec![Header { name: "Content-Type".into(), value: kind.into() }],
            body: Some(body),
            timeout: TIMEOUT,
        }
    }

    pub(crate) fn with(mut self, name: &str, value: String) -> Request {
        self.headers.push(Header { name: name.into(), value });
        self
    }

    /// The answer may be held back that many seconds, until there is something new.
    pub(crate) fn waiting(self, seconds: u32) -> Request {
        let mut request = self.with("Prefer", format!("wait={seconds}"));
        request.timeout = f64::from(seconds) + WAY;
        request
    }
}

/// One part of a path, or a value of a query.
pub(crate) fn part(text: &str) -> String {
    let mut part = String::with_capacity(text.len());
    for byte in text.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~".contains(&byte) {
            part.push(byte as char);
        } else {
            part.push_str(&format!("%{byte:02X}"));
        }
    }
    part
}

/// `owner/name`, whose slash stays.
pub(crate) fn repository(text: &str) -> String {
    text.split('/').map(part).collect::<Vec<_>>().join("/")
}
