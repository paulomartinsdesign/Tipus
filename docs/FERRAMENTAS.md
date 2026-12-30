# Barra de desenho do Tipus

Abra uma fonte e clique duas vezes em um glifo. A barra tem 14 botões centrais. Os quatro triângulos indicam grupos. Mantenha o botão pressionado, clique no triângulo ou use o botão direito para abrir as opções. A ferramenta ativa fica azul. A escolha de cada grupo dura até fechar a janela. **Visualizar → Ferramentas** também dá acesso às opções individuais.

## Experimente com um retângulo

1. Pressione **F** e arraste. Segure **⇧** durante o arraste para desenhar um quadrado. **⇧F** troca para a elipse.
2. Pressione **V** para voltar à seleção. Se estiver no laço, escolha a seta pelo menu. Use **⌥ + clique** no meio de um lado reto para criar duas alças. Arraste uma delas para curvar o lado.
3. Na **Borracha**, clique em um nó para removê-lo ou arraste sobre vários nós. Segure **⌥** e clique no meio do trecho curvo para apagar somente esse trecho. A prévia marca os pontos atingidos. **⌘Z** desfaz o gesto inteiro.
4. Troque para o **Estilete** com **⇧E**. Arraste de dentro para fora da forma até cruzar uma borda. Um X azul indica duas pontas abertas que ocupam a mesma posição. Com a seta, arraste uma ponta para separá-las. Desfaça as edições e atravesse a forma de um lado ao outro para obter dois contornos fechados.
5. Segure **Espaço** para conferir o preenchimento e arrastar o desenho. Solte para voltar à ferramenta anterior.

## Colar vetores do Illustrator

Na versão em desenvolvimento, copie o desenho sem exportar um arquivo intermediário.

1. Selecione os caminhos no Illustrator e pressione **⌘C**.
2. No Tipus, abra o glifo com um clique duplo, escolha a seta de seleção e pressione **⌘V**. Também é possível selecionar uma única célula na grade e colar diretamente. Com a ferramenta Texto, **⌘V** continua inserindo texto.
3. Os novos contornos chegam selecionados na camada ativa. Arraste a seleção para posicioná-la ou clique fora e selecione um nó para editar a curva. **⌘Z** desfaz toda a colagem em uma etapa.

O canto inferior esquerdo do conjunto fica na origem do glifo. A distância entre as formas e a largura do glifo são mantidas. Em PDF, cada ponto corresponde a uma unidade da fonte. Se a altura das maiúsculas for 700, experimente um desenho de 700 pt de altura.

Se o desenho não aparecer, marque **PDF** em **Illustrator → Preferências → Gerenciamento da área de transferência** e copie a seleção novamente. O Tipus também aceita SVG simples, inclusive como código. Quando os dois formatos estão disponíveis, usa o PDF. Veja as [opções da área de transferência da Adobe](https://helpx.adobe.com/br/illustrator/desktop/manage-objects/edit-objects/copy-artwork-using-clipboard.html).

O Tipus importa a geometria. Um traço aberto continua sendo uma linha central editável. Para conservar a espessura como parte do desenho, expanda o traço antes de copiar. Converta texto em contornos e confira máscaras, efeitos e preenchimentos complexos. Imagens de bitmap, cores e estilos não são importados como contornos. O formato AICB sozinho não é aceito.

## Ferramentas e atalhos padrão

| Ferramenta | Tecla | Gesto |
|---|---|---|
| Seleção | V, ⇧V | V retoma o modo escolhido. ⇧V alterna entre seta, todas as camadas e laço. A seta seleciona por retângulo. O laço contorna os nós e as âncoras. |
| Caneta | P | Clique para traçar retas. Arraste para puxar as alças. A alça de saída fica visível e passa a fazer parte do desenho no próximo trecho. Clique no primeiro nó para fechar. |
| Borracha e estilete | E, ⇧E | E retoma a opção mais recente. ⇧E alterna. Com a borracha, ⌥ remove segmentos. Com uma seleção de nós, ⌥⌫ abre o traçado. |
| Lápis e pixel | B, X | B desenha à mão livre com curvas editáveis. Termine perto do começo para fechar. X pinta quadrados do tamanho da grade. Comece sobre um quadrado preenchido para apagar. ⇧B ou ⇧X alterna. |
| Retângulo e elipse | F, ⇧F | F retoma a última forma. ⇧F alterna. O modificador ⇧ durante o arraste iguala os lados. |
| Girar | R | Clique para fixar o pivô e arraste para girar. |
| Redimensionar | S | Clique para fixar o pivô e arraste para mudar a escala. |
| Texto | T | Digite glifos no editor. Esc volta ao desenho. |
| Anotações | A | Use a paleta inferior para escolher texto, seta, círculo, mais ou menos. Para mover, selecione a seta de seleção e arraste a anotação. Duplo clique edita o texto. ⌫ apaga a anotação selecionada. |
| Mão | H | Arraste para deslocar o canvas. |
| Zoom | Z | Clique para ampliar a partir do ponteiro. ⌥ + clique reduz. |
| Medidas | L | Arraste uma linha para medir a distância, o ângulo e os intervalos entre cruzamentos. |
| SuperTool | U | Aponte para um nó ou selecione um nó para medir até o cruzamento horizontal ou vertical mais próximo. |
| TrueType Instructor | I | Selecione nós e use o botão direito para editar instruções TrueType. O controle inferior altera a amostra entre 4 e 256 pixels por em, em tons de cinza ou monocromática. |

Os atalhos de ferramenta ficam suspensos ao escrever com **T**. Se uma letra já estava personalizada, a preferência salva tem prioridade. Consulte o [guia de atalhos](ATALHOS.md) para mudar ou restaurar uma tecla.

## Escopo desta versão

- **Todas as camadas** mostra as outras mestras e movimenta nós correspondentes com o mouse ou as setas. São necessárias a mesma sequência de tipos de nó e a mesma estrutura de contornos. Camadas de backup, fundos e mestras incompatíveis ficam de fora. Não há propagação geral de cortes e exclusões.
- **Borracha** tem raio de seis pontos de tela. Ao usar ⌥ muito perto de um vértice, os dois trechos adjacentes podem entrar nesse raio.
- **Estilete** pode converter segmentos quadráticos em cúbicos ao dividir um contorno. Confira as outras mestras antes de interpolar um glifo editado.
- **Pixel** usa o comprimento principal da grade e exige pelo menos duas unidades. O app avisa quando ela é pequena demais. A configuração da fonte permanece sob controle do usuário. Cada célula é um quadrado vetorial editável.
- **Anotações** grava os registros na camada principal. As ferramentas de texto e formas usam os campos de posição, tipo, ângulo e largura. Para mover uma anotação, use a primeira opção da paleta.
- **SuperTool** cobre a seleção e a medição local nos dois eixos. A amostra de **TrueType Instructor** rasteriza o contorno na resolução escolhida. Ela não executa o programa de hinting da fonte.
