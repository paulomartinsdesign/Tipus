# Barra de menus do Tipus

Para experimentar os comandos de desenho, abra uma fonte, clique duas vezes em um glifo e use **Visualizar → Ferramentas**. Para encontrar um comando pelo nome, abra **Ajuda** ou pressione **⌘,**. O [guia de atalhos](ATALHOS.md) compara os perfis Tipus e Clássico.

## Arquivo

- **Novo** (⌘N) abre diretamente um documento de 66 glifos. **Novo projeto…** (⌥⌘N) mostra a [galeria de escritas](GUIA.md#janela-de-início-e-novo-projeto). **Novo a partir de conjuntos de glifos…** abre a mesma galeria com foco na busca.
- Em **Dados da fonte** na galeria, ajuste a família e as unidades por em. Com **Preparar glifos para** desligado, o projeto começa só com o espaço.
- **Abrir…** (⌘O) também [importa fontes TTF e OTF](GUIA.md#abrir-uma-fonte-ttf-ou-otf) como projetos editáveis na versão em desenvolvimento.
- **Abrir recentes** usa a lista da janela de início. Limpar o menu conserva os arquivos no disco. **Abrir…** e a troca de documento pelos recentes pedem confirmação quando há alterações pendentes.
- **Salvar Tudo** grava a fonte da janela e suas abas. O aplicativo edita uma fonte por vez. **Reverter…** recupera a última versão aberta ou salva em memória, com confirmação e um passo de desfazer. Não relê mudanças feitas fora do aplicativo.
- **Importar** abre uma cópia editável de um projeto gravável, de um TTF ou de um OTF. Também carrega uma lista de glifos em UTF-8 para revisão antes da criação. A proteção de formatos somente leitura continua ativa.
- **Dados da fonte…** abre as seis abas de configuração. **Exportar…** gera as fontes finais. **Gerar instância editável…** cria uma instância por vez. **Imprimir…** abre a prova em PDF, com impressão opcional.

## Editar e Glifo

- **Colar** (⌘V) também [insere contornos em PDF ou SVG](FERRAMENTAS.md#colar-vetores-do-illustrator) no editor ou em uma única célula selecionada na grade da versão em desenvolvimento.
- Na grade, **Cortar**, **Copiar** e **Colar** incluem as camadas. **Inverter seleção** considera só os glifos visíveis. **Info para seleção** informa nomes, códigos e larguras ou, ao desenhar, os objetos selecionados e os limites dos nós.
- **Manter as seleções sincronizadas nas camadas** conserva os nós quando os contornos e tipos de ponto correspondem, as âncoras pelo nome e os componentes pela posição e referência. A seleção de guias é local. **Mostrar todas as mestras** sobrepõe os contornos das outras mestras.
- **Validar fonte…** verifica nomes, códigos Unicode, referências a componentes, métricas e compatibilidade. **Comparar fontes…** compara com outro arquivo e **Comparar família…** aceita vários. O relatório inclui cobertura, Unicode, mestras, largura e desenho da primeira camada. Essa conferência não substitui uma prova de exportação.
- **Adicionar glifos…** aceita caracteres, nomes e receitas. **Atualizar dados do glifo** completa códigos Unicode ausentes a partir de nomes reconhecidos e preserva os códigos já atribuídos.
- **Adicionar imagem…** vincula uma imagem ao glifo. Mantenha o arquivo de imagem junto da fonte. **Definir âncoras** acrescenta as âncoras básicas ausentes e **Resetar âncoras** reposiciona essas âncoras pelos limites do desenho. Os nomes personalizados permanecem intactos.
- **Glifo → Fonte** reúne as features, os eixos, os grupos de kerning e as verificações. As opções de cor e camadas especiais ficam em **Glifo → Camadas**.

## Vetores

- **Arredondar coordenadas** respeita a seleção. **Transformações…** usa a origem do inspetor. **Definir plano de fundo…** copia as formas e âncoras de uma camada. **Interpolar com plano de fundo…** mistura o desenho e o fundo em uma porcentagem de 0 a 100, se as estruturas forem compatíveis.
- Em **Outro**, selecione duas extremidades abertas para **Reconectar nós**. Para **Afiar canto**, selecione as duas pontas de um chanfro ou de uma curva entre retas que se encontram ao serem prolongadas.
- **Converter para cúbico** eleva o grau das quadráticas. **Converter para quadrático** usa a aproximação Cu2Qu com tolerância de 0,5 unidade. A operação afeta os contornos selecionados ou toda a camada se não houver nós selecionados. Camadas com hints e conversões que perderiam dados das alças têm proteção. Confira a compatibilidade entre mestras após alterar o número de nós.

## Filtro

**⌘R** repete o último filtro confirmado apenas na camada atual. Cancelar a prévia conserva o filtro anterior.

| Comando | O que faz no Tipus |
|---|---|
| Ordem das formas | Ordena por tipo ou posição. Preserva camadas com hints |
| Extrudar | Adiciona faces vetoriais editáveis com deslocamento X e Y |
| Glifo como imagem | Exporta a silhueta preta em PNG transparente com até 1024 pixels. Não modifica a fonte |
| Expandir vetores | Desloca contornos ou cria um traço |
| Hachurar | Desenha linhas paralelas dentro da forma |
| Arredondar cantos | Substitui cantos por arcos |
| Criar linhas | Aproxima curvas por segmentos retos de comprimento semelhante |
| Fonte arredondada | Aplica espessura e terminações arredondadas aos caminhos abertos |
| Roughenizer | Introduz irregularidades com parâmetros ajustáveis |

## Visualizar, Script, Janela e Ajuda

- **Navegação** reúne mestras, abas e grade. **Mostrar nós** controla pontos e alças. As opções de exibição mudam a tela sem editar os dados da fonte.
- A linha de medida atravessa o glifo na metade da altura-x. A espessura das hastes usa cortes horizontal e vertical no centro do desenho. Selecione dois nós para medir a distância entre eles.
- A prévia pixel mostra uma amostra monocromática de até 32 pixels ampliada. Os membros dos grupos de kerning aparecem ao lado. A [ferramenta Anotações](FERRAMENTAS.md) permite editar textos, setas, círculos e sinais.
- **Script** reúne scripts e plugins instalados. **Executar último script** repete o código da última execução bem-sucedida da sessão, inclusive do painel de macros. Confira a fonte ativa antes de executar. Um resultado assíncrono não substitui uma edição feita enquanto o script rodava.
- **Janela** reúne o painel de macros, a paleta, o kerning e o administrador de plugins. **Painel de glifos** volta à grade ou lista com a barra lateral. **Painel de visualização** acompanha o glifo ativo. **Visualização do texto** abre uma prova de texto.
- **Ajuda** inclui um guia local, o registro de alterações e **Copiar diagnósticos**, com as versões do aplicativo e do macOS. Nada é enviado automaticamente.

Os comandos de gerenciamento de janelas e de texto que o macOS fornece variam conforme a versão do sistema. As extensões de terceiros dependem da instalação local. O teste de regressão da barra está em [validate_menus_editor.swift](../Scripts/validate_menus_editor.swift).
