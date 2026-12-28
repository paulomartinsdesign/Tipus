# Fixtures

Open-source `.glyphs` sources used by `swift run TipusSelfTest` for parser,
round-trip and export checks. Third-party sources are pinned to the commits
below and include the upstream license in their respective folders.

| File | Source | Commit | License | Format |
|---|---|---|---|---|
| `glyphsLib/GlyphsUnitTestSans.glyphs` | [googlefonts/glyphsLib](https://github.com/googlefonts/glyphsLib) `tests/data/` | `edf5ce51` | Apache-2.0 | 2 |
| `glyphsLib/GlyphsUnitTestSans3.glyphs` | same | `edf5ce51` | Apache-2.0 | 3 |
| `glyphsLib/BraceTestFontV3.glyphs` | same | `edf5ce51` | Apache-2.0 | 3 |
| `glyphsLib/BracketTestFont_v3.glyphs` | same | `edf5ce51` | Apache-2.0 | 3 |
| `SixCaps/SixCaps.glyphs` | [googlefonts/sixcaps](https://github.com/googlefonts/sixcaps) `sources/` | `de9fac49` | OFL-1.1 | 3 |
| `Format4/MinimalV4.glyphs` | written for this project from the public GlyphsSDK format 4 specification | — | [MIT](../LICENSE) | 4 |
| `Color/ColorPalettes.glyphs` | written for this project (color palette layers, "Color Palettes" parameter) from the public GlyphsSDK format 3 specification | — | [MIT](../LICENSE) | 3 |
| `Corners/CornerTest.glyphs` | written for this project by `Corners/make_corner_test.py` | — | [MIT](../LICENSE) | 3 |
| `Quantico/Quantico-Regular.glyphs` | [googlefonts/quantico](https://github.com/googlefonts/quantico) `sources/` | `1a0cb108` | OFL-1.1 | 3 |

The following examples were created for Tipus and are covered by the
[project's MIT license](../LICENSE). They are used only for testing.

- `Color/Gradients.glyphs` exercises gradient geometry and color stops.
- `Plugins/DiamondTool.gsplugin` and `Plugins/MeasureWidth.gsplugin` exercise the local Python plugin bridges.

The [guide examples](../docs/verificacoes/) are small project documents for
comparing masters (`Camadas`), path direction (`Direcao`), mark placement
(`Marcas`), overshoots (`Overshoot`) and color fills (`Prisma`).

The OFL fonts keep their Reserved Font Names ("Six Caps", "Quantico"). Do not ship
modified builds of them under those names; they are test data only.

To add a fixture: copy it from an OFL/Apache/MIT project, pin the commit, add the
license file next to it, and add a row here.
