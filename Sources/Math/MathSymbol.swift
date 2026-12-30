import Foundation

/// Un pezzo di Typst da inserire con un clic. "▮" è il posto del cursore.
struct MathSymbol: Identifiable, Hashable, Sendable {
    static let cursor = "▮"
    let label: String
    let text: String
    let name: String
    /// Sta fuori dalle formule.
    var isBlock = false
    var id: String { name }

    init(_ label: String, _ text: String, _ name: String, block: Bool = false) { self.label = label; self.text = text; self.name = name; isBlock = block }

    static let groups: [(name: String, wide: Bool, symbols: [MathSymbol])] = [
        ("Formule", false, [
            .init("a⁄b", "(▮)/()", "Frazione"), .init("xⁿ", "^(▮)", "Esponente"), .init("xₙ", "_(▮)", "Pedice"), .init("√", "sqrt(▮)", "Radice quadrata"), .init("ⁿ√", "root(n, ▮)", "Radice ennesima"),
            .init("|x|", "abs(▮)", "Valore assoluto"), .init("‖v‖", "norm(▮)", "Norma"), .init("v⃗", "arrow(▮)", "Vettore"), .init("x̄", "overline(▮)", "Barra sopra"), .init("( ⁿₖ)", "binom(n, ▮)", "Coefficiente binomiale"),
            .init("{", "cases(▮ \"se\" x < 0, x \"se\" x >= 0)", "Definizione a tratti"), .init("[ ⋮ ]", "mat(▮, 0; 0, 1)", "Matrice"),
        ]),
        ("Analisi", false, [
            .init("lim", "lim_(x -> ▮)", "Limite"), .init("d/dx", "(dif ▮)/(dif x)", "Derivata"), .init("∂", "(partial ▮)/(partial x)", "Derivata parziale"), .init("∫", "integral ▮ dif x", "Integrale"), .init("∫ₐᵇ", "integral_(a)^(b) ▮ dif x", "Integrale definito"),
            .init("∬", "integral.double_D ▮ dif x dif y", "Integrale doppio"), .init("∮", "integral.cont ▮", "Integrale di linea chiuso"), .init("∑", "sum_(n=1)^oo ▮", "Sommatoria"), .init("∏", "product_(n=1)^oo ▮", "Produttoria"), .init("∇", "nabla ", "Nabla"), .init("∞", "oo ", "Infinito"),
        ]),
        ("Relazioni", false, [
            .init("≠", "!= ", "Diverso"), .init("≤", "<= ", "Minore o uguale"), .init("≥", ">= ", "Maggiore o uguale"), .init("≈", "approx ", "Circa uguale"), .init("∼", "tilde ", "Asintotico"), .init("≡", "equiv ", "Equivalente"), .init("±", "plus.minus ", "Più o meno"), .init("·", "dot ", "Prodotto"), .init("×", "times ", "Prodotto vettoriale"),
            .init("→", "-> ", "Tende a"), .init("↦", "|-> ", "Associa"), .init("⇒", "=> ", "Implica"), .init("⇔", "<=> ", "Se e solo se"),
        ]),
        ("Insiemi e logica", false, [
            .init("∈", "in ", "Appartiene"), .init("∉", "in.not ", "Non appartiene"), .init("⊂", "subset ", "Sottoinsieme"), .init("⊆", "subset.eq ", "Sottoinsieme o uguale"), .init("∪", "union ", "Unione"), .init("∩", "inter ", "Intersezione"), .init("∖", "without ", "Differenza"), .init("∅", "emptyset ", "Insieme vuoto"),
            .init("∀", "forall ", "Per ogni"), .init("∃", "exists ", "Esiste"), .init("¬", "not ", "Negazione"), .init("∧", "and ", "E logico"), .init("∨", "or ", "O logico"),
            .init("ℕ", "NN ", "Naturali"), .init("ℤ", "ZZ ", "Interi"), .init("ℚ", "QQ ", "Razionali"), .init("ℝ", "RR ", "Reali"), .init("ℂ", "CC ", "Complessi"),
        ]),
        ("Lettere greche", false, [
            ("α", "alpha"), ("β", "beta"), ("γ", "gamma"), ("δ", "delta"), ("ε", "epsilon"), ("ζ", "zeta"), ("η", "eta"), ("θ", "theta"), ("λ", "lambda"), ("μ", "mu"), ("ξ", "xi"), ("π", "pi"), ("ρ", "rho"), ("σ", "sigma"), ("τ", "tau"), ("φ", "phi"), ("χ", "chi"), ("ψ", "psi"), ("ω", "omega"),
            ("Γ", "Gamma"), ("Δ", "Delta"), ("Θ", "Theta"), ("Λ", "Lambda"), ("Σ", "Sigma"), ("Φ", "Phi"), ("Ψ", "Psi"), ("Ω", "Omega"),
        ].map { MathSymbol($0.0, $0.1 + " ", $0.1) }),
        ("Blocchi", true, [
            .init("Titolo", "= ▮", "Titolo", block: true), .init("Elenco", "- ▮", "Elenco puntato", block: true), .init("Numerato", "+ ▮", "Elenco numerato", block: true), .init("Tabella", "#table(columns: 2,\n  [▮], [],\n  [], [],\n)", "Tabella", block: true),
            .init("Definizione", "#definizione[▮]", "Definizione", block: true), .init("Teorema", "#teorema[▮]", "Teorema", block: true), .init("Dimostrazione", "#dimostrazione[▮]", "Dimostrazione", block: true), .init("Esempio", "#esempio[▮]", "Esempio", block: true),
        ]),
    ]
}
