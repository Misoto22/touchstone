//! What a page that somebody wrote may do where it is shown.
use super::ending;

/// The name of the addresses by which a page in the app reaches the files beside it. No other program answers to it.
const SCHEME: &str = "touchstone-file";

/// What goes along with a page.
#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct FilePolicy {
    pub scheme: String,
    /// A `Content-Security-Policy`.
    pub policy: String,
}

/// It draws itself with the styles and pictures beside it. It reaches no network, sends no form, and belongs to no address, so that
/// it can read nothing of any other page. `runs`: its owner lets its scripts run, which changes nothing else.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn file_policy(runs: bool) -> FilePolicy {
    let own = format!("{SCHEME}:");
    let scripts = if runs { format!("'unsafe-inline' 'unsafe-eval' {own} blob:") } else { "'none'".into() };
    let sandbox = if runs { "sandbox allow-scripts" } else { "sandbox" };
    FilePolicy {
        policy: format!(
            "default-src 'none'; script-src {scripts}; style-src 'unsafe-inline' {own}; img-src {own} data: blob:; \
             font-src {own} data:; media-src {own} data: blob:; connect-src 'none'; frame-src 'none'; worker-src 'none'; \
             object-src 'none'; base-uri 'none'; form-action 'none'; {sandbox}"
        ),
        scheme: SCHEME.into(),
    }
}

/// What the file at an address is asked for by: the path below the folder. Nil where it is no address of a file there.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn file_address(address: &str) -> Option<String> {
    let rest = address.strip_prefix(SCHEME)?.strip_prefix("://")?;
    let path = rest.split(['?', '#']).next()?.split_once('/')?.1;
    plain(path).filter(|path| !path.is_empty())
}

/// What a file beside a page is, by its name. Nil: a page has no use for it, and does not get it.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn file_media(path: &str, runs: bool) -> Option<String> {
    let kind = match ending(path).as_str() {
        "css" => "text/css",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "avif" => "image/avif",
        "ico" => "image/x-icon",
        "svg" => "image/svg+xml",
        "woff" => "font/woff",
        "woff2" => "font/woff2",
        "ttf" => "font/ttf",
        "otf" => "font/otf",
        "mp4" | "m4v" => "video/mp4",
        "mov" => "video/quicktime",
        "mp3" => "audio/mpeg",
        "m4a" => "audio/mp4",
        "wav" => "audio/wav",
        "js" | "mjs" if runs => "text/javascript",
        _ => return None,
    };
    Some(kind.into())
}

/// The file that a link in another file leads to, by its path below the folder. Nil where it leads out of it, or to no file.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn file_beside(path: &str, link: &str) -> Option<String> {
    let link = plain(link.split(['?', '#']).next()?)?;
    let begins = link.split('/').next().unwrap_or_default();
    if link.is_empty() || link.starts_with("//") || begins.contains(':') {
        return None;
    }
    let mut parts: Vec<&str> = match link.starts_with('/') {
        true => Vec::new(),
        false => path.rsplit_once('/').map(|(folder, _)| folder.split('/').collect()).unwrap_or_default(),
    };
    for part in link.split('/') {
        match part {
            "" | "." => {}
            ".." => {
                parts.pop()?;
            }
            part => parts.push(part),
        }
    }
    (!parts.is_empty()).then(|| parts.join("/"))
}

/// Without the signs that an address needs for some letters.
fn plain(path: &str) -> Option<String> {
    let mut bytes = Vec::with_capacity(path.len());
    let mut from = path.bytes();
    while let Some(byte) = from.next() {
        if byte != b'%' {
            bytes.push(byte);
            continue;
        }
        let digits = [from.next()?, from.next()?];
        bytes.push(u8::from_str_radix(std::str::from_utf8(&digits).ok()?, 16).ok()?);
    }
    String::from_utf8(bytes).ok().filter(|path| !path.contains('\0'))
}
