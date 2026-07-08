//! Word-form reduction (PRD §3 / README F2): rule-based inflection stripping
//! (-s/-es/-ies/-ed/-ing/-er/-est) plus an irregular-verb exception table.
//!
//! `candidates()` returns possible base forms for a surface word; the query
//! layer searches each and marks any hit as "词形还原". Over-generation is
//! fine — the index filters candidates down to words that actually exist.

use std::collections::HashSet;

/// Return distinct candidate lemmas for `word` (lowercased ASCII expected).
/// Does not include `word` itself.
pub fn candidates(word: &str) -> Vec<String> {
    let w = word.to_ascii_lowercase();
    let mut out: Vec<String> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    let mut push = |cand: String, out: &mut Vec<String>| {
        if !cand.is_empty() && cand != w && seen.insert(cand.clone()) {
            out.push(cand);
        }
    };

    // Irregular forms take priority but rules still run (cheap, index filters).
    if let Some(base) = irregular_base(&w) {
        push(base.to_string(), &mut out);
    }

    let b = w.as_bytes();
    let n = b.len();
    let ends = |suf: &str| w.ends_with(suf);

    // Plurals / 3rd person singular.
    if ends("ies") && n > 3 {
        push(format!("{}y", &w[..n - 3]), &mut out); // studies → study
    }
    if ends("ves") && n > 3 {
        push(format!("{}f", &w[..n - 3]), &mut out); // leaves → leaf
        push(format!("{}fe", &w[..n - 3]), &mut out); // knives → knife
    }
    if ends("es") && n > 2 {
        push(w[..n - 2].to_string(), &mut out); // boxes → box
    }
    if ends("s") && !ends("ss") && n > 1 {
        push(w[..n - 1].to_string(), &mut out); // cats → cat
    }

    // Past tense / participle.
    if ends("ied") && n > 3 {
        push(format!("{}y", &w[..n - 3]), &mut out); // tried → try
    }
    if ends("ed") && n > 2 {
        push(w[..n - 2].to_string(), &mut out); // walked → walk
        push(w[..n - 1].to_string(), &mut out); // used → use
        if let Some(base) = undouble(&w[..n - 2]) {
            push(base, &mut out); // stopped → stop
        }
    }

    // Present participle / gerund.
    if ends("ing") && n > 3 {
        push(w[..n - 3].to_string(), &mut out); // reading → read
        push(format!("{}e", &w[..n - 3]), &mut out); // making → make
        if let Some(base) = undouble(&w[..n - 3]) {
            push(base, &mut out); // running → run
        }
    }

    // Comparatives / superlatives.
    if ends("est") && n > 3 {
        push(w[..n - 3].to_string(), &mut out); // fastest → fast
        push(w[..n - 2].to_string(), &mut out); // largest → large
        if let Some(base) = undouble(&w[..n - 3]) {
            push(base, &mut out); // biggest → big
        }
    }
    if ends("er") && n > 2 {
        push(w[..n - 2].to_string(), &mut out); // faster → fast
        push(w[..n - 1].to_string(), &mut out); // larger → large
        if let Some(base) = undouble(&w[..n - 2]) {
            push(base, &mut out); // bigger → big
        }
    }

    // Latin / Greek plurals — these forms only exist as plurals, so dictionaries
    // that key just the singular (剑桥/柯林斯 keep "abacus", not "abaci") are
    // otherwise unreachable. Over-generation is filtered by the index.
    if ends("i") && n > 1 {
        push(format!("{}us", &w[..n - 1]), &mut out); // cacti→cactus, foci→focus, abaci→abacus
    }
    if ends("ae") && n > 2 {
        push(format!("{}a", &w[..n - 2]), &mut out); // algae→alga, larvae→larva
    }
    if ends("ices") && n > 4 {
        push(format!("{}ix", &w[..n - 4]), &mut out); // matrices→matrix, appendices→appendix
        push(format!("{}ex", &w[..n - 4]), &mut out); // indices→index, vertices→vertex
    }
    if ends("es") && n > 2 {
        push(format!("{}is", &w[..n - 2]), &mut out); // analyses→analysis, crises→crisis
    }
    if ends("a") && n > 1 {
        push(format!("{}um", &w[..n - 1]), &mut out); // data→datum, media→medium
        push(format!("{}on", &w[..n - 1]), &mut out); // criteria→criterion, phenomena→phenomenon
    }

    out
}

/// Undo a doubled final consonant ("stopp" → "stop", "runn" → "run").
fn undouble(stem: &str) -> Option<String> {
    let b = stem.as_bytes();
    let n = b.len();
    if n >= 2 && b[n - 1] == b[n - 2] && b[n - 1].is_ascii_alphabetic() && !is_vowel(b[n - 1]) {
        Some(stem[..n - 1].to_string())
    } else {
        None
    }
}

fn is_vowel(c: u8) -> bool {
    matches!(c, b'a' | b'e' | b'i' | b'o' | b'u')
}

/// Map an irregular inflected form to its base (lemma). Compact, high-frequency
/// table; extensible toward the ~600-entry set called for in the README.
fn irregular_base(w: &str) -> Option<&'static str> {
    // (surface form, base) pairs. Covers the most common English irregulars.
    const TABLE: &[(&str, &str)] = &[
        ("was", "be"), ("were", "be"), ("been", "be"), ("am", "be"), ("is", "be"), ("are", "be"),
        ("had", "have"), ("has", "have"),
        ("did", "do"), ("does", "do"), ("done", "do"),
        ("went", "go"), ("gone", "go"), ("goes", "go"),
        ("made", "make"),
        ("said", "say"), ("says", "say"),
        ("got", "get"), ("gotten", "get"),
        ("came", "come"),
        ("took", "take"), ("taken", "take"),
        ("saw", "see"), ("seen", "see"),
        ("knew", "know"), ("known", "know"),
        ("thought", "think"),
        ("found", "find"),
        ("gave", "give"), ("given", "give"),
        ("told", "tell"),
        ("became", "become"),
        ("left", "leave"),
        ("felt", "feel"),
        ("brought", "bring"),
        ("began", "begin"), ("begun", "begin"),
        ("kept", "keep"),
        ("held", "hold"),
        ("wrote", "write"), ("written", "write"),
        ("stood", "stand"),
        ("heard", "hear"),
        ("let", "let"),
        ("meant", "mean"),
        ("set", "set"),
        ("met", "meet"),
        ("ran", "run"),
        ("paid", "pay"),
        ("sat", "sit"),
        ("spoke", "speak"), ("spoken", "speak"),
        ("lay", "lie"), ("lain", "lie"),
        ("led", "lead"),
        ("read", "read"),
        ("grew", "grow"), ("grown", "grow"),
        ("lost", "lose"),
        ("fell", "fall"), ("fallen", "fall"),
        ("sent", "send"),
        ("built", "build"),
        ("understood", "understand"),
        ("drew", "draw"), ("drawn", "draw"),
        ("broke", "break"), ("broken", "break"),
        ("spent", "spend"),
        ("cut", "cut"),
        ("rose", "rise"), ("risen", "rise"),
        ("drove", "drive"), ("driven", "drive"),
        ("bought", "buy"),
        ("wore", "wear"), ("worn", "wear"),
        ("chose", "choose"), ("chosen", "choose"),
        ("ate", "eat"), ("eaten", "eat"),
        ("caught", "catch"),
        ("taught", "teach"),
        ("flew", "fly"), ("flown", "fly"),
        ("threw", "throw"), ("thrown", "throw"),
        ("swam", "swim"), ("swum", "swim"),
        ("sang", "sing"), ("sung", "sing"),
        ("drank", "drink"), ("drunk", "drink"),
        ("rang", "ring"), ("rung", "ring"),
        ("sank", "sink"), ("sunk", "sink"),
        ("won", "win"),
        ("shot", "shoot"),
        ("hung", "hang"),
        ("slept", "sleep"),
        ("dealt", "deal"),
        ("bore", "bear"), ("born", "bear"), ("borne", "bear"),
        ("beat", "beat"), ("beaten", "beat"),
        ("hid", "hide"), ("hidden", "hide"),
        ("bit", "bite"), ("bitten", "bite"),
        ("rode", "ride"), ("ridden", "ride"),
        ("shook", "shake"), ("shaken", "shake"),
        ("stole", "steal"), ("stolen", "steal"),
        ("froze", "freeze"), ("frozen", "freeze"),
        ("spread", "spread"),
        ("put", "put"),
        ("hit", "hit"),
        ("cost", "cost"),
        ("children", "child"),
        ("men", "man"), ("women", "woman"),
        ("feet", "foot"), ("teeth", "tooth"),
        ("geese", "goose"), ("mice", "mouse"),
        ("people", "person"),
    ];
    TABLE.iter().find(|(form, _)| *form == w).map(|(_, base)| *base)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn has(word: &str, base: &str) -> bool {
        candidates(word).iter().any(|c| c == base)
    }

    #[test]
    fn regular_rules() {
        assert!(has("studies", "study"));
        assert!(has("boxes", "box"));
        assert!(has("cats", "cat"));
        assert!(has("walked", "walk"));
        assert!(has("used", "use"));
        assert!(has("running", "run"));
        assert!(has("making", "make"));
        assert!(has("bigger", "big"));
        assert!(has("largest", "large"));
        assert!(has("tried", "try"));
        assert!(has("knives", "knife"));
    }

    #[test]
    fn latin_greek_plurals() {
        assert!(has("abaci", "abacus"));
        assert!(has("cacti", "cactus"));
        assert!(has("fungi", "fungus"));
        assert!(has("algae", "alga"));
        assert!(has("matrices", "matrix"));
        assert!(has("indices", "index"));
        assert!(has("analyses", "analysis"));
        assert!(has("crises", "crisis"));
        assert!(has("data", "datum"));
        assert!(has("criteria", "criterion"));
    }

    #[test]
    fn irregulars() {
        assert!(has("went", "go"));
        assert!(has("children", "child"));
        assert!(has("mice", "mouse"));
        assert!(has("thought", "think"));
        assert!(has("was", "be"));
        assert!(has("feet", "foot"));
    }

    #[test]
    fn no_self_reference() {
        assert!(!candidates("cat").contains(&"cat".to_string()));
    }
}
