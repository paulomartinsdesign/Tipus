# Como o Tipus foi desenvolvido

O Tipus é um editor independente de fontes para macOS. Sua interface e seus
fluxos de trabalho foram desenvolvidos tendo como principal referência funcional
o Glyphs 3, por meio da observação de comportamentos, documentação pública e
testes de usabilidade.

As referências ao Glyphs também identificam formatos e compatibilidade com
documentos ou scripts. O projeto não tem vínculo com o fabricante do Glyphs.

## Histórico e limites da revisão

O primeiro README do histórico privado registra uma etapa inicial de análise
estática de uma prévia do aplicativo de referência. O desenvolvimento também
incluiu gravações de uso e comparações de comportamento. Entre as referências
de teclado estão o [manual de atalhos](https://handbook.glyphsapp.com/settings/shortcuts/)
e uma [lista histórica de comandos](https://forum.glyphsapp.com/uploads/default/original/1X/c2bfe5ad8f2e23954c186d0b729a4ad402f5739d.pdf).
O [guia do Tipus](ATALHOS.md) descreve os comandos disponíveis aqui.

A revisão inicial examinou os caminhos versionados nos primeiros 248 commits,
as alterações do README e a evolução dos repertórios de caracteres e das cores.
O inventário de caminhos não revelou aplicativos, frameworks, imagens de disco
ou laudos de análise. Esse exame não estabelece a origem de cada linha de
código. Não há documentação suficiente para afirmar que análise e implementação
ficaram separadas segundo um processo de *clean room*.

Houve assistência de IA. Os campos de coautoria da mesma base registram
178 menções ao Claude e 29 ao Codex. A cópia para revisão começa com um
histórico novo para proteger dados pessoais. O histórico original foi conservado
em privado para conferência de autoria e procedência.

## Código e dados

- [Créditos e licenças](../THIRD_PARTY.md) relaciona os algoritmos adaptados,
  as tabelas, as versões e os respectivos avisos. A licença MIT do projeto
  cobre suas contribuições originais. Cada dependência ou material de
  terceiros conserva sua licença.
- Os [repertórios iniciais](../Scripts/generate_starters.py) provêm de uma
  versão identificada do GlyphData e de regras de seleção do Tipus.
  O [gerador de tabelas](../Scripts/generate_glyph_data.py) usa o Unicode
  Character Database e a Adobe Glyph List For New Fonts.
- O [inventário de exemplos](../Fixtures/README.md) separa arquivos de
  terceiros dos casos de teste produzidos para o projeto. O [manifesto](../Fixtures/SOURCES.json)
  registra as URLs de origem e os valores SHA-256 dos arquivos externos.
- Os módulos Swift são Tipus, TipusCore, TipusExport, TipusQuickLook e
  TipusSelfTest. A interface de Python é `TipusApp`. A ponte mantém
  `GlyphsApp` como nome alternativo para scripts antigos. Alguns identificadores
  legados permanecem para ler preferências, documentos e a área de transferência.

## Identidade visual

O [monograma](../Support/AppIcon.svg) foi fornecido pelo responsável pelo
projeto. O T branco aparece sobre um degradê ameixa com a cor central
`#631C6B`. O pacote usa o [ícone aprovado](../Support/AppIcon.icns).
O [gerador AppKit](../Support/make-icon.swift) produz dez representações
para testes. A renderização das sombras pode variar entre ferramentas.

Os ícones de ferramentas usam os nomes dos SF Symbols disponíveis no sistema.
O projeto não embute a biblioteca da Apple. A seção Dimensões desenha um
esquema **Ap** a partir das métricas da mestra ativa. As imagens do guia foram
geradas no próprio Tipus com dados de teste. O ensaio de contraste verifica as
cores dos nós em ambos os modos de aparência.

As capturas de [edição de curvas](verificacoes/curvas.png) e da
[grade](verificacoes/grade.png) mostram o Tipus com os documentos de teste
GlyphsUnitTestSans3 e Quantico Regular. As origens e os créditos dessas fontes
estão no [inventário dos exemplos](../Fixtures/README.md).

## Como repetir as verificações

Use o [ambiente Python descrito no guia](GUIA.md#export) com
glyphsLib 6.16.2 e fontTools 4.67.0. Na raiz do projeto, execute

```sh
.venv/bin/python -B Scripts/validate_provenance.py
TIPUS_BUILD_JOBS=1 Scripts/validate_text_editor.sh interactions safety
```

O primeiro comando compara os três repertórios, nomes CFF e Macintosh, idiomas,
intervalos Unicode, arquivos de teste, avisos e links locais. Para conferir
também a reprodução das tabelas, baixe `UnicodeData.txt` e `Scripts.txt` do
[Unicode 18.0.0](https://www.unicode.org/Public/18.0.0/ucd/) para uma pasta
externa e acrescente `--ucd /caminho/da/pasta` ao primeiro comando. O teste
confere os dois hashes antes de comparar o resultado byte a byte.

Essas verificações têm escopo técnico. Titularidade, termos de uso do
aplicativo de referência, marcas e permissões para distribuição exigem
avaliação própria antes da divulgação.
