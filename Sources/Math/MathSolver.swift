import Foundation

/// Calcola le formule che finiscono con un uguale, come le note matematiche di Apple: `$ 2 + 3 = $`.
/// Valori e funzioni scritti nelle formule precedenti (`$ a = 3 $`, `$ f(x) = x^2 $`) si possono usare in quelle dopo.
enum MathSolver {
    static func results(_ blocks: [MathPage.Block]) -> [UUID: String] {
        var scope = GraphScope(), out: [UUID: String] = [:]
        for block in blocks where block.graph == nil {
            guard var text = formula(block.text) else { continue }
            let asks = text.hasSuffix("=") && !text.hasSuffix("<=") && !text.hasSuffix(">=") && !text.hasSuffix("!=")
            if asks { text = String(text.dropLast()).trimmingCharacters(in: .whitespaces) }
            guard let statement = try? GraphParser.parse(text) else { continue }
            switch statement {
            case .constant(let name, let e):
                guard let v = value(e, scope) else { continue }
                scope.constants[name] = v
                if asks { out[block.id] = answer(v) }
            case .function(let name?, let variable, let e): scope.functions[name] = (variable, e)
            case .value(let e) where asks: if let v = value(e, scope) { out[block.id] = answer(v) }
            // Una sola lettera con un valore: `$ a = $`.
            case .function(nil, _, .name(let name)) where asks: if let v = scope.constants[name] { out[block.id] = answer(v) }
            default: continue
            }
        }
        return out
    }

    /// Il contenuto di un blocco che è una sola formula in evidenza.
    private static func formula(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 2, t.first == "$", t.last == "$" else { return nil }
        let inner = t.dropFirst().dropLast()
        return inner.contains("$") ? nil : inner.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func value(_ e: GraphExpr, _ scope: GraphScope) -> Double? {
        guard e.names.subtracting(scope.constants.keys).isEmpty, let f = try? GraphCompiler.compile(e, variables: ["x"], scope: scope) else { return nil }
        let v = f(0)
        return v.isNaN ? nil : v
    }

    /// Il risultato come si scrive in Typst, nel colore del tema.
    private static func answer(_ v: Double) -> String {
        let plain = v.isInfinite ? (v > 0 ? "+oo" : "-oo") : "\"\(GraphText.number(v))\""
        let body = GraphText.exact(v).map { "\(typst($0)) approx \(plain)" } ?? plain
        return "#text(fill: risultato, $\(body)$)"
    }

    private static func typst(_ exact: String) -> String {
        let parts = exact.split(separator: "/", maxSplits: 1).map(String.init)
        var top = parts[0].replacingOccurrences(of: "−", with: "-")
        for (sign, word) in [("√π", " sqrt(pi)"), ("√2", " sqrt(2)"), ("√3", " sqrt(3)"), ("√5", " sqrt(5)"), ("π²", " pi^2"), ("π", " pi"), ("e", " e"), ("ln 2", " ln 2")] where top.contains(sign) {
            top = top.replacingOccurrences(of: sign, with: word); break
        }
        guard parts.count > 1 else { return top }
        return top.hasPrefix("-") ? "-(\(top.dropFirst()))/\(parts[1])" : "(\(top))/\(parts[1])"
    }
}
