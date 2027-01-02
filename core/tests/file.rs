use serde_json::json;
use touchstone_core::file::{
    DataKind, DataTree, FileAnswer, FileChange, FileEnding, FileKind, FileSaved, FileTable, FileTree, FilesOf,
    MarkdownPart, file_address, file_beside, file_bytes, file_kind, file_media, file_mention, file_policy,
    file_request, file_text, files_differ, markdown_parts, names_request, read_file, read_saved, save_request,
};
use touchstone_core::http::Reply;
use touchstone_core::trouble::Trouble;
use touchstone_core::wire::basic::Whole;
use touchstone_core::wire::sessions::TalkKey;

fn reply(status: u16, body: impl Into<Vec<u8>>) -> Reply {
    Reply { status, body: body.into(), tag: Some("t1".into()), at: None, waited: false }
}

fn checkout() -> FilesOf {
    FilesOf::Checkout { machine: "studio".into(), folder: "/home/me/a b".into() }
}

fn tree(names: &[&str], changed: serde_json::Value) -> FileTree {
    let told = json!({"root": "/x", "branch": "main", "names": names, "changed": changed, "is_cut": false});
    FileTree::read(reply(200, told.to_string())).unwrap()
}

#[test]
fn requests_name_the_folder_and_the_version() {
    let of =
        FilesOf::Session { talk: TalkKey { machine: "studio".into(), provider: "claude".into(), id: "a/b".into() } };
    let asked = file_request(of.clone(), "src/a b.py", Whole(7), Some("f".into()), true);
    assert_eq!(
        asked.path,
        "v1/files/studio/content?provider=claude&session=a%2Fb&path=src%2Fa%20b.py&start=7&tag=f&meant=1"
    );
    assert_eq!(names_request(checkout(), None).path, "v1/files/studio/names?folder=%2Fhome%2Fme%2Fa%20b");
    let saved = save_request(of, "a.py", "f", b"x".to_vec(), false);
    assert_eq!((saved.method.as_str(), saved.body), ("PUT", Some(b"x".to_vec())));
}

#[test]
fn an_answer_is_a_line_about_the_file_and_then_its_bytes() {
    let about = json!({"path": "a.pdf", "place": "/x/a.pdf", "size": 5, "changed": 1.0, "tag": "v", "form": "other",
        "is_held": false, "is_writable": false});
    let mut body = about.to_string().into_bytes();
    body.extend(b"\n\x00\n12\n");
    let Ok(FileAnswer::Part { about, data }) = read_file(reply(200, body)) else { panic!() };
    assert_eq!((about.kind, about.tag.as_str(), data.as_slice()), (FileKind::Pdf, "v", b"\x00\n12\n".as_slice()));
    assert_eq!(read_file(reply(304, "")), Ok(FileAnswer::Same));
    let several = read_file(reply(200, "{\"places\": [\"a/x\", \"b/x\"]}\n"));
    assert_eq!(several, Ok(FileAnswer::Several { paths: vec!["a/x".into(), "b/x".into()] }));
    assert_eq!(read_saved(reply(409, "{\"problem\": \"x\", \"tag\": \"n\"}")), Ok(FileSaved::Changed));
    assert_eq!(read_saved(reply(422, "{\"problem\": \"no\"}")), Err(Trouble::Told { problem: "no".into() }));
}

#[test]
fn the_tree_opens_folder_by_folder() {
    let tree = tree(
        &["README.md", "src/main/java/App.java", "src/main/java/Zed.java", "docs/b.md", "docs/A.md"],
        json!({"docs/A.md": "new", "src/gone.txt": "gone"}),
    );
    let shown = |open: &[&str]| -> Vec<(String, i64)> {
        let rows = tree.rows(open.iter().map(|each| (*each).to_owned()).collect());
        rows.into_iter().map(|row| (row.name, row.depth.0)).collect()
    };
    let named =
        |rows: &[(&str, i64)]| -> Vec<(String, i64)> { rows.iter().map(|(a, b)| ((*a).to_owned(), *b)).collect() };
    assert_eq!(shown(&[]), named(&[("docs", 0), ("src/main/java", 0), ("README.md", 0)]));
    assert_eq!(
        shown(&["docs", "src/main/java"]),
        named(&[
            ("docs", 0),
            ("A.md", 1),
            ("b.md", 1),
            ("src/main/java", 0),
            ("App.java", 1),
            ("Zed.java", 1),
            ("README.md", 0)
        ])
    );
    assert_eq!(tree.rows(vec![])[0].change, Some(FileChange::Changed));
    assert_eq!(tree.changed().len(), 2);
    assert_eq!(tree.way("a/b/c.py"), ["a", "a/b"]);
}

#[test]
fn what_is_looked_for_comes_with_the_likeliest_first() {
    let tree = tree(&["src/page/list.rs", "src/page.rs", "docs/page-two.md", "src/p/a/g/e.rs", "other.txt"], json!({}));
    let found = |words: &str| -> Vec<String> { tree.sought(words, Whole(3)).into_iter().map(|row| row.path).collect() };
    assert_eq!(found("page"), ["src/page.rs", "docs/page-two.md", "src/page/list.rs"]);
    assert_eq!(found("SRC page.rs")[0], "src/page.rs");
    assert_eq!(found("nothing like it"), Vec::<String>::new());
    assert!(found("  ").is_empty());
}

#[test]
fn a_hundred_thousand_names_are_quick() {
    let names: Vec<String> = (0..100_000).map(|at| format!("src/part{}/deep/file{at}.rs", at % 900)).collect();
    let names: Vec<&str> = names.iter().map(String::as_str).collect();
    let tree = tree(&names, json!({}));
    let begun = std::time::Instant::now();
    assert_eq!(tree.sought("file99", Whole(50)).len(), 50);
    tree.rows(vec!["src".into()]);
    assert!(begun.elapsed().as_millis() < 1_000);
}

#[test]
fn a_file_is_known_by_its_name_and_by_what_is_in_it() {
    for (path, is_text, kind) in [
        ("a/b.PDF", false, FileKind::Pdf),
        ("README.md", true, FileKind::Markdown),
        ("x.svg", true, FileKind::Drawing),
        ("x.csv", true, FileKind::Table),
        ("x.key", true, FileKind::Text),
        ("x.docx", false, FileKind::Office),
        ("x.ts", true, FileKind::Text),
        ("x.html", false, FileKind::Other),
        ("program", false, FileKind::Other),
    ] {
        assert_eq!(file_kind(path, is_text), kind, "{path}");
    }
}

#[test]
fn names_of_files_are_found_in_what_was_written() {
    for (words, path, line) in [
        ("src/a.py:42", "src/a.py", Some(42)),
        ("a.py#L42-L50", "a.py", Some(42)),
        ("/x/y/z.swift:3:9", "/x/y/z.swift", Some(3)),
        ("README.md", "README.md", None),
        ("Dockerfile", "Dockerfile", None),
        (".env", ".env", None),
        ("文档/说明.md", "文档/说明.md", None),
        ("app/[id]/page.tsx:7", "app/[id]/page.tsx", Some(7)),
    ] {
        let found = file_mention(words).unwrap_or_else(|| panic!("{words}"));
        assert_eq!((found.path.as_str(), found.line.map(|line| line.0)), (path, line));
    }
    for words in ["array.map", "e.g", "1.2.3", "https://example.com/a.py", "git status", "src/", "a and b.py", "and/or"]
    {
        assert_eq!(file_mention(words), None, "{words}");
    }
}

#[test]
fn a_text_goes_back_as_it_came() {
    for data in ["\u{feff}a\r\nb\r\n", "a\nb", "a\r\nb\n", "\n\n", "", "\tx\n"] {
        let read = file_text(data.as_bytes().to_vec(), true);
        assert!(read.is_whole);
        assert_eq!(file_bytes(&read.text, read.ending, read.has_mark), data.as_bytes());
    }
    assert_eq!(file_text(b"a\r\nb\r\n".to_vec(), true).ending, FileEnding::Windows);
    assert!(!file_text(b"caf\xe9".to_vec(), true).is_whole);
    let part = file_text(b"one\ntw".to_vec(), false);
    assert_eq!((part.text.as_str(), part.length), ("one\n", Whole(4)));
    let letters = "你好".as_bytes();
    for end in 1..=6 {
        let part = file_text(letters[..end].to_vec(), false);
        assert!(part.is_whole, "{end}");
    }
    assert_eq!(file_text(b"a:\n  b:\n    c\n".to_vec(), true).indent, Some(2));
    assert_eq!(file_text(b"a\n\tb\n".to_vec(), true).indent, None);
}

#[test]
fn two_versions_differ_in_the_middle() {
    let gap = files_differ("a\nb\nc\nd", "a\nx\ny\nd");
    assert_eq!((gap.start, gap.one_end, gap.other_end), (Whole(1), Whole(3), Whole(3)));
    let more = files_differ("a\na", "a\na\na");
    assert_eq!((more.start, more.one_end, more.other_end), (Whole(2), Whole(2), Whole(3)));
}

#[test]
fn markdown_falls_into_parts_with_its_pictures() {
    let text = "---\ntitle: x\n---\n<p align=\"center\">\n  <img src=\"docs/a.png\" alt=\"A\">\n</p>\n\n# One\n\nSee `<T>` and <b>this</b>.\n\n[![b](https://x.y/b.svg)](https://x.y)\n\n```html\n<p>\n# no heading\n```\n<!-- hidden -->\n## Two\n";
    assert_eq!(
        markdown_parts(text),
        [
            MarkdownPart::Facts { text: "title: x".into() },
            MarkdownPart::Picture { path: "docs/a.png".into(), name: "A".into() },
            MarkdownPart::Words { text: "# One\n\nSee `<T>` and this.".into() },
            MarkdownPart::Picture { path: "https://x.y/b.svg".into(), name: "b".into() },
            MarkdownPart::Words { text: "```html\n<p>\n# no heading\n```".into() },
            MarkdownPart::Words { text: "## Two".into() },
        ]
    );
    // Nothing of it stops the reading, whatever is missing.
    for broken in ["![", "![a](", "<img", "<img src=", "[![a](b)](", "<", "```", "<!--", "![](é", "<é"] {
        markdown_parts(broken);
    }
}

#[test]
fn a_table_is_read_by_rows() {
    let table = FileTable::new("name,size\n\"a, \"\"b\"\"\",1\nc\nd,,5\n".into(), false);
    assert_eq!(table.count(), Whole(3));
    assert_eq!(table.columns().iter().map(|each| each.name.as_str()).collect::<Vec<_>>(), ["name", "size", ""]);
    assert!(table.columns()[1].is_number);
    assert_eq!(table.rows(Whole(0), Whole(9)), [["a, \"b\"", "1", ""], ["c", "", ""], ["d", "", "5"]]);
    assert_eq!(FileTable::new("a;b\n1;2".into(), false).rows(Whole(0), Whole(1)), [["1", "2"]]);
    for text in ["", "a", "\"", "a,\"", "a,", "\n"] {
        FileTable::new(text.into(), false).rows(Whole(0), Whole(5));
    }
    let long: String = (0..50_000).map(|at| format!("{at},some words,{}\n", at * 3)).collect();
    let begun = std::time::Instant::now();
    assert_eq!(FileTable::new(long, false).rows(Whole(49_000), Whole(40)).len(), 40);
    assert!(begun.elapsed().as_millis() < 1_000);
}

#[test]
fn json_folds_and_keeps_its_order() {
    let tree = DataTree::read(r#"{"z": [1, {"deep": null}], "a": "x", "empty": {}}"#).unwrap();
    let keys = || -> Vec<String> { tree.lines(Whole(0), Whole(99)).into_iter().map(|line| line.key).collect() };
    assert_eq!(keys(), ["", "z", "0", "1", "deep", "a", "empty"]);
    let list = tree.lines(Whole(1), Whole(1)).remove(0);
    assert_eq!((list.kind, list.count, list.is_open), (DataKind::List, Whole(2), true));
    tree.turn(list.id);
    assert_eq!(keys(), ["", "z", "a", "empty"]);
    tree.turn_all(false);
    assert_eq!(tree.count(), Whole(4));
    tree.turn(Whole(-1));
    assert!(DataTree::read("{\"a\": 1, // no\n}").is_err());
    assert!(DataTree::read("{} {}").is_err());
}

#[test]
fn a_page_reaches_nothing_and_runs_nothing_unless_its_owner_says_so() {
    let still = file_policy(false).policy;
    assert!(still.contains("script-src 'none'") && still.ends_with("; sandbox"));
    let runs = file_policy(true).policy;
    assert!(runs.ends_with("sandbox allow-scripts"));
    for policy in [&still, &runs] {
        assert!(policy.contains("connect-src 'none'") && policy.contains("form-action 'none'"));
        assert!(!policy.contains("http") && !policy.contains("allow-same-origin"));
    }
    assert_eq!(file_address("touchstone-file://it/docs/a%20b.css?v=1"), Some("docs/a b.css".into()));
    assert_eq!(file_address("https://it/docs/a.css"), None);
    assert_eq!(file_address("touchstone-file://it/%zz"), None);
    assert_eq!(file_media("a.js", false), None);
    assert_eq!(file_media("a.js", true), Some("text/javascript".into()));
    // What holds words of somebody is given to no page.
    assert_eq!(file_media("secrets.json", true), None);
}

#[test]
fn a_link_leads_to_the_file_beside() {
    for (link, expected) in [
        ("b.png", Some("docs/b.png")),
        ("./b%20c.png?raw=true", Some("docs/b c.png")),
        ("../README.md#top", Some("README.md")),
        ("/src/a.py", Some("src/a.py")),
        ("../../out", None),
        ("#top", None),
        ("https://example.com/a.png", None),
        ("mailto:a@example.com", None),
        ("//example.com/a.png", None),
    ] {
        assert_eq!(file_beside("docs/a.md", link).as_deref(), expected, "{link}");
    }
}
