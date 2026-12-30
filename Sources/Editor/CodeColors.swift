import AppKit

/// Riconosce le parti del codice con un'espressione regolare per linguaggio. Non è un compilatore: basta per colorare.
enum CodeToken: CaseIterable, Sendable {
    case comment, string, number, keyword, type, function, attribute

    /// Colori del tema predefinito di Xcode, chiaro e scuro.
    @MainActor var color: NSColor { Self.colors[self]! }

    @MainActor private static let colors: [CodeToken: NSColor] = [
        .comment: dynamic(0x5D6C79, 0x7F8C98), .string: dynamic(0xC41A16, 0xFC6A5D), .number: dynamic(0x1C00CF, 0xD0BF69),
        .keyword: dynamic(0x9B2393, 0xFC5FA3), .type: dynamic(0x3900A0, 0x5DD8FF), .function: dynamic(0x326D74, 0x67B7A4),
        .attribute: dynamic(0x643820, 0xFD8F3F),
    ]

    private static func dynamic(_ light: Int, _ dark: Int) -> NSColor {
        func rgb(_ v: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
        let pair = (rgb(light), rgb(dark))
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? pair.0 : pair.1 }
    }
}

@MainActor
enum CodeColors {
    static func tokens(in code: String, _ language: CodeLanguage) -> [(CodeToken, NSRange)] {
        let grammar = grammar(language)
        return grammar.regex.matches(in: code, range: NSRange(location: 0, length: (code as NSString).length)).compactMap { match in
            for (i, token) in grammar.tokens.enumerated() where match.range(at: i + 1).location != NSNotFound { return (token, match.range(at: i + 1)) }
            return nil
        }
    }

    private struct Grammar { var tokens: [CodeToken]; var regex: NSRegularExpression }
    private static var cache: [CodeLanguage: Grammar] = [:]

    private static func grammar(_ language: CodeLanguage) -> Grammar {
        if let known = cache[language] { return known }
        let rules = rules(language)
        // I gruppi interni alle regole non catturano: il gruppo che corrisponde indica la regola.
        let regex = try! NSRegularExpression(pattern: rules.map { "(\($0.1))" }.joined(separator: "|"), options: language == .sql ? [.caseInsensitive, .anchorsMatchLines] : [.anchorsMatchLines])
        let made = Grammar(tokens: rules.map(\.0), regex: regex)
        cache[language] = made
        return made
    }

    private static func words(_ list: String) -> String { "\\b(?:" + list.split(separator: " ").joined(separator: "|") + ")\\b" }

    private static let lineComment = "//.*", blockComment = "/\\*[\\s\\S]*?(?:\\*/|\\z)", hashComment = "(?<![\\w$\\\\{])#.*"
    private static let double = "\"(?:\\\\.|[^\"\\\\\\n])*(?:\"|$)", single = "'(?:\\\\.|[^'\\\\\\n])*(?:'|$)"
    private static let triple = "\"\"\"[\\s\\S]*?(?:\"\"\"|\\z)", backtick = "`(?:\\\\.|[^`\\\\])*(?:`|\\z)"
    private static let character = "'(?:\\\\[^\\n']+|[^'\\\\\\n])'"
    private static let number = "\\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|\\d[\\d_]*(?:\\.\\d[\\d_]*)?(?:[eE][+-]?\\d+)?)\\w*"
    private static let capitalized = "\\b[A-Z]\\w*", call = "\\b[A-Za-z_]\\w*(?=\\s*\\()"

    private static func rules(_ language: CodeLanguage) -> [(CodeToken, String)] {
        func family(_ keywords: String, types: String = "", strings: [String] = [double, single], before: [(CodeToken, String)] = []) -> [(CodeToken, String)] {
            var out: [(CodeToken, String)] = [(.comment, lineComment), (.comment, blockComment)] + before
            out += strings.map { (.string, $0) }
            out += [(.number, number), (.keyword, words(keywords))]
            if !types.isEmpty { out.append((.type, words(types))) }
            return out + [(.type, capitalized), (.function, call)]
        }
        let script = "async await break case catch class const continue debugger default delete do else export extends finally for from function get if import in instanceof let new null of return set static super switch this throw true false try typeof undefined var void while with yield"
        switch language {
        case .swift:
            return family("actor any as associatedtype async await break case catch class continue convenience default defer deinit do dynamic else enum extension fallthrough false fileprivate final for func guard if import in indirect infix init inout internal is lazy let mutating nil nonisolated nonmutating open operator optional override private protocol public repeat required rethrows return self Self some static struct subscript super switch throw throws true try typealias unowned var weak where while",
                          strings: ["#+\"[\\s\\S]*?\"#+", triple, double], before: [(.attribute, "@\\w+|#\\w+")])
        case .python:
            return [(.comment, hashComment), (.string, "\\b[rRbBfFuU]{0,2}(?:\"\"\"[\\s\\S]*?(?:\"\"\"|\\z)|'''[\\s\\S]*?(?:'''|\\z))|(?:\"\"\"[\\s\\S]*?(?:\"\"\"|\\z)|'''[\\s\\S]*?(?:'''|\\z))"),
                    (.string, "(?:\\b[rRbBfFuU]{1,2})?(?:\(double)|\(single))"), (.attribute, "^[ \\t]*@[\\w.]+"), (.number, number),
                    (.keyword, words("and as assert async await break case class continue def del elif else except False finally for from global if import in is lambda match None nonlocal not or pass raise return self True try while with yield")),
                    (.type, words("bool bytes dict float int list object set str tuple")), (.type, capitalized), (.function, call)]
        case .javascript: return family(script, strings: [double, single, backtick])
        case .typescript:
            return family(script + " abstract as declare enum implements interface keyof namespace private protected public readonly type",
                          types: "any boolean never number object string symbol unknown", strings: [double, single, backtick], before: [(.attribute, "@\\w+")])
        case .java:
            return family("abstract assert break case catch class continue default do else enum extends final finally for if implements import instanceof interface native new null package private protected public record return sealed static strictfp super switch synchronized this throw throws transient true false try var void volatile while yield",
                          types: "boolean byte char double float int long short", strings: [triple, double, single], before: [(.attribute, "@\\w+")])
        case .kotlin:
            return family("abstract as break by catch class companion const continue data do else enum false final finally for fun if import in init inline interface internal is lateinit null object open operator out override package private protected public return sealed super suspend this throw true try typealias val var when where while",
                          strings: [triple, double, single], before: [(.attribute, "@\\w+")])
        case .c:
            return family("auto break case const continue default do else enum extern for goto if inline register restrict return sizeof static struct switch typedef union volatile while NULL true false",
                          types: "bool char double float int long short signed unsigned void \\w+_t FILE", before: [(.attribute, "^[ \\t]*#[ \\t]*\\w+")])
        case .cpp:
            return family("alignas alignof auto break case catch class const consteval constexpr constinit const_cast continue co_await co_return co_yield concept decltype default delete do dynamic_cast else enum explicit export extern false final for friend goto if inline mutable namespace new noexcept nullptr operator override private protected public register reinterpret_cast requires return sizeof static static_assert static_cast struct switch template this thread_local throw true try typedef typeid typename union using virtual volatile while",
                          types: "bool char double float int long short signed unsigned void wchar_t \\w+_t string vector map set pair", before: [(.attribute, "^[ \\t]*#[ \\t]*\\w+")])
        case .csharp:
            return family("abstract as async await base break case catch checked class const continue default delegate do else enum event explicit extern false finally fixed for foreach get if implicit in init interface internal is lock namespace new null operator out override params partial private protected public readonly record ref return sealed set sizeof static struct switch this throw true try typeof unsafe using var virtual void volatile when where while yield",
                          types: "bool byte char decimal double dynamic float int long object sbyte short string uint ulong ushort", strings: ["\\$?@\"(?:\"\"|[^\"])*(?:\"|\\z)", double, single], before: [(.attribute, "^[ \\t]*#\\w+")])
        case .go:
            return family("break case chan const continue default defer else fallthrough false for func go goto if import interface iota map nil package range return select struct switch true type var",
                          types: "any bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr", strings: [double, character, backtick])
        case .rust:
            // Gli apostrofi segnano anche le lifetime, che non sono testo.
            return family("as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while",
                          types: "bool char f32 f64 i8 i16 i32 i64 i128 isize str u8 u16 u32 u64 u128 usize", strings: ["\\br#*\"[\\s\\S]*?\"#*", "\"(?:\\\\[\\s\\S]|[^\"\\\\])*(?:\"|\\z)", character],
                          before: [(.attribute, "#!?\\[[^\\]\\n]*\\]|'[a-z_]\\w*\\b(?!')|\\b\\w+!(?=[\\s]*[(\\[{])")])
        case .php:
            return family("abstract and array as break case catch class clone const continue declare default do echo else elseif empty enum extends false final finally fn for foreach function global if implements include include_once instanceof interface isset match namespace new null or print private protected public readonly require require_once return static switch this throw trait true try unset use var while xor yield",
                          types: "bool float int iterable mixed object string void", before: [(.comment, "#(?!\\[).*"), (.attribute, "<\\?(?:php|=)?|\\?>|\\$\\w+")])
        case .ruby:
            return [(.comment, hashComment), (.comment, "^=begin[\\s\\S]*?(?:^=end|\\z)"), (.string, double), (.string, single), (.attribute, "(?<![:\\w]):[A-Za-z_]\\w*|@{1,2}\\w+|\\$\\w+"), (.number, number),
                    (.keyword, words("alias and attr_accessor attr_reader attr_writer begin break case class def defined do else elsif end ensure extend false for if in include loop module next nil not or private protected public puts raise redo require require_relative rescue retry return self super then true undef unless until when while yield")),
                    (.type, capitalized), (.function, call)]
        case .html:
            return [(.comment, "<!--[\\s\\S]*?(?:-->|\\z)"), (.keyword, "<[!/?]?[A-Za-z][\\w:-]*|[/?]?>"), (.string, "(?<==)\\s*(?:\"[^\"]*\"|'[^']*')"),
                    (.attribute, "[\\w:@.-]+(?=\\s*=\\s*[\"'])"), (.number, "&#?\\w+;")]
        case .css:
            return [(.comment, blockComment), (.comment, "(?<!:)//.*"), (.string, double), (.string, single), (.keyword, "@[\\w-]+|![a-z]+"),
                    (.number, "#[0-9a-fA-F]{3,8}\\b(?=[^{}]*[;}])"), (.type, "[.#][A-Za-z_-][\\w-]*(?=[^;{}]*\\{)"), (.type, "::?[a-z-]+(?=[^;{}]*\\{)"),
                    (.attribute, "(?:--|\\$)?[A-Za-z][\\w-]*(?=\\s*:(?!:)[^{};]*(?:[;}]|$))"), (.number, "(?<![\\w-])-?\\d*\\.?\\d+(?:%|[a-z]+)?"), (.function, "[\\w-]+(?=\\()")]
        case .json:
            return [(.attribute, "\"(?:\\\\.|[^\"\\\\\\n])*\"(?=\\s*:)"), (.string, double), (.number, "-?" + number), (.keyword, words("true false null")), (.comment, lineComment)]
        case .sql:
            return [(.comment, "--.*"), (.comment, blockComment), (.string, "'(?:''|[^'])*(?:'|\\z)"), (.attribute, "\"[^\"\\n]*\"|`[^`\\n]*`|[@:]\\w+"), (.number, number),
                    (.keyword, words("add all alter and any as asc begin between by case check column commit constraint create cross database default delete desc distinct drop else end except exists false foreign from full function grant group having if in index inner insert intersect into is join key left like limit not null offset on or order outer over partition primary procedure references replace returning revoke right rollback select set table then to transaction trigger true truncate union unique update using values view when where with")),
                    (.type, words("bigint blob boolean char date datetime decimal double float int integer json numeric real serial smallint text time timestamp uuid varchar")), (.function, call)]
        case .bash:
            return [(.comment, hashComment), (.string, "\"(?:\\\\[\\s\\S]|[^\"\\\\])*(?:\"|\\z)"), (.string, "'[^']*(?:'|\\z)"), (.type, "\\$(?:\\{[^}\\n]*\\}|\\w+|[@*#?$!-])"),
                    (.attribute, "(?<=\\s)--?[A-Za-z][\\w-]*"), (.type, "^[ \\t]*\\w+(?==)"),
                    (.keyword, words("alias break case cd continue declare do done echo elif else esac eval exec exit export fi for function if in local printf read readonly return select set shift source sudo then trap unset until while")),
                    (.number, "(?<![\\w-])\\d+\\b"), (.function, "\\b[A-Za-z_][\\w-]*(?=\\s*\\(\\))")]
        case .r:
            return [(.comment, hashComment), (.string, double), (.string, single), (.number, number),
                    (.keyword, words("break else FALSE for function if in Inf library NA NaN next NULL repeat require return source TRUE while") + "|<<?-|->"), (.function, "\\b[A-Za-z][\\w.]*(?=\\s*\\()")]
        case .matlab:
            return [(.comment, "%\\{[\\s\\S]*?(?:%\\}|\\z)|%.*"), (.string, "(?<![\\w)\\]}'.])'(?:''|[^'\\n])*(?:'|$)"), (.string, double), (.number, number),
                    (.keyword, words("break case catch classdef continue else elseif end for function global if methods otherwise parfor persistent properties return switch try while true false")), (.function, call)]
        case .latex:
            return [(.comment, "(?<!\\\\)%.*"), (.type, "(?<=\\\\begin\\{|\\\\end\\{)[^}\\n]*"), (.keyword, "\\\\(?:[A-Za-z@]+\\*?|.)"), (.string, "\\$\\$[\\s\\S]*?(?:\\$\\$|\\z)|\\$[^$\\n]*\\$"), (.attribute, "[{}\\[\\]&]")]
        }
    }
}
