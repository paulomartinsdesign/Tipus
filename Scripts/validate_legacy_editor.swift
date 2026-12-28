import AppKit
@testable import Tipus
import TipusCore

func verify(_ condition: Bool, _ message: String) {
    guard condition else { print("FAILED", message); exit(1) }
    print("pass", message)
}

do {
    let output = URL(fileURLWithPath: CommandLine.arguments[1])
    let folder = output.deletingLastPathComponent()
    let source = folder.appendingPathComponent("Original.glyphs")
    let text = #"""
    {
    .appVersion = "1230";
    familyName = "Oficina";
    DisplayStrings = ("/Unavailable",A,"", "/Placeholder");
    versionMajor = 1;
    versionMinor = 006;
    unitsPerEm = 1000;
    userData = {
        // Every byte of the two plugin records must stay.
        vendor = ("007",007,<0010ff>,{ note = "foo//{;}" ; });
        extension = { enabled = "1"; };
    };
    fontMaster = (
        {id = M; weight = Regular; weightValue = 100; capHeight = 700;},
        {id = H; weight = Bold; weightValue = 200; capHeight = 800;}
    );
    glyphs = (
        {glyphname = A; unicode = 0041; layers = (
            {layerId = M; width = 520; paths = (
                {closed = 1; nodes = ("10 0 LINE {label = \"008\";}", "120 730 LINE", "410 0 LINE");}
            );
            anchors = ({name = top; position = "{120, 745}"; userData = { note = "007"; }; });
            background = {paths = ({closed = 1; nodes = ("12 0 LINE", "130 740 LINE", "415 0 LINE");});};
            hints = ({type = Stem; origin = "{0, 0}"; target = "{0, 2}"; horizontal = "0"; });
            annotations = ({position = "{25, 89}"; text = "Atenção"; type = Text;});
            },
            {layerId = H; width = 600; paths = ({closed = 1; nodes = ("20 0 LINE","130 800 LINE","480 0 LINE");});}
        );},
        {glyphname = B; unicode = 0042; layers = (
            {layerId = M; width = 600; components = ({name = A; transform = "{1, 0, 0, 1, 10, 0}";});},
            {layerId = H; width = 620; components = ({name = A;});}
        );}
    );
    instances = (
        {name = Split; manualInterpolation = "1"; interpolationWeight = 150; instanceInterpolations = {
           M = "{0.75, 0.25}"; H = "{0.25, 0.75}";
        }; customParameters = ({name = locl; disabled = 1; value = "007"; extension = 42;});}
    );
    features = ({name = liga; code = "sub A A by B;"; notes = "Preservar";});
    classes = ({name = Upper; code = "A B";});
    featurePrefixes = ({name = Languagesystems; code = "languagesystem DFLT dflt;";});
    kerning = { M = { A = { B = -45; }; }; };
    }
    """#
    let original = Data(([0xef, 0xbb, 0xbf] as [UInt8]) + Array((text + "\n").utf8))
    try original.write(to: source)
    let (font, captured) = try FontFile.readForEditing(url: source)
    guard let captured else { fatalError("expected v2") }
    let tabs = DocumentTabs(font: font)
    var copy = font
    _ = tabs.updating(tabs.texts, in: &copy)
    verify(tabs.texts == ["A"] && font == copy, "unrecognized display strings are preserved while opening a source")
    let changedTabs = tabs.updating(["/B", "/A"], in: &copy)
    verify(copy.displayStrings == ["/Unavailable", "/B", "/Placeholder", "/A"], "only displayed tabs are replaced")
    _ = changedTabs.updating([], in: &copy)
    verify(copy.displayStrings == ["/Unavailable", "/Placeholder"], "closing visible tabs preserves missing glyphs")
    copy = font
    try captured.writeCopy(copy, to: output)
    let unchanged = try Data(contentsOf: output)
    verify(unchanged == original, "byte-identical source including BOM, comments and numeric spellings")
    copy.glyphs[0].layers[0].width = 525
    try captured.writeCopy(copy, to: output)
    let widthOnly = try Data(contentsOf: output)
    let expected = Data(([0xef,0xbb,0xbf] as [UInt8]) + Array((text.replacingOccurrences(of: "width = 520;", with: "width = 525;") + "\n").utf8))
    verify(widthOnly == expected, "a width edit replaces exactly one token")
    copy.familyName = "Oficina QA"
    copy.versionMinor = 9
    copy.glyphs[0].layers[0].paths[0].nodes[0].x = 15.125
    copy.glyphs[0].layers[0].background!.paths[0].nodes[1].y = 755
    copy.glyphs[0].layers[0].anchors[0].y = 760
    copy.glyphs[0].leftKerningGroup = "Left"
    copy.glyphs[0].metricsKeys.right = "=B+10"
    copy.glyphs[1].unicodes = [66, 0x391]
    copy.glyphs[1].layers[0].components[0].transform = [1.25, 0, 0.125, 1, 20.5, -10]
    copy.masters[0].name = "Text"
    copy.masters[0].capHeight = 713
    copy.instances[0].active = false
    copy.instances[0].name = "Split QA"
    copy.instances[0].customParameters[0].disabled = false
    copy.features[0].code = "sub B B by A;"
    copy.classes[0].code = "B A"
    copy.featurePrefixes[0].disabled = true
    copy.kerning = ["M": ["A": ["A": -20], "B": ["A": -5.5]], "H": ["B": ["B": -102]]]
    _ = tabs.updating(["AB"], in: &copy)
    try captured.writeCopy(copy, to: output)
    let result = try FontFile.read(url: output)
    let content = try Data(contentsOf: output)
    let written = String(decoding: content, as: UTF8.self)
    verify(result.glyphs == copy.glyphs && result.kerning == copy.kerning && result.masters == copy.masters,
           "contours, background, shear, anchors, Unicode, master name and kerning round-trip")
    verify(result.instances == copy.instances && result.features == copy.features && result.classes == copy.classes
           && result.featurePrefixes == copy.featurePrefixes, "manual X/Y factors, custom parameters and OpenType edits survive")
    verify(written.contains(#"vendor = ("007",007,<0010ff>,{ note = "foo//{;}" ; });"#)
           && written.contains(#"M = "{0.75, 0.25}"; H = "{0.25, 0.75}";"#)
           && written.contains(#"origin = "{0, 0}"; target = "{0, 2}"; horizontal = "0";"#),
           "unmodeled data, numeric types, original hint references and split factors remain literal")
    let fm = FileManager.default
    let link = folder.appendingPathComponent("Link.glyphs")
    try fm.linkItem(at: source, to: link)
    let redirected = folder.appendingPathComponent("Redirect.glyphs")
    try fm.createSymbolicLink(at: redirected, withDestinationURL: source)
    for url in [source, link, redirected] {
        let blocked: Void? = try? captured.writeCopy(copy, to: url)
        verify(blocked == nil && (try? Data(contentsOf: source)) == original, "protect \(url.lastPathComponent)")
    }
    var unsafe = copy
    unsafe.glyphs[0].layers[0].extra["attr"] = .dict(["color": .number("1")])
    let blocked: Void? = try? captured.writeCopy(unsafe, to: output)
    verify(blocked == nil && (try? Data(contentsOf: output)) == content, "unsupported v3-only changes leave the destination intact")
    let elsewhere = folder.appendingPathComponent("Elsewhere.glyphs")
    try Data("external change".utf8).write(to: source)
    try captured.writeCopy(font, to: elsewhere)
    verify((try? Data(contentsOf: elsewhere)) == original, "copy uses the open snapshot even when disk contents have changed")

    let metricsURL = folder.appendingPathComponent("Metrics.glyphs")
    var metrics = font
    metrics.masters[0].axesValues = [80]
    metrics.instances[0].axesValues = [130]
    metrics.setItalicAngle(8.5, master: 0)
    metrics.setAlignmentZone(12, master: 0, metric: "cap height")
    metrics.glyphs[0].layers[0].addGuide(Guide(x: 10.5, y: 61, angle: 35, name: "local"))
    let added = metrics.glyphs[0].layers[0].addTrueTypeHint(.snap, horizontal: true, nodes: [NodeIndex(path: 0, node: 0)])
    try captured.writeCopy(metrics, to: metricsURL)
    let verified = try FontFile.read(url: metricsURL)
    verify(verified.masters[0].axesValues == [80] && verified.instances[0].axesValues == [130], "design coordinates use legacy master and instance keys")
    verify(verified.masters[0].name == "Regular" && verified.italicAngle(ofMaster: 0) == 8.5
           && verified.alignmentZones(of: verified.masters[0]).first?.position == 700, "italic angle and overshoots remain editable without renaming master")
    verify(added && verified.glyphs[0].layers[0].guides == metrics.glyphs[0].layers[0].guides
           && verified.glyphs[0].layers[0].trueTypeHints.count == 1, "new guides and manual instructions use legacy records")
    var variable = font
    variable.glyphs[0].layers[0].paths[0].nodes.insert(Node(x: 120, y: 460, type: .line), at: 2)
    variable.glyphs[1].layers[1].anchors.append(Anchor(name: "bottom", x: 60, y: -100))
    try captured.writeCopy(variable, to: elsewhere)
    let modified = try FontFile.read(url: elsewhere)
    verify(modified.glyphs == variable.glyphs, "node and anchor insertion keeps existing node metadata")
    var structure = font
    let duplicate = structure.duplicateGlyph(at: 0)
    structure.glyphs[duplicate].layers[0].paths[0].nodes[1].x = 999
    structure.glyphs[0].layers[0].width = 531
    structure.glyphs[0].layers[1].paths.append(structure.glyphs[0].layers[0].paths[0])
    structure.glyphs[1].layers[1].components.append(Component(ref: "B"))
    structure.glyphs.swapAt(0, 2)
    _ = structure.addGlyphs(["C", "D"])
    let layoutURL = folder.appendingPathComponent("Layout.glyphs")
    try captured.writeCopy(structure, to: layoutURL)
    let rearranged = try FontFile.read(url: layoutURL)
    verify(rearranged == structure, "add glyphs, duplicate with background, add paths and components, and reorder in one save")
    var shortened = structure
    shortened.glyphs.removeLast()
    shortened.glyphs.remove(at: 1)
    shortened.glyphs[0].layers[1].components.removeAll()
    shortened.glyphs[1].layers[0].background = nil
    shortened.glyphs[1].layers[0].anchors.removeAll()
    let (_, secondCapture) = try FontFile.readForEditing(url: layoutURL)
    try secondCapture!.writeCopy(shortened, to: elsewhere)
    let shortenedAgain = try FontFile.read(url: elsewhere)
    verify(shortenedAgain == shortened, "removing glyphs and clearing nested arrays preserves all surviving records")
    let subfolder = folder.appendingPathComponent("Sub", isDirectory: true)
    try fm.createDirectory(at: subfolder, withIntermediateDirectories: true)
    let linked = text.replacingOccurrences(of: "width = 520;", with: #"width = 520; backgroundImage = { imagePath = "Images/prova.png"; transform = "{0.8, 0, 0, 1, 23, 4}"; };"#)
    let imageURL = folder.appendingPathComponent("Linked.glyphs")
    try Data(linked.utf8).write(to: imageURL)
    let (withImage, captureImage) = try FontFile.readForEditing(url: imageURL)
    let linkedCopy = subfolder.appendingPathComponent("Copy.glyphs")
    try captureImage!.writeCopy(withImage, to: linkedCopy)
    let movedFile = try String(contentsOf: linkedCopy, encoding: .utf8)
    verify(movedFile == linked.replacingOccurrences(of: "Images/prova.png", with: "../Images/prova.png"), "moving a v2 file updates only the image link, keeping its matrix")
    let protectedURL = folder.appendingPathComponent("Protected.glyphs")
    let recoveryKey = "com.myglyphs.glyphs2Recovery.v1"
    try captured.writeCopy(font, to: protectedURL, protectForGlyphs3: true)
    let safeText = try String(contentsOf: protectedURL, encoding: .utf8)
    let split = #"M = "{0.75, 0.25}"; H = "{0.25, 0.75}";"#
    verify(safeText.contains(recoveryKey) && !safeText.contains(#"note = "007";"#) && safeText.contains(split),
           "compatible copy moves anchor data to the font but keeps editable X/Y factors")
    let zeroed = safeText.replacingOccurrences(of: split, with: "M = 0; H = 0;")
    try Data(zeroed.utf8).write(to: protectedURL)
    let (recovered, recoverySource) = try FontFile.readForEditing(url: protectedURL)
    verify(recovered == font && recoverySource?.hasRecovery == true,
           "recover the full model after a Glyphs 3.5 style reset to zero")
    try recoverySource!.writeCopy(recovered, to: elsewhere)
    let plain = try String(contentsOf: elsewhere, encoding: .utf8)
    let plainModel = try FontFile.read(url: elsewhere)
    verify(plainModel == font && !plain.contains(recoveryKey),
           "return to standard v2 with the anchor attributes restored and no private record")
    let external = safeText.replacingOccurrences(of: split, with: "M = 1; H = 0;")
    let changed = try GlyphsFile.parse(data: Data(external.utf8))
    verify(changed.instances[0].extra["instanceInterpolations"]?.dict?["M"]?.text == "1"
           && changed.extra["userData"]?.dict?[recoveryKey] != nil,
           "respect manual changes in another editor and retain unresolved recovery data")
    let axisTags = ["wght", "wdth", "CUS1", "CUS2", "CUS3", "CUS4"]
    let definitions = axisTags.map { "{Name = Axis; Tag = \($0);}" }.joined(separator: ",")
    let expanded = zeroed.replacingOccurrences(of: "fontMaster = (",
        with: "customParameters = ({name = Axes; value = (\(definitions));}); fontMaster = (")
    let automaticAxes = try GlyphsFile.parse(data: Data(expanded.utf8))
    verify(automaticAxes.axes.map(\.tag) == axisTags && automaticAxes.hasLegacySplitFactors,
           "recover after Glyphs 3.5 adds the standard six positional axes")
    let wider = expanded.replacingOccurrences(of: "interpolationWeight = 150;",
                                               with: "interpolationWeight = 150; interpolationWidth = 110;")
    let changedWidth = try GlyphsFile.parse(data: Data(wider.utf8))
    verify(!changedWidth.hasLegacySplitFactors, "respect a new coordinate in an added axis")
    let differentAxis = expanded.replacingOccurrences(of: "Tag = wdth;", with: "Tag = opsz;")
    let otherAxes = try GlyphsFile.parse(data: Data(differentAxis.utf8))
    verify(!otherAxes.hasLegacySplitFactors, "refuse a changed axis definition")
    let renamed = zeroed.replacingOccurrences(of: "name = Split;", with: "name = Other;")
    let unmatched = try GlyphsFile.parse(data: Data(renamed.utf8))
    verify(unmatched.instances[0].extra["instanceInterpolations"]?.dict?["M"]?.text == "0"
           && unmatched.extra["userData"]?.dict?[recoveryKey] != nil,
           "do not transfer factors to a different style at the same coordinates")
    var ambiguous = font
    ambiguous.instances.append(ambiguous.instances[0])
    let refused: Void? = try? captured.writeCopy(ambiguous, to: elsewhere, protectForGlyphs3: true)
    let unchangedAfterRefusal = try String(contentsOf: elsewhere, encoding: .utf8)
    verify(refused == nil && unchangedAfterRefusal == plain, "refuse ambiguous recovery without overwriting the destination")

    let unitURL = URL(fileURLWithPath: "Fixtures/glyphsLib/GlyphsUnitTestSans.glyphs")
    var (unit, savedUnit) = try FontFile.readForEditing(url: unitURL)
    let widths = unit.stemValues(ofMaster: 0).map { $0 + 2 }
    unit.setStemValues(widths, master: 0)
    unit.masters[0].capHeight = 724
    unit.setAlignmentZone(14, master: 0, metric: "cap height")
    try savedUnit!.writeCopy(unit, to: elsewhere)
    let again = try FontFile.read(url: elsewhere)
    verify(again.stemValues(ofMaster: 0) == widths && again.alignmentZones(of: again.masters[0]).contains { $0.position == 724 && $0.size == 14 },
           "Unit Test Sans retains edited stems and zone attached to changed cap height")
} catch {
    print("FAILED", error.localizedDescription)
    exit(1)
}
