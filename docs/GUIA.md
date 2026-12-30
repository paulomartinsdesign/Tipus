# Guia do Tipus

[Voltar à apresentação do projeto](../README.md)

Editor de fontes para macOS desenvolvido em Swift e AppKit. O Tipus abre arquivos
`.glyphs`, `.glyphspackage`, UFO e DesignSpace e oferece desenho vetorial, edição
de métricas e kerning, interpolação, recursos OpenType e exportação.
Desde a versão 0.2.0, você também pode importar TTF e OTF e [colar vetores do Illustrator](FERRAMENTAS.md#colar-vetores-do-illustrator).

## Primeiros passos

- [Abrir uma fonte TTF ou OTF](#abrir-uma-fonte-ttf-ou-otf)
- [Criar a primeira fonte](#janela-de-início-e-novo-projeto)
- [Desenhar e editar contornos](FERRAMENTAS.md)
- [Usar os menus](MENUS.md) e [personalizar atalhos](ATALHOS.md)
- [Automatizar com Python](#macros-em-python)
- [Formatos e limitações](#limites-e-proteção-de-documentos)

O Tipus é um projeto independente. O [registro de procedência](PROCEDENCIA.md)
explica o método de desenvolvimento, as verificações e os seus limites.
Os [créditos de terceiros](../THIRD_PARTY.md) identificam as fontes dos dados,
do código adaptado e dos materiais de teste.

## Requisitos

- macOS 13+
- Swift 5.9+ (testado com Swift 6.4.4 e Command Line Tools)
- Sem Xcode completo: o projeto usa SwiftPM

## Executar

Execute os comandos a seguir na raiz do repositório.

Para compilar o editor e usar o exportador nativo, bastam as ferramentas Swift.
Para a suíte completa de testes, prepare antes o [ambiente Python](#export).
Os testes de interface usam uma sessão gráfica do macOS.

O [guia de distribuição para macOS](DISTRIBUICAO.md) explica a
assinatura local, o ensaio sem envio e a conferência em outro Mac.

```bash
# desenvolvimento
Scripts/swift_build.sh --product Tipus
.build/debug/Tipus

# app bundle
./build-app.sh
open "build/Tipus.app"

# verificações
Scripts/swift_build.sh --product TipusSelfTest
.build/debug/TipusSelfTest

# validação em série, com prioridade baixa e uma tarefa de compilação por vez
Scripts/validate_quiet.sh
# inclui a montagem e a verificação da assinatura do app e os testes de produção
Scripts/validate_quiet.sh --release

# exportar pela linha de comando: fontmake quando disponível, senão TTF/OTF nativo
swift run TipusExport fonte.glyphs --out pasta [--format ttf|otf|variable] \
    [--backend fontmake|native] [--python caminho/do/python]

# importar TTF ou OTF para um projeto editável
swift run TipusExport Fonte.ttf --save Projeto.glyphs

# importar, salvar e reexportar uma fonte de teste com componentes e ligaduras
.venv/bin/python Scripts/validate_compiled_import.py .build/debug/TipusExport

# gerar uma cópia editável do estilo na posição 0, se for estático
swift run TipusExport fonte.glyphs --save Prova.glyphs --instance-index 0

# só o exportador nativo, um master (CFF quando a saída termina em .otf)
swift run TipusExport fonte.glyphs saida.ttf|saida.otf [masterID]

# validar um TTF contra a fonte (.venv com fontTools, glyphsLib, ufo2ft)
.venv/bin/python Scripts/validate_ttf.py fonte.glyphs saida.ttf [--ttx pasta] [--verbose]

# exportar e validar todos os Fixtures/
./Scripts/validate_fixtures.sh
```

`validate_ttf.py` lê a fonte com glyphsLib, independente do parser do app, e confere:
tabelas (decompilam, recompilam e batem com o que o fontTools recalcula), ordem
dos glifos, cmap (todos os subtables), larguras e contornos (distância nos dois
sentidos ≤ 1/1000 em + 1,5 unidade, e direção horária). Glifos com limitação
conhecida ficam em `Fixtures/known-issues.txt` e são listados sem falhar.

`compare_ttf.py A.ttf B.ttf` compara contornos e larguras de duas fontes (glifos
casados por Unicode e nome), por exemplo instâncias do exportador nativo contra as
do fontmake.

`generate_glyph_data.py UCD_DIR` regenera `GlyphDataTables.swift` (categorias,
scripts, nomes e decomposições) a partir do Unicode Character Database e da AGLFN.

`roundtrip_glyphs.py ORIGINAL SALVO` compara dois `.glyphs` como dados (via
glyphsLib) e lista o que mudou; `validate_fixtures.sh` abre e salva cada fixture
Glyphs 3 e exige que nada mude.

## Abrir uma fonte TTF ou OTF

1. Use **Arquivo → Abrir…** (⌘O) e escolha um arquivo `.ttf` ou `.otf`. Também é possível usar **Abrir com → Tipus** no Finder. A importação funciona localmente, sem instalar a fonte e sem Python.
2. Confira o título **Cópia de…** e a contagem na base da grade. Clique duas vezes em um glifo para editar os nós, os componentes ou a largura. A grade inclui espaços, variantes e glifos sem Unicode.
3. Pressione **⌘S** e salve o projeto em `.glyphs`. Para continuar mais tarde, reabra esse projeto. Abrir o TTF ou OTF outra vez cria uma nova cópia a partir do original.
4. Para gerar uma fonte instalável, use **Arquivo → Exportar…** e escolha uma pasta de saída separada. Confira o resultado e os termos de licença da fonte antes de distribuí-lo.

### O que a importação recupera

- Cada arquivo individual gera uma mestra com os contornos vetoriais, as larguras de avanço, as métricas e os créditos disponíveis. As curvas TrueType continuam quadráticas e os contornos CFF usam curvas cúbicas. Os componentes TrueType com posição e transformação compatíveis continuam ligados aos glifos de origem. O Tipus converte outros componentes em contornos quando necessário.
- Os glifos mantêm a ordem do arquivo e os códigos do mapa Unicode selecionado. Na ausência de nomes, o editor usa o Unicode ou um identificador como `gid37`.
- O Tipus recupera pares horizontais de GPOS ou da tabela `kern` clássica e converte classes em pares explícitos. Pares comuns em escritas como hebraico e árabe ficam na tabela de kerning da direita para a esquerda. Confira a direção de glifos sem Unicode ou com nomes personalizados.
- Ajustes que deslocam o segundo glifo ou combinam posição e avanço podem aparecer como código editável no recurso OpenType `kern`. Eles exigem o compilador de recursos na exportação. O Tipus também pode recuperar ligaduras e substituições simples como `liga` e `salt`. Confira o resultado em texto corrido.
- Uma fonte variável abre na posição padrão. Eixos, demais posições, camadas de trabalho, imagens, cores, instruções de hinting, âncoras e regras complexas de posicionamento ou substituição ficam fora da reconstrução. O editor estima os nós suaves pelo alinhamento das alças.
- Escolha arquivos individuais com contornos vetoriais. Coleções TTC/OTC, WOFF/WOFF2 e fontes exclusivamente de bitmap ficam fora desta importação. O leitor limita o tamanho a 128 MiB e aplica limites de complexidade a contornos, componentes e tabelas de layout. Guarde o original.

## Janela de início e novo projeto

Ao iniciar o app sem abrir um arquivo, você verá **Novo documento** e os projetos recentes. Clique numa miniatura para abrir a fonte ou use o botão direito para mostrá-la no Finder. **Janela → Janela de início** (⇧⌘1) traz essa tela de volta durante a edição.

![Janela de início com fontes de teste](verificacoes/inicio.png)

Clique em **Novo documento** para escolher as escritas. A busca aceita nomes sem acentos, como `cirilico`, e nomes de conjuntos, como `ucraniano`. Clique numa amostra para incluí-la ou removê-la. A [lateral com a seleção](verificacoes/selecao-escritas.png) mostra os conjuntos escolhidos e a contagem total sem duplicar os glifos em comum.

![Galeria de escritas do Tipus](verificacoes/novo-projeto.png)

- Para começar só com o espaço, deixe **Preparar glifos para** desligado e clique em **Criar projeto**.
- Para definir a família e as unidades por em, expanda **Dados da fonte**. O padrão é Nova Fonte com 1.000 unidades por em.
- Para começar com letras latinas, algarismos e pontuação, use **Arquivo → Novo** (⌘N). Esse atalho abre diretamente um documento de 66 glifos.
- **Cancelar** volta aos recentes ou ao documento aberto. Só a criação confirmada grava a escolha dos conjuntos.

O gerador de repertórios usa os dados de nomes e categorias do glyphsLib 6.16.2.
Confira os conjuntos com `.venv/bin/python Scripts/generate_starters.py --check`.
Nos documentos rápidos, os algarismos seguem a ordem 0–9 e o espaço começa
com 250 unidades. O conjunto cirílico “Bloco completo” usa o bloco Unicode
U+0400 a U+04FF, com o identificador interno antigo por compatibilidade.
As alterações de repertório só valem para novos projetos.

As amostras da galeria ajudam a identificar as escritas. A fonte nova recebe glifos para desenhar. Chinês e coreano oferecem repertórios iniciais. A opção Emojis cobre o bloco Emoticons.

## Prova de glifos e impressão

Em **Arquivo → Imprimir…** (⌘P), escolha o master e, quando houver, a paleta de cores. **Toda a fonte** usa a ordem do documento. **Glifos visíveis na grade ou lista** respeita o filtro e a ordenação exibidos. A segunda opção é selecionada automaticamente quando o filtro reduz o repertório. Os componentes continuam usando as bases completas, mesmo se elas estiverem fora da seleção.

A prévia usa os dados abertos no editor, incluindo alterações ainda não salvas. Para mostrar os glifos desmarcados para exportação, marque **Incluir glifos sem exportação**. Eles recebem uma indicação na prova. As setas percorrem as páginas. **Exportar PDF…** conserva o documento exibido com contornos vetoriais e rótulos pesquisáveis. **Imprimir…** abre o painel de impressão do macOS. O papel de referência é A4.

O exportador aceita também `.glyphspackage`, UFO, DesignSpace, TTF e OTF. O master é identificado pelo ID e a primeira paleta tem índice zero.

```bash
swift run TipusExport Fixtures/Quantico/Quantico-Regular.glyphs --proof Quantico.pdf
swift run TipusExport Fixtures/Color/ColorPalettes.glyphs --proof Cores.pdf \
    --master-id m01 --palette-index 1 --include-inactive yes
```

### Prévia no Finder

Selecione um arquivo `.glyphs`, pacote `.glyphspackage` ou UFO e pressione a barra de espaço. Quando o Finder usa a extensão do Tipus, a prévia exibe o master de origem com a primeira paleta. A miniatura prefere **Aa** e busca outros desenhos exportáveis se essas letras estiverem ausentes ou vazias. O Quick Look limita a prova a 32 páginas (2.304 glifos) e avisa quando há mais. Para ver todas as páginas, use ⌘P no app. Outros editores instalados podem assumir esses mesmos tipos de arquivo no Finder.

A prévia e a miniatura usam extensões independentes. Quando há mais de um editor instalado, o Finder pode escolher outra extensão. Para ver a grade do Tipus, abra a fonte no editor e pressione **⌘P**.

Após montar o app com `./build-app.sh`, abra-o uma vez na sessão gráfica do macOS. O primeiro teste abaixo registra uma cópia temporária com identificadores e sufixos exclusivos. Confere como o macOS reconhece o arquivo e o pacote a partir das declarações importadas pelo app e verifica as cores da miniatura do arquivo. Ao terminar, remove os registros de teste. O segundo usa os formatos originais e confere as cores das duas miniaturas. Ambos deixam o macOS identificar os tipos automaticamente e preservam as preferências das extensões instaladas.

```bash
taskpolicy -b nice -n 12 .venv/bin/python -B Scripts/validate_quicklook.py
taskpolicy -b nice -n 12 .venv/bin/python -B Scripts/validate_quicklook.py --native
```

Acrescente `--finder` ao comando desejado para incluir a conferência manual. Abra a pasta indicada no Finder e use a barra de espaço. Verifique a marca **TIPUS**, os degradês e as quatro páginas de Quantico. No modo `--native`, verifique também o pacote. Se todas as provas estiverem corretas, informe no terminal os números inicial e final da faixa da última página em até cinco minutos. Enter em branco, outra faixa ou tempo esgotado deixam a conferência sem aprovação.

## Cópia de uma fonte Glyphs 2

Abra um arquivo `.glyphs` v2 e use **Arquivo → Salvar cópia em Glyphs 2…** para gerar outro arquivo no mesmo formato. O projeto aberto e seu estado de edição permanecem como estavam. Sem edições e na mesma pasta, a cópia simples conserva os bytes originais. Ao mudar de pasta, o Tipus ajusta os caminhos relativos das imagens vinculadas. **⌘S** continua oferecendo uma cópia em v3.

Ao mudar o desenho ou as métricas, o Tipus grava apenas os trechos necessários e relê a cópia em memória antes de substituir o destino. Se não conseguir representar as edições em v2, ele preserva o destino e informa o motivo. Para alterar definições de eixos, criar ou excluir masters e instâncias ou usar recursos exclusivos da v3, use **Salvar como…**.

A opção **Proteger dados ao regravar no Glyphs 3.5** aparece quando há fatores manuais X/Y independentes ou dados personalizados de âncoras. O Glyphs 3.5 (3532) pode zerar esses fatores ou recusar a gravação das âncoras em v2. Com a proteção ativa, o Tipus guarda uma reserva no `userData` da fonte e move os atributos das âncoras para essa reserva. Os fatores continuam nos campos originais.

Ao reabrir o arquivo, o Tipus só restaura os fatores zerados quando coincidem o nome da instância, as coordenadas e os identificadores dos masters. Para as âncoras, ele exige uma correspondência única de glifo, camada e nome, sem dados novos. A proteção se limita aos fatores X/Y e dados das âncoras. Outros campos, como métricas, abas e dados de plugins, podem mudar na regravação externa. Se outro programa remover a reserva, a recuperação deixa de ser possível. Guarde o original. Para voltar a usar os campos nativos após a recuperação, salve outra cópia com a proteção desmarcada.

```bash
swift run TipusExport Antiga.glyphs --save-v2 Copia.glyphs
swift run TipusExport Antiga.glyphs --save-v2 Protegida.glyphs --protect-v2 yes
```

O teste opcional `Scripts/validate_glyphs2_corpus.sh` baixa os casos públicos do glyphsLib 6.16.2, confere o SHA-256 e compara as cópias simples e editadas em uma pasta temporária. Para usar fontes locais sem download, passe a pasta com arquivos v2 como argumento. Os testes usam o Python de `.venv` com glyphsLib e openstep_plist.

## Macros em Python

Abra a janela de macros com uma fonte carregada e execute o exemplo para consultar as larguras da seleção.

```python
from TipusApp import Tipus

for layer in Tipus.font.selectedLayers:
    print(layer.parent.name, layer.width)
```

O editor cria a ponte local `TipusApp` durante a execução. A importação antiga
`GlyphsApp` continua disponível como alias para os objetos implementados pelo Tipus.
A compatibilidade é parcial. Scripts Python têm as permissões da sua conta.

As pastas de scripts e plugins ficam em `~/Library/Application Support/Tipus/`.
Quando uma dessas pastas ainda não existe e a versão anterior já tem uma pasta
equivalente, o editor continua usando a anterior. Se ambas existirem, a nova
tem prioridade. A troca não move arquivos.

## Plugins de desenho no Tipus

Com um glifo aberto no editor, use **Janela → Administrador de plugins… → Instalar…** para escolher a pasta `MeasureWidth.gsplugin`. Feche o gerenciador e marque **Script → Medir largura**. Uma linha abaixo do glifo mostra a largura da camada ativa em unidades da fonte. Clique no mesmo item para ocultar o desenho. [Plugin de exemplo](../Fixtures/Plugins/MeasureWidth.gsplugin)

Para criar um reporter, defina `"type": "reporter"` no `plugin.json`. O arquivo Python indicado por `script` (por padrão, `plugin.py`) deve fornecer a função `draw(glyph, layer, canvas)`. Ela recebe o nome do glifo e uma cópia da camada em um dicionário com `width`, `paths`, `components` e `anchors`. O editor chama a função novamente quando o glifo ou a camada muda.

| Método do canvas | Resultado |
|---|---|
| `line(x1, y1, x2, y2, color)` | Segmento entre dois pontos |
| `circle(x, y, radius, color)` | Circunferência com centro e raio em unidades da fonte |
| `text(x, y, label, color)` | Legenda na posição indicada, com tamanho de tela fixo |

As coordenadas usam a origem do glifo e o eixo Y cresce para cima. A cor é um inteiro RGB opcional, como `0xac167d`. Essa API Python pertence ao Tipus.

## Plugins de ferramenta no Tipus

Em **Janela → Administrador de plugins… → Instalar…**, escolha a pasta `DiamondTool.gsplugin`. Feche o gerenciador, selecione **Script → Losango** e arraste no editor para desenhar um losango entre dois cantos. Um clique cria um losango de 40 unidades. **Desfazer** reverte o gesto inteiro. **Esc** volta à seleção. [Exemplo instalável](../Fixtures/Plugins/DiamondTool.gsplugin)

Um pacote com `"type": "tool"` no `plugin.json` fornece a função Python `apply(glyph, layer, gesture, edit)`. Assim como no reporter, `glyph` contém o nome e `layer` é uma cópia da camada ativa. Ao soltar o mouse, a ferramenta recebe `gesture["start"]` e `gesture["end"]` como pares de coordenadas em unidades da fonte. A lista `gesture["modifiers"]` contém as teclas pressionadas ao soltar o mouse, dentre `shift`, `option`, `control` e `command`.

| Operação | Efeito |
|---|---|
| `edit.path(points, closed=True)` | Acrescenta um contorno de segmentos retos. Aceita pelo menos três pontos para contornos fechados ou dois para abertos. |
| `edit.anchor(name, x, y)` | Cria uma âncora ou reposiciona a âncora de mesmo nome. |
| `edit.move_node(path, node, x, y)` | Move o nó indicado pelos índices de contorno e nó, contados a partir de zero. |

O Tipus aplica as operações em ordem, em um único passo de edição. Um erro cancela o gesto inteiro.

## Camadas de cor

Para experimentar o preenchimento sem alterar seu trabalho, abra [Prisma.glyphs](verificacoes/Prisma.glyphs).

1. Abra o glifo no master desejado. Use **Glifo → Camadas → Nova camada de cor** para copiar o desenho desse master. A nova camada aparece no inspetor. O desenho monocromático continua disponível como base.
2. Selecione um nó em cada contorno que deseja pintar. Sem seleção, o comando abrange todos os contornos da camada. **Glifo → Camadas → Editar preenchimento…** mostra quantos serão alterados.
3. Escolha cor sólida, degradê linear ou radial. Escolha a parada para ajustar cor, opacidade e posição. Os botões **+** e **−** inserem e removem paradas. A origem (0, 0) fica no canto inferior esquerdo dos limites do desenho. O ponto (1, 1) é o canto superior direito.
4. Confira a prévia e confirme com **OK**. Use **⌘Z** para desfazer em uma operação.

Os componentes coloridos herdam o preenchimento da base. Altere as cores no glifo de origem. Uma base pode usar camadas de paleta ou camadas Color. Para gerar uma instância interpolada, mantenha a mesma ordem das formas e os mesmos atributos de pintura nos masters que participam.

## Cópia editável de uma instância

Use **Arquivo → Gerar instância editável…** e escolha o estilo e o formato de destino. O comando gera um arquivo `.glyphs` ou pacote `.glyphspackage` em versão 3 com um master e um estilo ativo. O índice na linha de comando começa em zero e segue a ordem da lista original, inclusive estilos desativados. Estilos variáveis não representam uma localização estática.

Para trabalhar com o desenho resultante no Glyphs 3.5, use essa cópia quando os fatores manuais de X e Y forem diferentes. Conserve o projeto completo para editar fatores, fundos, guias, componentes inteligentes e outros masters.

## Export

**Arquivo → Exportar…** pede uma pasta, o formato (TTF, OTF/CFF ou TTF
variável) e, opcionalmente, o Python que tem o fontmake. O export usa o
**fontmake** (glyphsLib + ufo2ft) como backend principal, rodando como
subprocesso. Sem fontmake, ou se ele falhar, o **exportador nativo** gera um
TTF ou OTF (CFF) por instância ativa (ou por master); a fonte variável exige
fontmake. O OTF nativo leva as zonas de alinhamento e as hastes do master no
Private DICT e os hints PostScript manuais de cada glifo (hastes e fantasmas;
com hastes sobrepostas, um `hintmask` inicial deixa ativas só as que não se
cruzam).

Use **Cancelar** ou **Esc** durante a preparação dos arquivos. A gravação final
do lote precisa terminar para manter a consistência das saídas. O limite é de
10 minutos para preparar a exportação, 5 minutos por ferramenta externa e
10 segundos por consulta ao Python. Nas etapas nativas, o Tipus confere o prazo
entre operações. Se o tempo acabar, a exportação para sem tentar outro exportador.
Na linha de comando, use `--out PASTA --timeout SEGUNDOS` para ajustar o prazo
total ou **Ctrl+C** para cancelar.

- Para usar o ambiente do projeto com o aplicativo compilado, clique em
  **Escolher…** na linha **Python 3** e selecione o executável
  `.venv/bin/python` do projeto. Também é possível colar o caminho no campo.
  As ferramentas rodam em modo isolado. Instale as dependências nesse ambiente,
  pois o Python ignora os pacotes do diretório de usuário e a variável `PYTHONPATH`.
  A janela de recursos OpenType e a prévia de texto usam o mesmo interpretador
  salvo na exportação. O Tipus procura primeiro
  o caminho informado, depois `TIPUS_PYTHON` e, em seguida,
  `/opt/homebrew/bin/python3`, `/usr/local/bin/python3` e `/usr/bin/python3`.
  Somente compilações de depuração procuram a `.venv` do projeto automaticamente,
  antes dos caminhos do sistema. Para fontmake, vale o primeiro que o importa.
- Documento sem alterações: o fontmake lê o `.glyphs` original. Com alterações
  não salvas, o app grava uma cópia temporária; em arquivos Glyphs 3 ela mantém
  tudo (custom parameters, eixos, hints etc.), como ao salvar.
- Fontes desenhadas em direção TrueType recebem `--keep-direction`; overlaps
  são removidos com `skia-pathops` quando instalado.

**Instruções TrueType.** Selecione os nós e abra **Vetores → Outro → Instruções TrueType** para aplicar Snap, Stem, Shift ou Interpolate e escolher o arredondamento de cada eixo. Na exportação automática de TTF estático com instruções manuais, o aplicativo usa o gravador nativo. A escolha explícita de fontmake, autohint ou fonte variável não compila essas instruções. Consulte os avisos de exportação para ver os glifos que exigem revisão. Hastes controladas por CVT, zonas, deltas e diagonais ainda não são compiladas.

Ambiente Python (uma vez, Python 3.12 via [uv](https://docs.astral.sh/uv/)):

```bash
uv venv --python 3.12 .venv
uv pip install --python .venv/bin/python fontmake==3.12.2 skia-pathops==0.9.2 glyphsLib==6.16.2 fonttools==4.67.0 ufo2ft==3.9.1 brotli==1.2.1
```

## Gerar glifos na grade

Pressione **⌘⇧G** ou escolha **Glifo → Adicionar glifos…**. Digite `a A ajajdi` e clique em **Gerar** ou pressione **⌘↩**. Também é possível colar vários nomes ou escrever um por linha. O atalho anterior **⌘⇧N** continua disponível.

As células de `a` e `A` mostram as letras em cinza enquanto a camada está vazia. Essa referência aparece apenas na grade. Dê um duplo clique para desenhar. Um nome sem caractere correspondente, como `ajajdi`, cria uma célula na seção **Outros**. A grade seleciona o último glifo criado e rola até ele. Se o filtro ocultar a célula, o app limpa o filtro. Os glifos que já existem conservam seus desenhos.

O mesmo campo aceita faixas como `uni0410:uni044F` e receitas como `A+acutecomb=Aacute`. Use **⌘Z** para desfazer a criação do lote.

## Dados da fonte

Abra **Arquivo → Dados da fonte…** com **⌘I** ou clique no **ⓘ** da barra superior. Arraste a janela de dados pelo título para deixar o desenho à vista enquanto ajusta os valores.

| Aba | O que editar |
|---|---|
| Fonte | Nome da família, unidades por em, versão, data, créditos, traduções, eixos e parâmetros personalizados |
| Mestra | Nome, ícone, coordenadas, posição e overshoot de cada métrica, ângulo do itálico, hastes, parâmetros e valores numéricos |
| Estilos | Instâncias, exportação, coordenadas, peso, largura, vínculo entre estilos, traduções e parâmetros |
| Recursos | Prefixos, classes, código e notas de recursos OpenType. Permite atualizar recursos automáticos e compilar |
| Outros | Grade, incrementos das setas, encaixe, nomes personalizados, alinhamento dos componentes, ordem de alternativos e paletas |
| Notas | Texto livre salvo na fonte, separado das notas de cada recurso |

### Ver o overshoot no desenho

Abra o **O** da [fonte de exemplo](verificacoes/Overshoot.glyphs) e selecione **Mestra**. A posição define a linha. O **overshoot** define uma faixa em unidades da fonte a partir dela. Na mestra Regular, a ascendente vai de 800 a 820, a altura das maiúsculas vai de 700 a 730 e a zona da linha de base vai de 0 a −15.

Altere um valor e acompanhe as faixas na largura do glifo ativo. A janela aceita vírgula ou ponto decimal. Zero esconde a faixa. Selecione Bold para comparar as métricas sobre o mesmo desenho. A camada em edição continua a mesma.

**OK** ou o botão vermelho confirmam a edição em um único passo de desfazer. **Cancelar** descarta o rascunho. Volte ao editor para desenhar. Com o encaixe ativado, arraste um nó até a borda da faixa. Segure **Espaço** para ocultar as métricas durante a prévia preenchida.

Para testar essas interações no Mac, execute `TIPUS_BUILD_JOBS=1 Scripts/validate_text_editor.sh fontinfo`.

## Barra de desenho

O [guia das ferramentas](FERRAMENTAS.md) mostra como usar os grupos da barra, desenhar com a caneta e o lápis, apagar trechos com ⌥, cortar curvas e editar anotações. Mantenha pressionado um botão com triângulo para escolher outra ferramenta do grupo.

## Barra de menus

O [guia de menus](MENUS.md) mostra onde ficam os comandos de arquivo, edição, desenho, filtros, visualização, scripts e janelas. **Glifo → Fonte** reúne os recursos da fonte. **Visualizar → Ferramentas** permite trocar de ferramenta e **Visualizar → Navegação** reúne as abas, as mestras e a ordem da grade.

## Atalhos de teclado

Abra **Atalhos de teclado…** com **⌘,**. Busque pelo nome da ação ou digite uma combinação como `Cmd+Shift+G`. Dê um duplo clique na ação para gravar uma combinação e use **Personalizados** para rever suas mudanças. O [guia de atalhos](ATALHOS.md) compara os perfis **Tipus** e **Clássico**, incluindo as diferenças entre trocar de aba e escolher uma mestra.

## Uso do editor

- Com **Selecionar (V)**, clique em um nó ou arraste uma caixa em volta de vários. Use **⇧** para incluir ou retirar nós da seleção. Um clique no vazio limpa a seleção.
- Um clique entre dois nós destaca o trecho em azul. Em uma reta, arraste para mover as duas pontas. Em uma curva Bézier, arraste para ajustar as duas alças. O destaque acompanha o desenho.
- Para mover o contorno inteiro, dê **dois cliques na linha** e arraste pela borda. Você pode manter o segundo clique pressionado ou soltar e arrastar depois. Para voltar a selecionar só um trecho, clique nele uma vez e solte.
- Com **Retângulo** ou **Elipse**, um clique na borda muda para **Selecionar**. Arrastar a partir dessa borda ainda permite desenhar outra forma.
- Com a **Caneta (P)**, clique para adicionar um nó. Durante o desenho de um caminho, **⌥ + clique** adiciona um ponto de controle. Clique no primeiro nó para fechar.
- Para converter uma reta em curva, segure **⌥** e clique no meio do lado. Solte a tecla e arraste uma das duas alças. Funciona com **Selecionar (V)** e logo após desenhar com **Retângulo**. Em uma diagonal, **⌥⇧ + clique** cria alças ortogonais.
- Segure **Espaço** para ver o desenho preenchido e arraste com a mão para mover a área de edição. Solte para retomar o desenho na nova posição. Com a ferramenta **Texto (T)**, a barra de espaço insere um espaço.
- Role para mover a área de edição. Use **⌥ + rolagem** ou o gesto de pinça para ampliar.
- **Delete** exclui nós. Use as setas para mover por 1 unidade, **⇧** para 10 ou **⌘** para 100, conforme os incrementos da fonte.
- **F** ativa a última forma e **⇧F** alterna retângulo e elipse. Use **Tab** e **⇧Tab** para percorrer os nós e as alças.
- **Cmd+Z / Shift+Cmd+Z**: desfazer/refazer.
- **Cmd+0**: ajustar à janela; **Cmd+ +/-**: zoom.
- Use **Arquivo → Exportar…** para gerar uma fonte instalável.

### Círculos, quadrados e direção dos vetores

Durante o arraste com **Elipse** ou **Retângulo**, segure **Shift** para desenhar um círculo ou quadrado. O movimento horizontal define o tamanho e o vertical escolhe se a forma cresce para cima ou para baixo. Solte Shift para voltar às proporções livres. A prévia acompanha a tecla mesmo com o mouse parado.

Abra a [fonte de exemplo](verificacoes/Direcao.glyphs) e veja os glifos **ABCD** com **Espaço**. Para reproduzir a sequência em um único glifo, siga estes passos.

1. Desenhe um círculo dentro de outro. Os dois têm o mesmo sentido e o centro fica preenchido.
2. Use **Vetores → Corrigir direção dos vetores** (**⇧⌘R**). O círculo interno muda de sentido e abre um vazado.
3. Com **Selecionar (V)**, clique duas vezes na borda do círculo menor e arraste até que ele atravesse a borda do maior. A interseção fica vazada.
4. Use **⇧⌘R** outra vez. A interseção fica preenchida e os dois círculos continuam editáveis em separado. **⌘Z** desfaz apenas a última correção.

Para repetir o teste automatizado no Mac, execute `TIPUS_BUILD_JOBS=1 Scripts/validate_text_editor.sh interactions`.

### Medir a espessura com o ponteiro

Com a ferramenta de seleção, aproxime o ponteiro da borda de um contorno fechado. A linha pontilhada mostra a espessura local em unidades da fonte. Num retângulo de 200 × 400, a lateral indica 200 e a base ou o topo indicam 400. Numa curva, a medida segue a perpendicular ao traço naquele ponto. Aproxime o ponteiro de uma borda interna do O para medir a haste ao redor do espaço vazio.

**Visualizar → Mostrar espessura das hastes** (⌃S) vem ligado. O Tipus lembra a escolha ao abrir outro editor. A indicação some ao afastar o mouse, iniciar um arraste ou segurar Espaço para ver a prévia. Também funciona com a caneta, o laço e a seleção em todas as camadas. A opção **Mostrar medidas no centro do glifo** mantém disponíveis as medidas fixas. Para medir livremente entre dois pontos, use a régua.

Para repetir os [testes de medição](../Scripts/validate_stems_editor.swift) e do atalho no Mac, execute `TIPUS_BUILD_JOBS=1 Scripts/validate_text_editor.sh stems menus`.

### Caixa de redimensionamento

Com **Selecionar (V)**, clique na borda para selecionar uma reta ou um arco. Dê dois cliques na borda para selecionar o contorno inteiro. Para combinar partes de contornos, selecione os nós com **Shift** ou arraste uma área de seleção. Um nó isolado continua livre para ser movido.

| Gesto | Resultado |
|---|---|
| Arrastar um círculo do canto | Ajusta a largura e a altura com o canto oposto fixo |
| Arrastar um círculo lateral | Ajusta um eixo e mantém o lado oposto fixo |
| Arrastar a extremidade de uma reta horizontal ou vertical | Altera o comprimento do trecho selecionado |
| **Shift** durante o arraste | Preserva a proporção original |
| **Option** durante o arraste | Mantém o centro fixo |
| **Shift + Option** | Mantém o centro e a proporção |
| **Esc** | Cancela o arraste |

Os círculos ficam logo além do contorno. Os nós e as alças Bézier continuam disponíveis para editar o desenho. Durante o arraste, o contorno anterior aparece em cinza e a etiqueta acompanha a largura e a altura em unidades da fonte. A prévia aberta acompanha a edição. **⌘Z** desfaz o gesto inteiro.

Use **Visualizar → Mostrar caixa de seleção** (**⌥⇧⌘B**) para mostrar ou ocultar as alças. **Mostrar limites da camada** controla separadamente a moldura de todo o desenho.

Os modificadores seguem o [manual de edição de contornos do Glyphs](https://handbook.glyphsapp.com/editing-paths/). Para repetir os [testes da caixa](../Scripts/validate_resize_editor.swift), execute `TIPUS_BUILD_JOBS=1 Scripts/validate_text_editor.sh resize`.

### Cantos e nós suaves

Com **Selecionar (V)**, dê um duplo clique em um nó do contorno. O quadrado azul indica um canto. Arraste uma das alças para mudar apenas aquele lado da curva. Dê outro duplo clique no mesmo nó para voltar ao círculo verde. Nesse modo, as duas alças ficam alinhadas. Ao arrastar uma, a oposta gira e conserva o próprio comprimento.

Se uma alça ainda estiver vertical ou horizontal ao reunir as duas, ela define a direção. Ao lado de um segmento reto, a direção vem da reta. O duplo clique dentro da forma continua selecionando o contorno inteiro. Use **⇧ + duplo clique** no nó para acrescentar o contorno à seleção.

O desenho abre sem preenchimento. Use o **quadrado** ao lado de **To** na barra inferior para alternar o preenchimento. O texto e as camadas de cor têm uma preferência de preenchimento separada. As linhas finas unem cada alça ao respectivo nó. A curva anterior fica visível em cinza claro durante o arraste de uma alça.

Para repetir os testes de [nós do D de exemplo](../Scripts/validate_nodes_editor.swift) e [geração, alças e prévia](../Scripts/validate_interactions_editor.swift), execute `TIPUS_BUILD_JOBS=1 Scripts/validate_text_editor.sh nodes interactions` em uma sessão gráfica do macOS.

### Letra-guia e prévia no editor

Ao abrir um glifo vazio como **A**, você vê uma letra cinza alinhada à linha de base. Ela continua visível enquanto você arrasta o primeiro retângulo. Ao soltar o mouse, o contorno toma o lugar da guia. Apague o desenho ou desfaça a criação para vê-la de novo. A guia usa a fonte arredondada do macOS e fica fora do arquivo e da exportação.

1. Clique no **olho** no canto inferior esquerdo para abrir ou recolher a prévia. Arraste a divisória para ajustar a altura. Um clique duplo na divisória restaura o tamanho inicial.
2. No menu ao lado do olho, **Mestra atual** acompanha o desenho em edição. Para ver uma instância, escolha seu nome. Ambos mostram o texto da aba e, se você abriu uma única letra, mostram só aquela letra.
3. Para comparar pesos, escolha **Mostrar todas as instâncias**. A prévia desenha o glifo ativo uma vez por instância estática ativa. Em **Visíveis na comparação**, use os olhos para escolher quais entram. Sem instâncias ativas, o menu oferece apenas a mestra atual e a seleção de mestra, quando houver outras.
4. Nos botões de direção, selecione a **seta para baixo** para escrever verticalmente. A prévia vai para a direita e a divisória passa a ajustar a largura. Ao escolher escrita da esquerda para a direita, da direita para a esquerda ou automática, a prévia volta à parte inferior. Cada posição mantém seu tamanho enquanto a janela está aberta.

O **círculo bicolor** inverte o contraste da prévia. **F** vira a imagem de cabeça para baixo. O controle deslizante aplica desfoque para avaliar a legibilidade. Arraste o texto horizontalmente para reposicioná-lo ou clique duas vezes em uma letra para editá-la. O clique direito na prévia dá acesso ao tamanho, à centralização do glifo ativo e ao fundo quadriculado. O zoom do desenho é independente.

O botão **To** alterna entre kerning ativo, travado e desligado. Com o cadeado, você pode ajustar pares de kerning com os atalhos de espaçamento lateral desativados. As opções de visualização preservam os dados da fonte.

As referências públicas de comportamento incluem o [manual da prévia](https://handbook.glyphsapp.com/previewing-and-testing/), os [modos de kerning](https://handbook.glyphsapp.com/kerning/) e as [direções de escrita](https://handbook.glyphsapp.com/entering-text/). Execute `TIPUS_BUILD_JOBS=1 Scripts/validate_text_editor.sh preview` para repetir os [testes de prévia](../Scripts/validate_preview_editor.swift).

### Marcas, junções e kerning no texto

Abra [Marcas.glyphs](verificacoes/Marcas.glyphs) e selecione a ferramenta Texto (T). O exemplo tem duas abas. Na aba com letras latinas, compare AV sem acento, com agudo, com mácron e agudo e com um ponto abaixo. Na aba com hebraico, selecione **Automática (texto misto)** na barra inferior. O sinal vocálico fica sob a primeira letra hebraica.

![Comparação de AV, acentos empilhados e texto misto](verificacoes/marcas-no-editor.png)

O botão **Recursos OpenType**, ao lado de **To** na barra inferior, controla a composição do desenho e da prévia. As opções não modificam o arquivo nem as instruções OpenType de exportação.

- **Kerning** preserva o espaço entre as duas letras mesmo com marcas encaixadas entre elas. Na fonte de exemplo, o ajuste de AV é de −95 unidades.
- **Encaixar marcas na base** usa âncoras correspondentes como \`top\` e \`_top\` ou \`bottom\` e \`_bottom\`. As marcas sem espaçamento permanecem editáveis. Clique sobre uma marca para posicionar o cursor ou dê um clique duplo para editar seu contorno.
- **Empilhar marcas** usa a âncora da marca anterior. Desative a opção para comparar duas marcas na mesma base. Essa opção depende do encaixe estar ativo.
- **Junções cursivas** conecta \`exit\` a \`entry\` em trechos da direita para a esquerda. Use uma fonte com essas âncoras e escolha a direção automática ou RTL. A junção usa os glifos já presentes no texto. A seleção contextual das formas árabes ainda está pendente.

A composição vertical continua usando as métricas e o kerning verticais. A exportação estática nativa de TTF e OTF precisa de Python com fontTools para compilar os recursos de posicionamento. O [teste com HarfBuzz](../Scripts/validate_mark_positions.py) compara as origens dos glifos dos arquivos exportados com as do editor.

### Comparar pesos na seção Camadas

Abra [Camadas.glyphs](verificacoes/Camadas.glyphs) no Tipus. No glifo B, a forma retangular facilita comparar as bordas. Escolha Light e feche o olho de Medium para ver apenas Bold ao fundo. No glifo O, edite Medium com as outras duas mestras visíveis para comparar as curvas internas.

Clique no nome de uma mestra para editar o desenho daquele peso. O Tipus mantém o zoom e a posição ao trocar a mestra do mesmo glifo. O olho controla a linha fina de referência que aparece quando você edita outra camada. A camada ativa continua editável mesmo com o olho fechado. **Editar → Mostrar todas as mestras** alterna os olhos das mestras em conjunto. A ferramenta de edição de todas as camadas exibe todas as mestras enquanto estiver em uso.

- **+** cria outra mestra para a fonte inteira, com cópias dos desenhos e do kerning da mestra ativa. Partindo de Regular em 400, o Tipus sugere Bold em 700 se estiver disponível. Ajuste o nome e os valores dos eixos antes de confirmar. O desenho só ganha peso quando você o modifica.
- **Duplo clique** na mestra permite renomear e mudar a posição nos eixos. Para comparar contornos, abra o olho da outra mestra. Duas cópias idênticas ficam exatamente sobrepostas até você alterar uma delas.
- **Clique direito** em uma linha ou use **…** na camada ativa. **Cor da referência** muda apenas a visualização. Os olhos e as cores de referência pertencem à janela e não entram no arquivo. **Nova camada → Cor** e **Paleta de cor** criam desenhos de cor do próprio glifo. **Intermediária** e **Alternativa** usam coordenadas ou faixas dos eixos.
- **Criar cópia de segurança** guarda uma camada do glifo atual. **Usar como mestra** troca o desenho da cópia com o da mestra correspondente. O desenho anterior fica na cópia. O botão **−** numa camada secundária remove apenas essa camada. Numa mestra, ele pede confirmação para removê-la da fonte inteira.
- **Reinterpolar** recalcula o desenho, os componentes, as âncoras e a largura da camada clicada. **Reinterpolar métricas** conserva a forma, reposiciona o desenho e calcula a largura pelas margens interpoladas. Em um eixo, o Tipus usa os dois vizinhos que cercam o peso, ou extrapola a partir dos dois mais próximos numa extremidade. Com apenas Light e Bold, crie uma camada intermediária para obter uma terceira posição. Nenhum dos dois extremos sozinho determina o outro.
- Enquanto uma camada ainda está sem desenho, o editor não destaca diferenças contra ela em vermelho. A validação para interpolação e exportação continua verificando todas as origens. Para evitar problemas, mantenha os contornos e os nós correspondentes na mesma ordem.

Referências de comportamento disponíveis no [manual de Camadas](https://handbook.glyphsapp.com/palette/layers/) e nas discussões de [reinterpolação](https://forum.glyphsapp.com/t/reinterpolation-overwrites-master/11501) e [métricas](https://forum.glyphsapp.com/t/linked-metrics-are-shown-as-out-of-sync-in-intermediate-layers/26495). Para repetir o [teste das camadas](../Scripts/validate_layers_editor.swift), execute `TIPUS_BUILD_JOBS=1 Scripts/validate_text_editor.sh layers`.

### Barra lateral direita

Na seção **Transformações**, ajuste o número pelas setas ou digite com ponto ou vírgula. Clique em um dos dois ícones ao lado do campo para escolher o sentido. **Return** aplica apenas a operação da linha atual. Mudar de campo mantém os valores sem alterar o desenho. Cada operação pode ser desfeita com **⌘Z**.

- **Escala** começa em 110%. Com o cadeado fechado, X controla os dois eixos. Clique no cadeado para liberar Y. O botão da esquerda aplica o fator inverso. Para voltar de 110% ao tamanho inicial, mantenha o valor em 110% e clique à esquerda.
- **Girar** usa o ângulo indicado. Segure **⌥** ao clicar para girar 90°. **Inclinar X** desloca o topo para a esquerda ou direita e **Inclinar Y** desloca o lado direito para baixo ou para cima. As operações usam a origem escolhida no topo da seção.
- **Mover** usa os deslocamentos X e Y. Para definir a posição e o tamanho diretamente, edite os campos de **Seleção**. O campo de nome aparece quando há uma única âncora selecionada. A seção **Componente** expande ao selecionar um componente.
- No macOS 14 ou posterior, os três ícones sobrepostos da última linha operam em contornos fechados. **Unir** remove sobreposições na seleção ou em toda a camada se nada estiver selecionado. **Subtrair** recorta os demais contornos com os selecionados. **Interseção** mantém a área comum aos dois grupos. Sem seleção, essas duas operações usam o contorno da frente como recorte. Com todos os contornos selecionados, o Tipus usa o primeiro como base e os demais como recorte, seguindo o menu Vetores.

Para repetir os [testes do inspetor](../Scripts/validate_inspector_editor.swift) no Mac, execute `TIPUS_BUILD_JOBS=1 Scripts/validate_text_editor.sh inspector`.

### Alinhar contornos e usar as métricas do master

- Na paleta **Transformações**, selecione contornos inteiros e use os botões de alinhamento ou distribuição. Cada contorno completo se desloca como uma peça. A caixa de uma curva é calculada pelos extremos do desenho. Os pontos de controle podem ficar fora dela.
- Para mover a seleção inteira até uma métrica, use a ferramenta de seleção e abra **Vetores → Alinhar à métrica…**. Escolha se quer alinhar a base, o centro ou o topo da seleção. Um componente bloqueado ou sem desenho impede a operação em bloco. ⌘Z desfaz o movimento de uma vez.
- No seletor **Pivô**, escolha a linha de base, a altura-x, a altura de caixa alta, a metade dessas alturas, a ascendente, a descendente ou o centro da camada. O ponto fica na metade da largura da camada e acompanha o master atual. Clique em um dos nove pontos para voltar à caixa de seleção. Com a ferramenta de girar ou escalar, clique no desenho para escolher um ponto livre.

## Arquitetura

```
Sources/
  TipusCore/               # sem dependência de AppKit
    Model.swift            # modelo e achatamento de curvas
    GlyphsFile.swift       # leitura de documentos .glyphs
    GlyphsFileWriter.swift # gravação em formato 3
    OpenStepParser.swift   # interpretação de dados OpenStep
    StagedOutput.swift     # preparação e troca dos arquivos de destino
    TTFWriter.swift        # exportador OpenType/TrueType
    SampleFont.swift       # documento de demonstração
  Tipus/                   # AppKit
    AppDelegate.swift      # menus e ciclo de vida
    DocumentSafety.swift   # recuperação, revisão em disco e fechamento
    MainWindowController.swift
    FontSession.swift      # estado, seleção e undo/redo
    EditorView.swift       # canvas Bézier
  TipusExport/             # linha de comando
  TipusQuickLook/          # provedores de prévias e miniaturas
  TipusSelfTest/           # verificações sem XCTest
```

## Medidas da mestra

A seção **Dimensões** do inspetor mostra a ascendente, a altura das
maiúsculas, a altura-x, a linha de base e a descendente em unidades de fonte.
O esquema **Ap** acompanha as proporções da mestra selecionada, mesmo quando a
fonte ainda não tem contornos. As duas letras são uma ilustração do Tipus.

![Esquema com as medidas verticais da mestra](verificacoes/dimensoes.png)

## Interface e compatibilidade

A paleta e o espaçamento estão em `DesignTokens.swift` e `UIStyle.swift`.
Os nós de canto são quadrados. Os círculos preenchidos indicam nós suaves
e os vazados representam controles fora da curva. Os testes de interface
conferem o contraste dos cantos nos dois modos de aparência.

## Limites e proteção de documentos

- O formato 4 é somente leitura. Para conservar a estrutura de uma fonte v2,
  use **Salvar cópia em Glyphs 2…**. Guarde o original.
- Salvar em UFO ou DesignSpace pode omitir informações específicas de outros
  formatos. Ao exportar fontes editáveis, use uma pasta nova. Ao salvar outro
  DesignSpace, confira os nomes das mestras na pasta de destino.
- Fechar a janela e encerrar o app verificam alterações pendentes. O Tipus
  também mantém cópias periódicas de recuperação em
  `~/Library/Application Support/Tipus/Recovery`. Após uma interrupção, abra o
  aplicativo sem selecionar um documento para receber a oferta de recuperação.
  Mudanças posteriores à última cópia podem se perder.
- As exportações estáticas oferecem TTF e OTF. O suporte a fontes variáveis
  requer fontmake. Na exportação nativa por instâncias, recursos OpenType
  precisam de fontTools. Se a compilação dos recursos falhar, o aplicativo
  pede confirmação antes de prosseguir. No comando `--out`, a opção
  `--allow-incomplete yes` aceita explicitamente essa perda. O modo de caminho
  posicional da CLI é o gravador de contornos de uma única mestra.
- No exportador nativo, componentes cíclicos ou com mais de oito níveis
  interrompem a exportação com um aviso. Simplifique a cadeia de componentes
  antes de tentar novamente.
- Antes de regravar uma fonte aberta, o Tipus confere se o arquivo mudou
  em disco. Se outra aplicação o alterou, cancele ou salve uma cópia
  com outro nome para preservar as duas versões.
- Plugins e scripts Python têm as permissões da conta que executa o app.
  Instale somente código em que confia. A janela de macros permite cancelar
  um script. A assinatura local de desenvolvimento não equivale à notarização.

## Licença

O código original, os exemplos criados para o projeto e a arte original do ícone do Tipus
são distribuídos sob a [licença MIT](../LICENSE).

Copyright (c) 2026 Tipus Contributors

Os componentes e dados de terceiros mantêm suas próprias licenças, descritas
em [THIRD_PARTY.md](../THIRD_PARTY.md). No aplicativo, o menu
**Tipus → Licenças de terceiros…** abre a pasta com a licença do Tipus
e os avisos de terceiros.

“Glyphs” é marca de seu respectivo titular. O projeto é independente.
