<p align="center">
  <img src="Support/AppIcon.svg" width="112" height="112" alt="Ícone do Tipus">
</p>

<h1 align="center">Tipus</h1>

<p align="center">
  Editor de fontes de código aberto para macOS.<br>
  Desenhe letras, ajuste o espaçamento e compare os pesos de uma família.
</p>

<p align="center">
  <a href="https://github.com/paulomartinsdesign/Tipus/releases/download/v0.2.1/Tipus-0.2.1-arm64.dmg"><strong>Baixar o Tipus 0.2.1</strong></a>
  &nbsp;·&nbsp; <a href="https://github.com/paulomartinsdesign/Tipus/releases/tag/v0.2.1">Notas da versão</a>
  &nbsp;·&nbsp; <a href="docs/GUIA.md">Manual</a>
  &nbsp;·&nbsp; <a href="docs/ATALHOS.md">Atalhos</a>
</p>

<p align="center">
  <sub>Versão experimental · macOS 13 ou posterior · DMG para Apple Silicon (arm64) · Sem notarização da Apple</sub>
</p>

![Letra a no editor do Tipus. Nós e alças da mestra Light aparecem sobre os contornos das outras mestras.](docs/verificacoes/curvas.png)

## Instalar no Mac

1. Baixe o [DMG da versão 0.2.1](https://github.com/paulomartinsdesign/Tipus/releases/download/v0.2.1/Tipus-0.2.1-arm64.dmg) em um Mac com chip Apple. Em caso de dúvida, consulte **menu Apple → Sobre Este Mac**.
2. Se já usa o Tipus, salve seus projetos e encerre o aplicativo. Abra a imagem de disco, arraste **Tipus** para **Aplicativos** e confirme a substituição se o Finder perguntar.
3. Ejete o disco e abra o Tipus pela pasta Aplicativos. Na janela inicial, escolha **Fonte de exemplo** para explorar o editor.

> [!IMPORTANT]
> O aplicativo tem assinatura local, sem certificado Developer ID ou notarização da Apple. O macOS pode impedir a primeira abertura. Confira a origem e a soma SHA-256 na [página da versão](https://github.com/paulomartinsdesign/Tipus/releases/tag/v0.2.1) e leia as [orientações de segurança da Apple](https://support.apple.com/pt-br/102445). Se preferir, [compile o projeto no seu Mac](#compilar-a-partir-do-código).
>
> Use cópias dos seus projetos ao experimentar esta versão. Conversões entre formatos podem omitir informações específicas da fonte.

## Experimente em um minuto

1. **Desenhe um glifo.** Pressione **⌘N**, abra uma letra com um duplo clique e pressione **F**. Arraste para desenhar um retângulo.
2. **Crie uma curva.** Pressione **V** e clique no meio de um dos lados com **⌥ Option** pressionada. Arraste as alças para ajustar a curva.
3. **Confira o desenho.** Segure **Espaço** para ver o preenchimento e arraste para mover a tela. Solte para retomar a edição.

![Grade do Tipus com glifos da fonte Quantico, filtros por categoria e painel de dimensões.](docs/verificacoes/grade.png)

## Trabalhe com uma família

| Tarefa | Recursos |
|---|---|
| Desenhar | Caneta, lápis, formas, operações entre contornos, edição de nós e redimensionamento parcial |
| Ajustar o texto | Métricas laterais, kerning, âncoras, marcas, componentes e recursos OpenType |
| Comparar pesos | Mestras, camadas sobrepostas, interpolação e instâncias editáveis |
| Revisar | Prévia de texto, cores, gradientes, impressão, provas em PDF e extensões Quick Look |
| Automatizar | Macros e plugins Python, atalhos personalizáveis e exportação por linha de comando |

### Formatos

O Tipus abre documentos `.glyphs`, `.glyphspackage`, UFO e DesignSpace. O formato 4 é somente leitura. Para preservar um arquivo de versão 2, use **Salvar cópia em Glyphs 2…**.

O exportador nativo gera TTF e OTF/CFF estáticos. Há opções WOFF e WOFF2. Fontes variáveis usam fontmake. WOFF2 e a compilação de recursos OpenType no fluxo nativo dependem de ferramentas Python.

### Correções da versão 0.2.1

- Salve projetos e exporte fontes em discos APFS, HFS+, exFAT e FAT32. Se uma gravação em lote falhar, o Tipus tenta restaurar os arquivos anteriores.
- A importação de fontes preserva o kerning da direita para a esquerda em escritas como hebraico e árabe. Ajustes do segundo glifo podem ser editados no recurso OpenType `kern`.
- Use **Cancelar** ou **Esc** durante a preparação de uma exportação. O Tipus também interrompe ferramentas externas que excedem o [tempo limite](docs/GUIA.md#export).
- Coordenadas vetoriais e anotações criadas por scripts conservam mais casas decimais. As mensagens de gravação e exportação explicam as falhas em português.

### Abrir fontes e colar vetores

- [Abra uma fonte TTF ou OTF](docs/GUIA.md#abrir-uma-fonte-ttf-ou-otf) com **⌘O** para editar os glifos sem instalar a fonte. **⌘S** cria um projeto separado. A importação usa uma única mestra e tem limites para recursos OpenType e fontes variáveis.
- [Cole vetores do Illustrator](docs/FERRAMENTAS.md#colar-vetores-do-illustrator) com **⌘V** para editar os nós e as curvas no glifo. O Tipus lê PDF e SVG simples da área de transferência.

Consulte [exportação e dependências](docs/GUIA.md#export) e [limites e proteção de documentos](docs/GUIA.md#limites-e-proteção-de-documentos). Execute apenas scripts e plugins de confiança, pois eles têm as permissões da sua conta.

## Compilar a partir do código

O Tipus usa Swift, AppKit e Swift Package Manager. Com macOS 13 ou posterior e as Command Line Tools instaladas, execute no Terminal os comandos abaixo. O projeto declara Swift 5.9 ou posterior e foi testado com Swift 6.4.4.

```sh
git clone --branch v0.2.1 --depth 1 https://github.com/paulomartinsdesign/Tipus.git
cd Tipus
TIPUS_BUILD_JOBS=1 ./build-app.sh
open build/Tipus.app
```

Para acompanhar o desenvolvimento, substitua `--branch v0.2.1` por `--branch main` no primeiro comando. O DMG é exclusivo para Apple Silicon. A compilação em Mac Intel ainda não foi verificada.

## Documentação e colaboração

- [Manual do Tipus](docs/GUIA.md) · [Ferramentas de desenho](docs/FERRAMENTAS.md) · [Menus](docs/MENUS.md) · [Atalhos](docs/ATALHOS.md)
- [Compilação e testes](docs/GUIA.md#executar) · [Distribuição no macOS](docs/DISTRIBUICAO.md) · [Exemplos de teste](Fixtures/README.md)
- [Como o Tipus foi desenvolvido](docs/PROCEDENCIA.md) · [Créditos e licenças de terceiros](THIRD_PARTY.md)

Encontrou um problema? [Abra uma issue](https://github.com/paulomartinsdesign/Tipus/issues/new) com a versão do macOS, o modelo do chip, os passos para reproduzir o problema e o resultado esperado. Prefira exemplos sintéticos. Remova dados pessoais e evite anexar arquivos de clientes.

## Licença

O código original do Tipus, os exemplos criados pelo projeto e a arte original do ícone em [SVG](Support/AppIcon.svg) e [ICNS](Support/AppIcon.icns) estão sob a [licença MIT](LICENSE). Os materiais de terceiros mantêm suas próprias licenças. As capturas acima usam GlyphsUnitTestSans3 e Quantico Regular, identificadas no [inventário de exemplos](Fixtures/README.md).

Tipus é um projeto independente, sem afiliação com o fabricante do Glyphs.

Copyright (c) 2026 Tipus Contributors
