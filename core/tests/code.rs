use touchstone_core::code::{CodeRun, CodeTint, Language, code_language, code_lit, piece_lit};
use touchstone_core::wire::basic::Whole;
use touchstone_core::wire::changes::{ChangesLine, ChangesPiece};

/// Each stretch with what it is, without those that are plain.
fn lit(code: &str, language: Language) -> Vec<(CodeTint, &str)> {
    cut(code, &code_lit(code, language, 0, false).runs)
}

fn cut<'a>(code: &'a str, runs: &[CodeRun]) -> Vec<(CodeTint, &'a str)> {
    let mut at = 0;
    let all = runs.iter().map(|run| {
        at += run.length as usize;
        (run.tint, &code[at - run.length as usize..at])
    });
    let found = all.filter(|(tint, _)| *tint != CodeTint::Plain).collect();
    assert_eq!(at, code.len(), "nothing is left out of {code:?}");
    found
}

use CodeTint::{Comment, Key, Keyword, Name, Number, Text};

#[test]
fn each_language_is_told_by_its_words() {
    for (language, code, expected) in [
        (
            Language::Swift,
            "@State private var a = Foo(1.5) // one",
            vec![
                (Key, "@State"),
                (Keyword, "private"),
                (Keyword, "var"),
                (Name, "Foo"),
                (Number, "1.5"),
                (Comment, "// one"),
            ],
        ),
        (Language::Swift, r#"let a = "x \(b["c"]) y" + d.self"#, vec![(Keyword, "let"), (Text, r#""x \(b["c"]) y""#)]),
        (
            Language::TypeScript,
            "const kept = read('cart', { days: 7 })",
            vec![(Keyword, "const"), (Name, "read"), (Text, "'cart'"), (Number, "7")],
        ),
        (Language::JavaScript, "return <p>we don't know</p> // no", vec![(Keyword, "return"), (Comment, "// no")]),
        (
            Language::Python,
            "@wraps(f)\ndef go(a: int = 0x1F): # no",
            vec![(Key, "@wraps"), (Keyword, "def"), (Name, "go"), (Number, "0x1F"), (Comment, "# no")],
        ),
        (
            Language::Rust,
            "#[test]\nfn a<'a>(b: &'a str) -> char { 'x' }",
            vec![
                (Key, "#[test]"),
                (Keyword, "fn"),
                (Key, "'a"),
                (Key, "'a"),
                (Keyword, "str"),
                (Keyword, "char"),
                (Text, "'x'"),
            ],
        ),
        (
            Language::Rust,
            r##"let a = r#"say "no""#; vec![1..=2]"##,
            vec![(Keyword, "let"), (Text, r##"r#"say "no""#"##), (Name, "vec"), (Number, "1"), (Number, "2")],
        ),
        (
            Language::Go,
            "func main() { s := `a\nb` }",
            vec![(Keyword, "func"), (Name, "main"), (Text, "`a"), (Text, "b`")],
        ),
        (
            Language::Shell,
            "FOO=1 pnpm test \"$HOME/a\" | grep -v x#y # no",
            vec![
                (Key, "FOO"),
                (Number, "1"),
                (Text, "\""),
                (Key, "$HOME"),
                (Text, "/a\""),
                (Name, "grep"),
                (Comment, "# no"),
            ],
        ),
        (
            Language::Json,
            r#"{"a": "b", "c": [1, true]}"#,
            vec![(Key, r#""a""#), (Text, r#""b""#), (Key, r#""c""#), (Number, "1"), (Keyword, "true")],
        ),
        (
            Language::Yaml,
            "on:\n  - name: say # no\n    run: |\n      if: x\n\n    when: true",
            vec![
                (Key, "on"),
                (Key, "name"),
                (Comment, "# no"),
                (Key, "run"),
                (Text, "      if: x"),
                (Key, "when"),
                (Keyword, "true"),
            ],
        ),
        (
            Language::Css,
            ".a:hover { color: #fff; margin: 4px }",
            vec![(Name, "a"), (Name, "hover"), (Key, "color"), (Number, "#fff"), (Key, "margin"), (Number, "4px")],
        ),
        (
            Language::Html,
            "<a href=\"x\">if</a><!-- no -->",
            vec![(Keyword, "a"), (Key, "href"), (Text, "\"x\""), (Keyword, "a"), (Comment, "<!-- no -->")],
        ),
        (
            Language::Sql,
            "SELECT count(*) FROM carts WHERE a = 'x' -- no",
            vec![
                (Keyword, "SELECT"),
                (Name, "count"),
                (Keyword, "FROM"),
                (Keyword, "WHERE"),
                (Text, "'x'"),
                (Comment, "-- no"),
            ],
        ),
        (
            Language::Markdown,
            "# Head\n- one `two` [three](four)",
            vec![(Keyword, "# Head"), (Key, "-"), (Text, "`two`"), (Key, "](four)")],
        ),
    ] {
        assert_eq!(lit(code, language), expected, "{language:?}: {code}");
    }
}

#[test]
fn what_is_open_goes_on_in_the_next_line() {
    assert_eq!(
        lit("/* a\n/* b */\nc */ let d", Language::Swift),
        [(Comment, "/* a"), (Comment, "/* b */"), (Comment, "c */"), (Keyword, "let")]
    );
    assert_eq!(lit("x = \"\"\"a\nif\n\"\"\"", Language::Python), [(Text, "\"\"\"a"), (Text, "if"), (Text, "\"\"\"")]);
    assert_eq!(
        lit("a {\n/* { */\ncolor: red }\nb", Language::Css),
        [(Name, "a"), (Comment, "/* { */"), (Key, "color"), (Name, "b")]
    );
    let page = "<script>\nconst a = 1 /* b\n*/\n</script>\n<style>p { top: 1px }</style>";
    assert!(
        lit(page, Language::Html).contains(&(Keyword, "const")) && lit(page, Language::Html).contains(&(Key, "top"))
    );
    assert_eq!(lit("```py\nif a\n```\nif", Language::Markdown), [(Key, "```py"), (Keyword, "if"), (Key, "```")]);
}

/// The same, whether it is read at once or line by line, as it is while it is written.
#[test]
fn it_goes_on_from_where_it_was() {
    let code = "let a = \"\"\"\n  for\n  \"\"\" /* b\n*/ + c(1)\n";
    let (mut open, mut runs) = (0, 0);
    for line in code.split_inclusive('\n') {
        let part = code_lit(line, Language::Swift, open, false);
        open = part.open;
        runs += part.runs.iter().filter(|run| run.tint != CodeTint::Plain).count();
    }
    assert_eq!((open, runs), (0, lit(code, Language::Swift).len()));
}

#[test]
fn a_word_that_may_grow_has_no_colour_yet() {
    let growing = |code| cut(code, &code_lit(code, Language::Swift, 0, true).runs);
    assert_eq!(growing("let"), []);
    assert_eq!(growing("let a = \"b"), [(Keyword, "let"), (Text, "\"b")]);
}

#[test]
fn the_two_sides_of_a_change_go_on_by_themselves() {
    let line = |old: Option<i64>, new: Option<i64>, text: &str| ChangesLine {
        old: old.map(Whole),
        new: new.map(Whole),
        text: text.into(),
    };
    let piece = ChangesPiece {
        head: String::new(),
        lines: vec![
            line(Some(1), None, "/* was"),
            line(None, Some(1), "let a"),
            line(Some(2), None, "so */"),
            line(None, Some(2), "let b"),
            line(Some(3), Some(3), "let c"),
        ],
    };
    let tints: Vec<_> = piece_lit(&piece, Language::Swift).iter().map(|runs| runs[0].tint).collect();
    assert_eq!(tints, [Comment, Keyword, Comment, Keyword, Keyword]);
}

#[test]
fn a_language_is_known_by_its_name_or_its_file() {
    for (name, language) in [
        ("ts", Language::TypeScript),
        ("TSX", Language::TypeScript),
        ("src/a/store.test.ts", Language::TypeScript),
        ("bash", Language::Shell),
        ("/a.b/c.PY", Language::Python),
    ] {
        assert_eq!(code_language(name), Some(language), "{name}");
    }
    assert!(["", "text", "a.b/Makefile", "png"].iter().all(|name| code_language(name).is_none()));
}

/// Whatever is in it, nothing is left out, nothing is cut in the middle of a letter, and it takes no longer than its length.
#[test]
fn nothing_of_it_is_slow_or_breaks() {
    let all = [
        Language::Swift,
        Language::TypeScript,
        Language::JavaScript,
        Language::Python,
        Language::Rust,
        Language::Go,
        Language::Shell,
        Language::Json,
        Language::Yaml,
        Language::Css,
        Language::Html,
        Language::Sql,
        Language::Markdown,
    ];
    let odd = [
        "\"",
        "'",
        "`",
        "/*",
        "*/",
        "#",
        "$",
        "${",
        "\\",
        "\\(",
        "(",
        "<",
        "<a",
        "<!--",
        "购物车",
        "é",
        "🛒",
        "r#\"",
        "'\\",
        "@",
        "- ",
        ": ",
        "[",
        "](",
        "**",
        "{",
        "}",
        "\n",
        " ",
        "a",
        "1.",
        "|",
        "&",
    ];
    let mut seed = 7_usize;
    for _ in 0..3_000 {
        let code: String = (0..12)
            .map(|_| {
                seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
                odd[(seed >> 33) % odd.len()]
            })
            .collect();
        for language in all {
            lit(&code, language);
        }
    }
    for part in odd {
        let (code, began) = (part.repeat(20_000), std::time::Instant::now());
        for language in all {
            lit(&code, language);
        }
        assert!(began.elapsed().as_secs() < 5, "{part:?} took {:?}", began.elapsed());
    }
}
