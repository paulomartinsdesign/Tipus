import Foundation
import TipusCore

/// Bracket layers as DesignSpace rules and alternate glyphs (P8).
func runBracketDesignspaceChecks() {
    section("Layers bracket no DesignSpace (P8)")
    func expect(_ name: String, _ ok: Bool) { check(ok, name) }
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/BracketTestFont_v3.glyphs")) else {
        return expect("fixture", false)
    }
    let (alternates, rules) = font.bracketAlternates()
    // glyphsLib 6.16.2 build_masters on the same file: 4 rules, a/b/x alternates.
    expect("4 regras e alternativas a, b, x (como o glyphsLib)",
           rules.count == 4 && Set(alternates.map(\.base)) == ["a", "b", "x"]
           && alternates.allSatisfy { $0.layers.count == font.masters.count })

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("brackets-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("B.designspace")
    let back = (try? DesignspaceFile.write(font, to: url)).flatMap { try? DesignspaceFile.read(url: url) }
    let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    expect("designspace grava <rules> com <sub>", text.components(separatedBy: "<rule ").count - 1 == 4 && text.contains("with=\"x.BRACKET.varAlt02\""))
    func brackets(_ f: FontDocument) -> [String: Int] {
        Dictionary(f.glyphs.map { g in (g.name, g.layers.filter { f.bracketRules(of: $0) != nil }.count) }, uniquingKeysWith: +)
            .filter { $0.value > 0 }
    }
    expect("ler o designspace devolve as layers bracket e tira as alternativas",
           back.map { brackets($0) == brackets(font) && !$0.glyphs.contains { $0.name.contains(".BRACKET.") } } == true)
    let again = back?.bracketAlternates()
    expect("regras iguais depois de ler e gravar de novo",
           again.map { a in Set(a.rules.map { FontDocumentRuleKey($0.box, $0.subs) }) == Set(rules.map { FontDocumentRuleKey($0.box, $0.subs) }) } == true)

    // fontTools' overlayFeatureVariations docstring example.
    func box(_ r: [(String, Double, Double)]) -> VariationBox { VariationBox(r.map { .init(axis: $0.0, min: $0.1, max: $0.2) }) }
    let out = FeatureVariationsProbe.overlay([
        ([box([("wght", 0.5, 1)])], [("dollar", "dollar.rvrn")]),
        ([box([("wght", 0.5, 1)])], [("dollar", "dollar.rvrn")]),
        ([box([("wdth", 0.5, 1)])], [("cent", "cent.rvrn")]),
        ([box([("wght", 0.5, 1), ("wdth", -1, 1)])], [("dollar", "dollar.rvrn")]),
    ])
    expect("overlay igual ao exemplo do fontTools",
           out.count == 3 && out[0].subs.count == 2 && Set(out[0].box.ranges.map(\.axis)) == ["wght", "wdth"]
           && out[1].box.ranges.map(\.axis) == ["wdth"] && out[2].box.ranges.map(\.axis) == ["wght"])
}

struct FontDocumentRuleKey: Hashable {
    var box: VariationBox
    var subs: [String]
    init(_ box: VariationBox, _ subs: Substitutions) {
        self.box = VariationBox(box.ranges.sorted { $0.axis < $1.axis })
        self.subs = subs.map { "\($0.0)>\($0.1)" }.sorted()
    }
}
