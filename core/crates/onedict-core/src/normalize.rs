//! Headword normalization (PRD §3): NFKD → strip diacritics → lowercase →
//! drop whitespace & punctuation. Used for case- and accent-insensitive
//! matching. The *original* headword is always kept for display.

use unicode_normalization::UnicodeNormalization;

/// Normalize a headword or query string for matching.
pub fn normalize(input: &str) -> String {
    input
        .nfkd()
        .filter(|&c| !is_combining_mark(c))
        .flat_map(char::to_lowercase)
        .filter(|&c| !c.is_whitespace() && !is_strippable_punct(c))
        .collect()
}

/// Combining diacritical marks that NFKD splits off (so "é" → "e").
fn is_combining_mark(c: char) -> bool {
    matches!(c as u32,
        0x0300..=0x036F   // Combining Diacritical Marks
        | 0x1AB0..=0x1AFF // Combining Diacritical Marks Extended
        | 0x1DC0..=0x1DFF // Combining Diacritical Marks Supplement
        | 0x20D0..=0x20FF // Combining Diacritical Marks for Symbols
        | 0xFE20..=0xFE2F // Combining Half Marks
    )
}

/// Punctuation/symbols removed before matching so "co-operate" == "cooperate".
/// CJK characters are never stripped (they are content, not punctuation).
fn is_strippable_punct(c: char) -> bool {
    if c.is_ascii_punctuation() {
        return true;
    }
    matches!(c,
        '·' | '‧' | '・' | '‐' | '–' | '—' | '’' | '‘' | '“' | '”' | '…' | '　'
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strips_accents_and_case() {
        assert_eq!(normalize("Café"), "cafe");
        assert_eq!(normalize("naïve"), "naive");
        assert_eq!(normalize("RÉSUMÉ"), "resume");
    }

    #[test]
    fn strips_punct_and_space() {
        assert_eq!(normalize("co-operate"), "cooperate");
        assert_eq!(normalize(" a b c "), "abc");
        assert_eq!(normalize("ser·en·dip·i·ty"), "serendipity");
    }

    #[test]
    fn keeps_cjk() {
        assert_eq!(normalize("图书馆"), "图书馆");
        assert_eq!(normalize("學而時習之"), "學而時習之");
    }
}
