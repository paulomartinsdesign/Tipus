import AppKit
import TipusCore

/// Font Info → Font: family name, units per em, version, date and the
/// descriptive properties (designer, manufacturer, URLs, copyright…).
final class FontInfoGeneralView: NSView {
    let options = NSView()
    private let customNames = NSButton(checkboxWithTitle: "Usar nomes personalizados", target: nil, action: nil)
    private let familyField = NSTextField()
    private let upmField = NSTextField()
    private let versionField = NSTextField()
    private let dateField = NSTextField()
    private let gridField = NSTextField()
    private let subdivisionField = NSTextField()
    private let incrementFields = (NSTextField(), NSTextField(), NSTextField())
    private let snapCheck = NSButton(checkboxWithTitle: "Encaixar em objetos ao arrastar", target: nil, action: nil)
    private let alignCheck = NSButton(checkboxWithTitle: "Desligar o alinhamento automático de componentes", target: nil, action: nil)
    private let alternatesCheck = NSButton(checkboxWithTitle: "Manter alternativos junto ao glifo base", target: nil, action: nil)
    private var propertyFields: [(FontProperty, NSTextField)] = []
    /// Translations of the localized properties, as edited (applied with OK).
    private var translations: [FontProperty: [(language: String, value: String)]] = [:]
    private var translationButtons: [FontProperty: NSButton] = [:]
    private var familyTranslations: [(language: String, value: String)] = []
    private let familyTranslationsButton = NSButton(title: "", target: nil, action: nil)

    init(font: FontDocument) {
        super.init(frame: .zero)
        familyField.stringValue = font.familyName
        upmField.stringValue = String(font.unitsPerEm)
        versionField.stringValue = "\(font.versionMajor).\(String(format: "%03d", font.versionMinor))"
        dateField.stringValue = font.dateText ?? ""
        dateField.placeholderString = "2026-11-07 12:00:00 +0000"
        let grid = font.gridSettings
        gridField.stringValue = GlyphsFile.number(grid.length)
        subdivisionField.stringValue = GlyphsFile.number(grid.subdivisions)
        gridField.toolTip = "Espaçamento da grade em unidades (0 = sem grade). Arrastar e desenhar seguem a grade."
        subdivisionField.toolTip = "Divisões de cada passo da grade"
        let gridRow = NSStackView(views: [gridField, NSTextField(labelWithString: "Subdivisão"), subdivisionField])
        gridField.widthAnchor.constraint(equalToConstant: 60).isActive = true
        subdivisionField.widthAnchor.constraint(equalToConstant: 60).isActive = true
        let increments = font.keyboardIncrements
        incrementFields.0.stringValue = GlyphsFile.number(increments.normal)
        incrementFields.1.stringValue = GlyphsFile.number(increments.big)
        incrementFields.2.stringValue = GlyphsFile.number(increments.huge)
        incrementFields.0.toolTip = "Unidades por toque de seta na área de edição"
        incrementFields.1.toolTip = "Com ⇧"
        incrementFields.2.toolTip = "Com ⌘"
        for field in [incrementFields.0, incrementFields.1, incrementFields.2] {
            field.widthAnchor.constraint(equalToConstant: 50).isActive = true
        }
        let incrementRow = NSStackView(views: [incrementFields.0, NSTextField(labelWithString: "⇧"), incrementFields.1,
                                               NSTextField(labelWithString: "⌘"), incrementFields.2])
        snapCheck.state = font.snapsToObjects ? .on : .off
        snapCheck.toolTip = "Nós arrastados encaixam nas métricas, em outros nós, âncoras e guias"
        alignCheck.state = font.disablesAutomaticAlignment ? .on : .off
        alignCheck.toolTip = "Componentes ficam onde estão, sem seguir as âncoras e a largura do glifo base"
        alternatesCheck.state = font.keepsAlternatesTogether ? .on : .off
        alternatesCheck.toolTip = "Exibe, por exemplo, a.ss01 logo após a na visualização da fonte"
        familyTranslations = font.propertyTranslations(key: "familyNames")
        familyTranslationsButton.target = self
        familyTranslationsButton.action = #selector(editFamilyTranslations)
        familyTranslationsButton.bezelStyle = .rounded
        familyTranslationsButton.controlSize = .small
        familyTranslationsButton.toolTip = "O nome da família em outros idiomas"
        familyTranslationsButton.widthAnchor.constraint(equalToConstant: 112).isActive = true
        updateFamilyButton()
        let familyRow = NSStackView(views: [familyField, familyTranslationsButton])
        familyRow.spacing = 6
        var rows: [[NSView]] = [
            [label("Nome da família"), familyRow],
            [label("Unidades por em"), upmField],
            [label("Versão"), versionField],
            [label("Data de criação"), dateField],
        ]
        for property in FontProperty.allCases {
            let field = NSTextField(string: font.property(property) ?? "")
            propertyFields.append((property, field))
            guard property.isLocalized else {
                rows.append([label(property.title), field])
                continue
            }
            translations[property] = font.propertyTranslations(property)
            let button = NSButton(title: "", target: self, action: #selector(editTranslations(_:)))
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.tag = FontProperty.allCases.firstIndex(of: property)!
            button.toolTip = "Textos de \(property.title.lowercased()) em outros idiomas"
            button.widthAnchor.constraint(equalToConstant: 112).isActive = true
            translationButtons[property] = button
            updateTranslationButton(property)
            let row = NSStackView(views: [field, button])
            row.spacing = 6
            rows.append([label(property.title), row])
        }
        customNames.state = font.usesCustomNames ? .on : .off
        let format = font.isReadOnlyFormat ? "Versão \(font.sourceFormatVersion) · somente leitura" : "Versão \(font.sourceFormatVersion)"
        let other = NSGridView(views: [
            [label("Espaçamento da grade"), gridRow],
            [label("Mover com as setas"), incrementRow],
            [NSView(), snapCheck], [NSView(), customNames], [NSView(), alignCheck], [NSView(), alternatesCheck],
            [label("Formato de origem"), label(format)]
        ])
        other.rowSpacing = 13
        other.column(at: 0).xPlacement = .trailing
        other.translatesAutoresizingMaskIntoConstraints = false
        options.addSubview(other)
        NSLayoutConstraint.activate([
            other.leadingAnchor.constraint(equalTo: options.leadingAnchor, constant: 22),
            other.topAnchor.constraint(equalTo: options.topAnchor, constant: 26),
            other.trailingAnchor.constraint(lessThanOrEqualTo: options.trailingAnchor, constant: -14),
            other.bottomAnchor.constraint(lessThanOrEqualTo: options.bottomAnchor, constant: -14)
        ])
        let table = NSGridView(views: rows)
        table.column(at: 0).xPlacement = .trailing
        table.rowSpacing = 6
        table.translatesAutoresizingMaskIntoConstraints = false
        addSubview(table)
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            table.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            table.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            table.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -10),
        ])
        for (property, field) in propertyFields {
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: property.isLocalized ? 270 : 380).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func label(_ text: String) -> NSTextField { NSTextField(labelWithString: text) }

    private func updateFamilyButton() {
        familyTranslationsButton.title = familyTranslations.isEmpty ? "Traduções…" : "Traduções (\(familyTranslations.count))…"
    }

    @objc private func editFamilyTranslations() {
        TranslationsEditor.run(title: "Família", rows: familyTranslations, in: window) { [weak self] edited in
            self?.familyTranslations = edited.filter { !$0.language.isEmpty && !$0.value.isEmpty }
            self?.updateFamilyButton()
        }
    }

    private func updateTranslationButton(_ property: FontProperty) {
        let count = translations[property]?.count ?? 0
        translationButtons[property]?.title = count == 0 ? "Traduções…" : "Traduções (\(count))…"
    }

    @objc private func editTranslations(_ sender: NSButton) {
        let property = FontProperty.allCases[sender.tag]
        TranslationsEditor.run(title: property.title, rows: translations[property] ?? [], in: window) { [weak self] edited in
            self?.translations[property] = edited.filter { !$0.language.isEmpty && !$0.value.isEmpty }
            self?.updateTranslationButton(property)
        }
    }

    /// Snapshot hook: the translations dialog of a property.
    func showTranslations(_ index: Int) {
        guard FontProperty.allCases.indices.contains(index), let button = translationButtons[FontProperty.allCases[index]] else { return }
        editTranslations(button)
    }

    /// Problems with the typed values, nil when they can be applied.
    var problem: String? {
        if familyField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty { return "A família precisa de um nome." }
        guard let upm = Int(upmField.stringValue), (16...16384).contains(upm) else {
            return "Unidades por em: um número inteiro entre 16 e 16384."
        }
        guard parsedVersion != nil else { return "Versão no formato 1.000 (maior.menor)." }
        guard let length = Double(gridField.stringValue.replacingOccurrences(of: ",", with: ".")), length.isFinite, length >= 0,
              let divisions = Double(subdivisionField.stringValue.replacingOccurrences(of: ",", with: ".")), divisions.isFinite, divisions >= 1
        else { return "Grade: espaçamento 0 ou mais e pelo menos 1 subdivisão." }
        guard parsedIncrements != nil else { return "Setas: três números maiores que 0." }
        return nil
    }

    private var parsedIncrements: (Double, Double, Double)? {
        let values = [incrementFields.0, incrementFields.1, incrementFields.2]
            .compactMap { Double($0.stringValue.replacingOccurrences(of: ",", with: ".")) }.filter { $0.isFinite && $0 > 0 }
        return values.count == 3 ? (values[0], values[1], values[2]) : nil
    }

    private var parsedVersion: (Int, Int)? {
        let parts = versionField.stringValue.trimmingCharacters(in: .whitespaces).split(separator: ".")
        guard (1...2).contains(parts.count), let major = Int(parts[0]), major >= 0 else { return nil }
        let minor = parts.count == 2 ? Int(parts[1]) : 0
        guard let minor, (0...999).contains(minor) else { return nil }
        return (major, minor)
    }

    /// Writes the fields into `font`.
    func apply(to font: inout FontDocument) {
        font.familyName = familyField.stringValue.trimmingCharacters(in: .whitespaces)
        // The family's translations, with the family name as their default.
        let oldFamily = font.propertyTranslations(key: "familyNames")
        if familyTranslations.isEmpty {
            if !oldFamily.isEmpty {
                let kept = (font.extra["properties"]?.array ?? []).filter { $0.dict?["key"]?.text != "familyNames" }
                font.extra["properties"] = kept.isEmpty ? nil : .array(kept)
            }
        } else {
            font.setPropertyTranslations(key: "familyNames", familyTranslations, defaultText: font.familyName)
        }
        if let upm = Int(upmField.stringValue) { font.unitsPerEm = upm }
        if let (major, minor) = parsedVersion { (font.versionMajor, font.versionMinor) = (major, minor) }
        font.dateText = dateField.stringValue.trimmingCharacters(in: .whitespaces)
        if let length = Double(gridField.stringValue.replacingOccurrences(of: ",", with: ".")),
           let divisions = Double(subdivisionField.stringValue.replacingOccurrences(of: ",", with: ".")),
           (length, divisions) != font.gridSettings {
            font.setGrid(length: length, subdivisions: divisions)
        }
        if let (normal, big, huge) = parsedIncrements, (normal, big, huge) != font.keyboardIncrements {
            font.setKeyboardIncrements(normal: normal, big: big, huge: huge)
        }
        if (customNames.state == .on) != font.usesCustomNames { font.setUsesCustomNames(customNames.state == .on) }
        if (snapCheck.state == .on) != font.snapsToObjects { font.setSnapsToObjects(snapCheck.state == .on) }
        if (alignCheck.state == .on) != font.disablesAutomaticAlignment {
            font.setDisablesAutomaticAlignment(alignCheck.state == .on)
        }
        if (alternatesCheck.state == .on) != font.keepsAlternatesTogether {
            font.setKeepsAlternatesTogether(alternatesCheck.state == .on)
        }
        for (property, field) in propertyFields where field.stringValue != (font.property(property) ?? "") {
            font.setProperty(property, field.stringValue)
        }
        for (property, list) in translations
        where list.map({ "\($0.language)=\($0.value)" }) != font.propertyTranslations(property).map({ "\($0.language)=\($0.value)" }) {
            font.setPropertyTranslations(property, list)
        }
    }
}
