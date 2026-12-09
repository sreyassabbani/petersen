pub(crate) enum LabelPart<'a> {
    Text(&'a str),
    Greek { source: &'a str, glyph: char },
}

/// Keep source slices so the canvas and Typst export interpret the same inserts.
pub(crate) fn parts(label: &str) -> Vec<LabelPart<'_>> {
    let mut dollars = label.match_indices('$');
    let mut parts = Vec::new();
    let mut start = 0;
    while let (Some((open, _)), Some((close, _))) = (dollars.next(), dollars.next()) {
        if let Some(glyph) = greek(&label[open + 1..close]) {
            if start < open {
                parts.push(LabelPart::Text(&label[start..open]));
            }
            parts.push(LabelPart::Greek {
                source: &label[open..=close],
                glyph,
            });
            start = close + 1;
        }
    }
    if start < label.len() {
        parts.push(LabelPart::Text(&label[start..]));
    }
    parts
}

fn greek(name: &str) -> Option<char> {
    let glyph = match name {
        "alpha" | "Alpha" => 'α',
        "beta" | "Beta" => 'β',
        "gamma" | "Gamma" => 'γ',
        "delta" | "Delta" => 'δ',
        "epsilon" | "Epsilon" => 'ε',
        "zeta" | "Zeta" => 'ζ',
        "eta" | "Eta" => 'η',
        "theta" | "Theta" => 'θ',
        "iota" | "Iota" => 'ι',
        "kappa" | "Kappa" => 'κ',
        "lambda" | "Lambda" => 'λ',
        "mu" | "Mu" => 'μ',
        "nu" | "Nu" => 'ν',
        "xi" | "Xi" => 'ξ',
        "omicron" | "Omicron" => 'ο',
        "pi" | "Pi" => 'π',
        "rho" | "Rho" => 'ρ',
        "sigma" | "Sigma" => 'σ',
        "tau" | "Tau" => 'τ',
        "upsilon" | "Upsilon" => 'υ',
        "phi" | "Phi" => 'φ',
        "chi" | "Chi" => 'χ',
        "psi" | "Psi" => 'ψ',
        "omega" | "Omega" => 'ω',
        _ => return None,
    };
    Some(if name.as_bytes()[0].is_ascii_uppercase() {
        glyph.to_uppercase().next().unwrap()
    } else {
        glyph
    })
}
