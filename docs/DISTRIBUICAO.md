# Tipus para macOS

O app gerado por `./build-app.sh` tem assinatura local de desenvolvimento.
Ele serve para testar no Mac de compilação. A pasta de saída é `build/Tipus.app`.
O script prepara e verifica uma cópia antes de trocar a versão anterior. Uma
falha antes da troca mantém o app que já estava nessa pasta.

## Conferência local

```sh
TIPUS_BUILD_JOBS=1 ./build-app.sh
python3 -B Scripts/validate_tipus_bundle.py
python3 -B Scripts/release_macos.py --rehearse
python3 -B Scripts/release_macos.py --check
```

- A validação confere as assinaturas, os identificadores, os tipos de documento,
  os avisos de terceiros e a ausência de caminhos de usuário nos três executáveis.
  Também verifica se o Info.plist aponta para o ícone do Tipus e se o arquivo
  incluído no aplicativo é idêntico a `Support/AppIcon.icns`.
- O campo `TipusSourceRevision` do Info.plist identifica o commit. O sufixo
  `-dirty` indica alterações locais entre as entradas da montagem. Em uma
  cópia extraída sem Git a revisão é `unknown`, mesmo quando a pasta fica
  dentro de um repositório diferente. O campo `TipusSourceSHA256`
  permite conferir os arquivos listados por `Scripts/bundle_source.py` mesmo
  em uma cópia sem histórico. O resumo dos arquivos não garante que dois
  compiladores diferentes produzam os mesmos binários.
- O ensaio `--rehearse` trabalha em uma pasta temporária com o Hardened Runtime
  e assinatura ad hoc, primeiro nas duas extensões e depois no app. O ensaio
  não usa credenciais nem envia o aplicativo.
- A opção `--check` informa o que falta no Mac para a distribuição. O fluxo
  de publicação do projeto identifica a versão por uma tag no commit compilado
  e verifica se a árvore de trabalho está limpa. O ensaio local funciona
  mesmo antes de criar a tag.

## Distribuição fora da Mac App Store

Depois de confirmar a identidade do editor e os termos de distribuição,
compile a versão escolhida e confira a arquitetura do arquivo com
`lipo -archs build/Tipus.app/Contents/MacOS/Tipus`. A montagem local
usa a arquitetura do Mac de compilação.

O comando abaixo é uma ação externa. Ele usa um certificado **Developer ID
Application** e um perfil de autenticação do `notarytool` previamente criado
no Chaves. Ao executá-lo, uma cópia assinada do app será enviada à Apple.
Não coloque senhas ou chaves privadas nos arquivos do projeto.

```sh
python3 -B Scripts/release_macos.py --submit --identity "$TIPUS_SIGNING_IDENTITY" --profile "$TIPUS_NOTARY_PROFILE"
```

O script assina uma cópia com data e hora certificadas, aguarda a resposta
da Apple, anexa e valida o comprovante de notarização e executa a avaliação do
Gatekeeper. Só então gera o ZIP final na pasta `build`. A versão local não é
substituída por esse fluxo. Guarde o ID do envio e o SHA-256 do ZIP.

A verificação final ocorre em outro Mac, depois de baixar o ZIP pelo canal
escolhido. Confira a abertura pelo Finder com a proteção normal do macOS,
a criação de uma fonte, a gravação, a reabertura e a exportação.
Teste a barra de espaço e as miniaturas para um arquivo e um pacote
em um ambiente em que seja possível identificar as extensões do Tipus.
Registre a versão do macOS, a arquitetura, o commit e o resultado de cada
etapa. Um ensaio de assinatura local não cobre esse teste.

As orientações de [assinatura de código para macOS](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac/)
e [notarização via linha de comando](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
descrevem os requisitos e as ferramentas da Apple.
