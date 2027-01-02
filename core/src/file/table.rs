use crate::wire::basic::Whole;

/// A table that was written as text, with a comma, a semicolon or a tab between its cells. The page asks for the rows that it shows.
#[derive(Debug)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Object))]
pub struct FileTable {
    text: String,
    /// Where each cell is in the text, and whether it was in quotes that have to be taken off.
    cells: Vec<(u32, u32, bool)>,
    /// Where the cells of each row begin. One more than there are rows.
    rows: Vec<u32>,
    columns: Vec<TableColumn>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct TableColumn {
    pub name: String,
    /// Letters of its longest cell, as far as its first rows say.
    pub width: Whole,
    /// Its cells stand at the end, as numbers do.
    pub is_number: bool,
}

/// Rows by which the width of a column is told.
const LOOKED: usize = 400;

#[cfg_attr(feature = "uniffi", uniffi::export)]
impl FileTable {
    #[cfg_attr(feature = "uniffi", uniffi::constructor)]
    pub fn new(text: String, is_tabbed: bool) -> Self {
        let first = text.lines().next().unwrap_or_default();
        let between = if is_tabbed || first.contains('\t') && !first.contains(',') {
            b'\t'
        } else if first.matches(';').count() > first.matches(',').count() {
            b';'
        } else {
            b','
        };
        let (cells, rows) = cut(text.as_bytes(), between);
        let mut table = FileTable { text, cells, rows, columns: Vec::new() };
        table.columns = table.looked();
        table
    }

    pub fn columns(&self) -> Vec<TableColumn> {
        self.columns.clone()
    }

    /// Without the first one, which has the names.
    pub fn count(&self) -> Whole {
        Whole(self.rows.len().saturating_sub(2) as i64)
    }

    pub fn rows(&self, start: Whole, count: Whole) -> Vec<Vec<String>> {
        let start = usize::try_from(start.0).unwrap_or(0) + 1;
        let end = (start + usize::try_from(count.0).unwrap_or(0)).min(self.rows.len().saturating_sub(1));
        (start..end).map(|row| (0..self.columns.len()).map(|column| self.cell(row, column)).collect()).collect()
    }
}

impl FileTable {
    fn cell(&self, row: usize, column: usize) -> String {
        let at = self.rows[row] as usize + column;
        if at >= self.rows[row + 1] as usize {
            return String::new();
        }
        let (start, end, is_quoted) = self.cells[at];
        let text = &self.text[start as usize..end as usize];
        let text = if is_quoted { text.replace("\"\"", "\"") } else { text.trim().to_owned() };
        // A cell is one line.
        if text.contains('\n') { text.split_whitespace().collect::<Vec<_>>().join(" ") } else { text }
    }

    fn looked(&self) -> Vec<TableColumn> {
        let rows = self.rows.len().saturating_sub(1);
        let most = (0..rows.min(LOOKED)).map(|row| self.rows[row + 1] - self.rows[row]).max().unwrap_or(0);
        let columns = (0..most as usize).map(|column| {
            let (mut width, mut numbers, mut filled) = (0, 0, 0);
            for row in 0..rows.min(LOOKED) {
                let cell = self.cell(row, column);
                // Chinese is twice as wide.
                width = width.max(cell.chars().map(|sign| if sign as u32 > 0x2E7F { 2 } else { 1 }).sum());
                if row > 0 && !cell.is_empty() {
                    filled += 1;
                    numbers += usize::from(is_number(&cell));
                }
            }
            let name = if rows > 0 { self.cell(0, column) } else { String::new() };
            TableColumn { name, width: Whole(width), is_number: filled > 0 && numbers * 10 >= filled * 9 }
        });
        columns.collect()
    }
}

fn is_number(cell: &str) -> bool {
    let plain = cell.trim_start_matches(['-', '+', '$', '€', '£', '¥']).trim_end_matches('%');
    plain.starts_with(|sign: char| sign.is_ascii_digit() || sign == '.')
        && plain.bytes().all(|byte| byte.is_ascii_digit() || b".,eE-+_".contains(&byte))
}

fn cut(text: &[u8], between: u8) -> (Vec<(u32, u32, bool)>, Vec<u32>) {
    let (mut cells, mut rows, mut at) = (Vec::with_capacity(text.len() / 8), vec![0], 0);
    while at < text.len() {
        let is_quoted = text[at] == b'"';
        let start = if is_quoted { at + 1 } else { at };
        let mut end = start;
        if is_quoted {
            // Two quotes are one that is meant.
            while end < text.len() && (text[end] != b'"' || text.get(end + 1) == Some(&b'"')) {
                end += if text[end] == b'"' { 2 } else { 1 };
            }
            end = end.min(text.len());
            at = end;
        }
        while at < text.len() && text[at] != between && text[at] != b'\n' {
            at += 1;
        }
        cells.push((start as u32, if is_quoted { end } else { at } as u32, is_quoted));
        let ends_row = at >= text.len() || text[at] == b'\n';
        at += 1;
        if ends_row {
            rows.push(cells.len() as u32);
        } else if at == text.len() {
            // Nothing after the last comma is an empty cell too.
            cells.push((at as u32, at as u32, false));
            rows.push(cells.len() as u32);
        }
    }
    (cells, rows)
}
