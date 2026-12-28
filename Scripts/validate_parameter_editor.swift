import AppKit
@testable import Tipus
import TipusCore

let _ = NSApplication.shared
func verify(_ ok: Bool, _ label: String) {
    guard ok else { print("FAILED", label); exit(1) }
    print("pass", label)
}
let sample = """
{ .formatVersion = 3; familyName = Parameters; unitsPerEm = 1000;
fontMaster = ({id = m; name = Regular;});
customParameters = (
    {name = Repeat; value = "007"; org.example = {value = (1, "1");};},
    {name = Repeat; value = <0102>; org.example = B; disabled = 1;},
    {name = Repeat; value = {amount = "012";}; org.example = C;}
);
glyphs = ();
}
"""
var font = try GlyphsFile.parse(data: Data(sample.utf8))
let view = CustomParametersView(parameters: font.customParameters)
let table = NSTableView()
func set(_ column: String, _ row: Int, _ value: Any) {
    view.tableView(table, setObjectValue: value, for: NSTableColumn(identifier: .init(column)), row: row)
}
set("value", 0, "007")
set("value", 1, "<0102>")
set("name", 2, "Renamed")
set("on", 1, NSNumber(value: 1))
verify(view.parameters[0].value == .string("007") && view.parameters[1].value == .data(Data([1,2])),
       "committing unchanged cells preserves numeric strings and data")
set("value", 1, "<01ff>")
set("value", 2, "{amount = \"008\"; detail = (1,\"1\");}")
set("value", 0, "\"0009\"")
font.customParameters = view.parameters
let copy = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
let records = copy.extra["customParameters"]!.array!.compactMap(\.dict)
verify(records[0]["org.example"]?.dict?["value"] == .array([.number("1"), .string("1")])
       && records[0]["value"] == .string("0009"), "typed fields on first duplicate")
verify(records[1]["org.example"] == .string("B") && records[1]["disabled"] == nil
       && records[1]["value"] == .data(Data([1,255])), "second duplicate retains fields after enabling and editing")
verify(records[2]["org.example"] == .string("C") && records[2]["name"] == .string("Renamed")
       && records[2]["value"]?.dict?["amount"] == .string("008"), "renaming a parameter keeps its extension options")
