//! Which language code is in, and what is special about each.

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum Language {
    Swift,
    TypeScript,
    JavaScript,
    Python,
    Rust,
    Go,
    Shell,
    Json,
    Yaml,
    Css,
    Html,
    Sql,
    Markdown,
}

/// By what an agent writes above its code, or by the path of a file. Nil: none that is known here.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn code_language(name: &str) -> Option<Language> {
    let file = name.rsplit('/').next().unwrap_or(name);
    let word = file.rsplit('.').next().unwrap_or(file).to_ascii_lowercase();
    Some(match word.as_str() {
        "swift" => Language::Swift,
        "ts" | "tsx" | "mts" | "cts" | "typescript" => Language::TypeScript,
        "js" | "jsx" | "mjs" | "cjs" | "javascript" | "node" => Language::JavaScript,
        "py" | "pyi" | "python" | "python3" => Language::Python,
        "rs" | "rust" => Language::Rust,
        "go" | "golang" => Language::Go,
        "sh" | "bash" | "zsh" | "shell" | "console" | "shellscript" | "zshrc" | "bashrc" | "env" => Language::Shell,
        "json" | "jsonc" | "json5" | "jsonl" | "xcstrings" | "webmanifest" => Language::Json,
        "yml" | "yaml" => Language::Yaml,
        "css" | "scss" | "less" => Language::Css,
        "html" | "htm" | "xml" | "svg" | "vue" | "svelte" | "astro" | "plist" => Language::Html,
        "sql" | "sqlite" | "postgres" | "postgresql" | "mysql" => Language::Sql,
        "md" | "mdx" | "markdown" => Language::Markdown,
        _ => return None,
    })
}

/// How a text begins, and whether it may go on in the next line.
pub(super) struct Quote {
    pub begins: &'static str,
    pub ends: &'static str,
    pub goes_on: bool,
    /// A backslash takes the meaning from what follows.
    pub escapes: bool,
}

const fn quote(mark: &'static str, goes_on: bool) -> Quote {
    Quote { begins: mark, ends: mark, goes_on, escapes: true }
}

const fn raw(mark: &'static str, goes_on: bool) -> Quote {
    Quote { begins: mark, ends: mark, goes_on, escapes: false }
}

/// What one of them is made of, where it is made of words, texts and comments.
pub(super) struct Form {
    /// In the order of the alphabet.
    pub keywords: &'static [&'static str],
    /// Till the end of the line.
    pub comment: &'static [&'static str],
    pub block: Option<(&'static str, &'static str)>,
    /// A comment in a comment has an end of its own.
    pub nests: bool,
    /// The longer before the shorter.
    pub quotes: &'static [Quote],
    /// What begins an attribute.
    pub marks: &'static [u8],
    pub ignores_case: bool,
}

const C: Option<(&str, &str)> = Some(("/*", "*/"));

static SWIFT: Form = Form {
    keywords: &[
        "Any",
        "Self",
        "actor",
        "any",
        "as",
        "associatedtype",
        "async",
        "await",
        "break",
        "case",
        "catch",
        "class",
        "continue",
        "default",
        "defer",
        "deinit",
        "do",
        "else",
        "enum",
        "extension",
        "fallthrough",
        "false",
        "fileprivate",
        "final",
        "for",
        "func",
        "guard",
        "if",
        "import",
        "in",
        "indirect",
        "init",
        "inout",
        "internal",
        "is",
        "isolated",
        "lazy",
        "let",
        "mutating",
        "nil",
        "nonisolated",
        "open",
        "operator",
        "override",
        "private",
        "protocol",
        "public",
        "repeat",
        "required",
        "return",
        "self",
        "some",
        "static",
        "struct",
        "subscript",
        "super",
        "switch",
        "throw",
        "throws",
        "true",
        "try",
        "typealias",
        "unowned",
        "var",
        "weak",
        "where",
        "while",
    ],
    comment: &["//"],
    block: C,
    nests: true,
    quotes: &[quote("\"\"\"", true), quote("\"", false)],
    marks: b"@#",
    ignores_case: false,
};

static SCRIPT: Form = Form {
    keywords: &[
        "abstract",
        "any",
        "as",
        "async",
        "await",
        "boolean",
        "break",
        "case",
        "catch",
        "class",
        "const",
        "continue",
        "debugger",
        "declare",
        "default",
        "delete",
        "do",
        "else",
        "enum",
        "export",
        "extends",
        "false",
        "finally",
        "for",
        "from",
        "function",
        "get",
        "if",
        "implements",
        "import",
        "in",
        "infer",
        "instanceof",
        "interface",
        "is",
        "keyof",
        "let",
        "namespace",
        "never",
        "new",
        "null",
        "number",
        "of",
        "override",
        "private",
        "protected",
        "public",
        "readonly",
        "return",
        "satisfies",
        "set",
        "static",
        "string",
        "super",
        "switch",
        "this",
        "throw",
        "true",
        "try",
        "type",
        "typeof",
        "undefined",
        "unknown",
        "var",
        "void",
        "while",
        "with",
        "yield",
    ],
    comment: &["//"],
    block: C,
    nests: false,
    quotes: &[quote("`", true), quote("\"", false), quote("'", false)],
    marks: b"@",
    ignores_case: false,
};

static PYTHON: Form = Form {
    keywords: &[
        "False", "None", "True", "and", "as", "assert", "async", "await", "break", "case", "class", "continue", "def",
        "del", "elif", "else", "except", "finally", "for", "from", "global", "if", "import", "in", "is", "lambda",
        "match", "nonlocal", "not", "or", "pass", "raise", "return", "self", "try", "while", "with", "yield",
    ],
    comment: &["#"],
    block: None,
    nests: false,
    quotes: &[quote("\"\"\"", true), quote("'''", true), quote("\"", false), quote("'", false)],
    marks: b"@",
    ignores_case: false,
};

static RUST: Form = Form {
    keywords: &[
        "Self", "as", "async", "await", "bool", "break", "char", "const", "continue", "crate", "dyn", "else", "enum",
        "extern", "f32", "f64", "false", "fn", "for", "i128", "i16", "i32", "i64", "i8", "if", "impl", "in", "isize",
        "let", "loop", "match", "mod", "move", "mut", "pub", "ref", "return", "self", "static", "str", "struct",
        "super", "trait", "true", "type", "u128", "u16", "u32", "u64", "u8", "union", "unsafe", "use", "usize",
        "where", "while",
    ],
    comment: &["//"],
    block: C,
    nests: true,
    quotes: &[
        Quote { begins: "r##\"", ends: "\"##", goes_on: true, escapes: false },
        Quote { begins: "r#\"", ends: "\"#", goes_on: true, escapes: false },
        Quote { begins: "r\"", ends: "\"", goes_on: true, escapes: false },
        quote("\"", true),
    ],
    marks: b"#",
    ignores_case: false,
};

static GO: Form = Form {
    keywords: &[
        "any",
        "bool",
        "break",
        "byte",
        "case",
        "chan",
        "const",
        "continue",
        "default",
        "defer",
        "else",
        "error",
        "fallthrough",
        "false",
        "float32",
        "float64",
        "for",
        "func",
        "go",
        "goto",
        "if",
        "import",
        "int",
        "int32",
        "int64",
        "interface",
        "map",
        "nil",
        "package",
        "range",
        "return",
        "rune",
        "select",
        "string",
        "struct",
        "switch",
        "true",
        "type",
        "uint",
        "uint32",
        "uint64",
        "uint8",
        "var",
    ],
    comment: &["//"],
    block: C,
    nests: false,
    quotes: &[raw("`", true), quote("\"", false), quote("'", false)],
    marks: b"",
    ignores_case: false,
};

static SHELL: Form = Form {
    keywords: &[
        "case", "do", "done", "elif", "else", "esac", "exit", "export", "fi", "for", "function", "if", "in", "local",
        "readonly", "return", "select", "set", "source", "then", "time", "trap", "unset", "until", "while",
    ],
    comment: &["#"],
    block: None,
    nests: false,
    quotes: &[quote("\"", true), raw("'", true)],
    marks: b"",
    ignores_case: false,
};

static JSON: Form = Form {
    keywords: &["false", "null", "true"],
    comment: &["//"],
    block: C,
    nests: false,
    quotes: &[quote("\"", false)],
    marks: b"",
    ignores_case: false,
};

static YAML: Form = Form {
    keywords: &["False", "True", "false", "no", "null", "off", "on", "true", "yes"],
    comment: &["#"],
    block: None,
    nests: false,
    quotes: &[quote("\"", false), raw("'", false)],
    marks: b"&*!",
    ignores_case: false,
};

static CSS: Form = Form {
    keywords: &["auto", "inherit", "initial", "none", "unset"],
    comment: &[],
    block: C,
    nests: false,
    quotes: &[quote("\"", false), quote("'", false)],
    marks: b"@",
    ignores_case: false,
};

static SQL: Form = Form {
    keywords: &[
        "add",
        "all",
        "alter",
        "and",
        "as",
        "asc",
        "begin",
        "between",
        "bigint",
        "boolean",
        "by",
        "cascade",
        "case",
        "check",
        "column",
        "commit",
        "conflict",
        "constraint",
        "create",
        "cross",
        "default",
        "delete",
        "desc",
        "distinct",
        "do",
        "drop",
        "else",
        "end",
        "exists",
        "false",
        "foreign",
        "from",
        "full",
        "group",
        "having",
        "if",
        "in",
        "index",
        "inner",
        "insert",
        "integer",
        "into",
        "is",
        "join",
        "key",
        "left",
        "like",
        "limit",
        "not",
        "nothing",
        "null",
        "offset",
        "on",
        "or",
        "order",
        "outer",
        "over",
        "partition",
        "primary",
        "references",
        "returning",
        "right",
        "rollback",
        "select",
        "set",
        "table",
        "text",
        "then",
        "timestamp",
        "transaction",
        "true",
        "union",
        "unique",
        "update",
        "using",
        "values",
        "view",
        "when",
        "where",
        "with",
    ],
    comment: &["--"],
    block: C,
    nests: false,
    quotes: &[
        // Two of them in a row are one that is meant.
        raw("'", true),
        raw("\"", false),
    ],
    marks: b"",
    ignores_case: true,
};

impl Language {
    /// Nothing for those that are mostly words, and are read in a way of their own.
    pub(super) fn form(self) -> Option<&'static Form> {
        Some(match self {
            Language::Swift => &SWIFT,
            Language::TypeScript | Language::JavaScript => &SCRIPT,
            Language::Python => &PYTHON,
            Language::Rust => &RUST,
            Language::Go => &GO,
            Language::Shell => &SHELL,
            Language::Json => &JSON,
            Language::Yaml => &YAML,
            Language::Css => &CSS,
            Language::Sql => &SQL,
            Language::Html | Language::Markdown => return None,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keywords_are_in_order_so_that_they_are_found() {
        for form in [&SWIFT, &SCRIPT, &PYTHON, &RUST, &GO, &SHELL, &JSON, &YAML, &CSS, &SQL] {
            assert!(form.keywords.is_sorted(), "{:?}", form.keywords);
        }
    }
}
