import Foundation
import TipusCore

/// Axis maps for DesignSpace, checked against glyphsLib's output (P8).
func runAxisMapChecks() {
    section("Mapeamento de eixos (P8)")
    func expect(_ name: String, _ ok: Bool) { check(ok, name) }
    guard let unit = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        return expect("fixtures", false)
    }
    // glyphsLib 6.16.2 to_designspace on the same file.
    let map = unit.axisMap(0)
    expect("mapa do weightClass das instâncias igual ao glyphsLib",
           map?.points.map(\.user) == [100, 200, 300, 357, 400, 500, 700, 900]
           && map?.points.map(\.design) == [17, 30, 55, 75, 90, 133, 179, 220]
           && map?.minimum == 100 && map?.defaultValue == 400 && map?.maximum == 900)
    var mapped = unit
    mapped.extra["customParameters"] = .array((unit.extra["customParameters"]?.array ?? []) + [
        .dict(["name": .string("Axis Mappings"),
               "value": .dict(["wght": .dict(["100": .number("17"), "400": .number("90"), "900": .number("220")])])])])
    expect("Axis Mappings da fonte vale mais que as instâncias",
           mapped.axisMap(0)?.points.map(\.user) == [100, 400, 900] && mapped.axisMap(0)?.defaultValue == 400)

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("axismap-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("Unit.designspace")
    let back = (try? DesignspaceFile.write(unit, to: url)).flatMap { try? DesignspaceFile.read(url: url) }
    let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    expect("designspace grava <map> e o eixo em coordenadas de usuário",
           text.contains("<map input=\"357\" output=\"75\"/>") && text.contains("minimum=\"100\" maximum=\"900\" default=\"400\""))
    expect("ler o designspace devolve os masters em design e o mapa como Axis Location",
           back.map { b in b.masters.map(\.axesValues) == unit.masters.map(\.axesValues) && b.axisMap(0)?.points.count ?? 0 >= 2 } == true)

    // Editing "Axis Mappings": parse, set, read back after saving, clear.
    if var edited = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) {
        let tag = edited.axes[0].tag
        let pairs = FontDocument.parseAxisPairs("100=17, 400=60,900=220") ?? []
        edited.setAxisMappings([tag: pairs])
        let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(edited).utf8))
        let map = reread?.axisMap(0)
        var cleared = edited
        cleared.setAxisMappings([:])
        check(pairs.count == 3 && reread?.axisMappings(tag: tag)?.map(\.design) == [17, 60, 220]
              && map?.points.map(\.user) == [100, 400, 900] && map?.minimum == 100 && map?.maximum == 900
              && cleared.axisMappings(tag: tag) == nil && FontDocument.parseAxisPairs("100:17") == nil,
              "Axis Mappings editado: lido, gravado, usado no mapa e removido")
    }

    // Origin master: glyphsLib's choices for these master names, then the parameter.
    func origin(_ names: [String]) -> String? {
        var f = FontDocument()
        f.masters = names.enumerated().map { FontMaster(id: "m\($0.offset)", name: $0.element) }
        return f.originMaster?.name
    }
    var withParam = unit
    withParam.setOriginMaster(id: unit.masters.last!.id)
    check(origin(["Light", "Bold"]) == "Light" && origin(["Condensed Light", "Condensed Bold", "Condensed Regular"]) == "Condensed Regular"
          && origin(["Thin Italic", "Black Italic", "Italic"]) == "Italic" && origin(["A", "B"]) == "A"
          && withParam.originMaster?.id == unit.masters.last!.id,
          "origem da variável: regras do glyphsLib e parâmetro Variable Font Origin")

    // A Virtual Master widens an axis with no user/design map (here CornerTest's weight).
    if var corner = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Corners/CornerTest.glyphs")) {
        let before = corner.axisBounds.first?.max
        var params = corner.extra["customParameters"]?.array ?? []
        params.append(.dict(["name": .string("Virtual Master"),
                             "value": .array([.dict(["Axis": .string("Weight"), "Location": .number("300")])])]))
        corner.extra["customParameters"] = .array(params)
        check(before == 200 && corner.axisBounds.first?.max == 300 && corner.axisBounds.first?.min == 100,
              "Virtual Master estende o eixo sem mapa (200 → 300), como o glyphsLib")
    }
}
