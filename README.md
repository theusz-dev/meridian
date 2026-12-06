<p align="center">
  <img src="docs/assets/icon-512.png" width="128" alt="Ícone do Meridian">
</p>

<h1 align="center">Meridian</h1>

<p align="center"><strong>Suas imagens, no ponto mais alto.</strong><br>
Visualizador de imagens nativo, rápido e minimalista para macOS.</p>

<p align="center">
  <a href="https://github.com/theusz-dev/meridian/releases/latest/download/Meridian-macOS.zip"><strong>Baixar para Mac</strong></a> ·
  <a href="https://theusz-dev.github.io/meridian/">Site</a> ·
  <a href="https://github.com/theusz-dev/meridian/releases">Versões</a>
</p>

O Meridian abre suas fotos na hora e sai do caminho. Navegue por pastas inteiras, compare imagens lado a lado em janelas independentes, amplie até o último pixel e recorte ou gire sem nunca alterar o arquivo original. Funciona no macOS 14 ou posterior, em Macs com Apple Silicon e Intel. Interface em português.

## Instalar

1. Baixe o [Meridian-macOS.zip](https://github.com/theusz-dev/meridian/releases/latest/download/Meridian-macOS.zip) da versão mais recente.
2. Abra o ZIP e arraste o **Meridian** para a pasta **Aplicativos**.
3. Abra o Meridian. Na primeira vez, o macOS avisa que não consegue verificar o desenvolvedor, porque o app é gratuito e ainda não é autenticado pela Apple. Feche o aviso, abra **Ajustes do Sistema › Privacidade e Segurança**, role até o fim e clique em **Abrir Mesmo Assim**. Isso só é necessário uma vez.

Se preferir o Terminal, este comando faz o mesmo que o passo 3:

```bash
xattr -dr com.apple.quarantine /Applications/Meridian.app
```

## Usar como visualizador padrão

1. Instale o Meridian em **Aplicativos** e abra o app.
2. Na barra de menus do macOS, escolha **Meridian › Usar como visualizador padrão…**.
3. Confirme as solicitações do macOS, se aparecerem. O Meridian configura os formatos de imagem compatíveis, como JPG, PNG e HEIC.

### Pelo Finder

Se estiver usando uma versão anterior do Meridian sem essa opção, defina o visualizador padrão pelo Finder.

1. Selecione uma imagem no Finder e pressione **⌘I** para abrir **Obter Informações**.
2. Em **Abrir com**, escolha **Meridian**. Se ele não aparecer na lista, escolha **Outra…** e selecione o Meridian na pasta **Aplicativos**.
3. Clique em **Alterar Tudo…** e confirme.

Pelo Finder, a mudança vale para o formato da imagem selecionada. Repita com um arquivo de cada formato que quiser abrir no Meridian. [Instruções do Finder no Suporte da Apple](https://support.apple.com/pt-br/guide/mac-help/mh35597/mac).

## Atualizar

Depois de instalar a primeira versão em **Aplicativos**, você pode atualizar pelo próprio Meridian. O app consulta novas versões automaticamente, em intervalos de cerca de seis horas enquanto estiver aberto. Você também pode consultar agora em **Meridian › Buscar atualizações…**.

Quando o aviso aparecer, clique em **Instalar Atualização**. O Meridian baixa a nova versão, verifica a assinatura EdDSA e substitui o app instalado. Se a janela mostrar **Instalar e Reabrir**, clique para voltar ao Meridian na versão nova.

No aviso, você pode optar por **Baixar e instalar atualizações futuras automaticamente**. Para desativar a consulta periódica, desmarque **Meridian › Buscar atualizações automaticamente**. Se você estiver com uma versão anterior à introdução desse recurso, instale a versão atual uma vez pelo [ZIP oficial](https://github.com/theusz-dev/meridian/releases/latest/download/Meridian-macOS.zip).

## Usar

Abra uma pasta para navegar pelas imagens em ordem natural de nome. Você pode filtrar a lista pelo nome do arquivo.

Arraste uma imagem para uma janela do Meridian para abri-la ali. Ao arrastar várias imagens de uma vez, selecionar vários arquivos com ⌘O ou abrir uma seleção pelo Finder, cada arquivo abre em uma janela com navegação, zoom, rotação e recorte próprios. Uma janela vazia pode receber a primeira imagem. Para comparar fotos da mesma pasta, clique com o botão direito em uma miniatura e escolha **Abrir em nova janela**.

Abra o menu **Janela** e escolha **Colocar duas janelas lado a lado** para organizar a janela ativa e outra janela visível na mesma tela. Também é possível mover e redimensionar cada janela livremente.

## Atalhos

| Ação | Atalho |
| --- | --- |
| Nova janela | ⌘N |
| Abrir uma ou várias imagens | ⌘O |
| Abrir pasta | ⇧⌘O |
| Abrir a imagem atual em outra janela | ⇧⌘N |
| Colocar duas janelas lado a lado | ⌥⌘T |
| Imagem anterior ou seguinte | ← ou → |
| Filtrar imagens | ⌘F |
| Ajustar à janela ou exibir a 100% | ⌘0 ou ⌘1 |
| Ajustar a janela ao tamanho da foto | ⌥⌘0 ou clique duplo no nome da foto |
| Aumentar ou diminuir zoom | ⌘+ ou ⌘− |
| Girar à esquerda ou à direita | ⌘L ou ⇧⌘L |
| Recortar | ⌘K |
| Cancelar recorte ou ajustar a imagem à janela | Esc |
| Mostrar ou ocultar a lista de imagens | ⌥⌘S |
| Salvar cópia | ⇧⌘S |

Use a pinça do trackpad ou a roda do mouse para ampliar. Quando a imagem estiver ampliada, arraste para mover. No recorte, arraste os cantos para redimensionar ou arraste a área selecionada para movê-la.

A foto ocupa a janela inteira. Os controles flutuam sobre ela em vidro: o nome no topo, as ferramentas numa coluna à direita e as miniaturas da pasta numa tira na base, que acompanha a imagem atual. Quando o mouse fica parado, tudo some; basta mexer o mouse para os controles voltarem. A lista completa da pasta, com busca, abre com ⌥⌘S ou ⌘F. Pressione Esc para ajustar uma imagem ampliada à janela. O botão de informações reúne as dimensões, o formato e o tamanho do arquivo.

O Meridian mantém a foto na tela enquanto prepara a próxima e carrega mais detalhes conforme a resolução da janela e o zoom. A transição respeita a opção Reduzir Movimento do macOS.

O recorte e o giro podem ser exportados em PNG ou JPEG, na resolução da imagem de origem. O Meridian preserva o arquivo original. Formatos como GIF e TIFF de múltiplas páginas são exibidos como imagem estática.

## Compilar

Execute `./Scripts/build-app.sh` com as ferramentas de linha de comando do Xcode. O script cria o aplicativo universal e o ZIP em `dist/`, com assinatura ad hoc.

Depois de configurar a chave na seção abaixo, use estes comandos para incluir o atualizador na compilação local.

```bash
sparkle="$(./Scripts/fetch-sparkle.sh)"
publica="$("$sparkle/bin/generate_keys" --account io.github.theusz-dev.meridian -p)"
MERIDIAN_UPDATE_PUBLIC_KEY="$publica" ./Scripts/build-app.sh
```

## Configurar a assinatura de atualizações

O Sparkle guarda a chave privada no **Acesso às Chaves**. Para que o GitHub Actions publique automaticamente por tag, faça esta configuração uma vez no Mac, com o GitHub CLI autenticado e acesso de administração ao repositório. O workflow usa a variável `MERIDIAN_UPDATE_PUBLIC_KEY` para incluir a chave pública no app e o segredo `MERIDIAN_UPDATE_PRIVATE_KEY` para assinar o ZIP e o feed.

```bash
(
  set -eu
  umask 077
  sparkle="$(./Scripts/fetch-sparkle.sh)"
  repo="theusz-dev/meridian"
  conta="io.github.theusz-dev.meridian"

  "$sparkle/bin/generate_keys" --account "$conta"
  publica="$("$sparkle/bin/generate_keys" --account "$conta" -p)"
  gh variable set MERIDIAN_UPDATE_PUBLIC_KEY --repo "$repo" --body "$publica"

  chave_dir="$(mktemp -d "${TMPDIR:-/tmp}/meridian-sparkle.XXXXXXXX")"
  trap 'rm -f "$chave_dir/chave-privada"; rmdir "$chave_dir"' EXIT
  "$sparkle/bin/generate_keys" --account "$conta" -x "$chave_dir/chave-privada"
  gh secret set MERIDIAN_UPDATE_PRIVATE_KEY --repo "$repo" < "$chave_dir/chave-privada"
)
```

O comando envia a chave privada diretamente ao segredo do GitHub e apaga o arquivo temporário ao terminar. Preserve a chave no Acesso às Chaves para assinar versões futuras. [Guia de assinatura do Sparkle](https://sparkle-project.org/documentation/), [documentação do GitHub CLI para segredos](https://cli.github.com/manual/gh_secret_set).

## Publicar uma versão

O app consulta o repositório público `theusz-dev/meridian` no GitHub. Na primeira publicação, configure esse repositório como `origin` e envie a branch `main`. Para publicar a landing page, selecione **main** e **/docs** nas configurações do GitHub Pages. [Configurar o GitHub Pages](https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site).

Atualize `CFBundleShortVersionString` e incremente `CFBundleVersion` em `Resources/Info.plist`. Envie o commit com as mudanças antes de publicar.

### Assinar neste Mac

Use a chave do **Acesso às Chaves** para assinar localmente. O GitHub recebe o ZIP e o catálogo assinados.

```bash
sparkle="$(./Scripts/fetch-sparkle.sh)"
conta="io.github.theusz-dev.meridian"
publica="$("$sparkle/bin/generate_keys" --account "$conta" -p)"
versao="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
tag="v$versao"
MERIDIAN_UPDATE_PUBLIC_KEY="$publica" ./Scripts/build-app.sh
MERIDIAN_KEYCHAIN_ACCOUNT="$conta" ./Scripts/generate-appcast.sh "$tag" dist/Meridian-macOS.zip dist/appcast.xml
gh release create "$tag" dist/Meridian-macOS.zip dist/appcast.xml \
  --repo theusz-dev/meridian --target "$(git rev-parse HEAD)" --latest --generate-notes
```

### Publicar pelo GitHub Actions

1. Configure a variável e o segredo do workflow conforme a seção anterior.
2. Crie e envie uma tag com o mesmo número de versão:

   ```bash
   versao="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
   git tag "v$versao" && git push origin "v$versao"
   ```

3. O GitHub Actions compila o app, assina o ZIP e o feed com a chave do Sparkle e publica os dois na página de [Releases](https://github.com/theusz-dev/meridian/releases).

As instalações com o atualizador ativo consultam o [feed da última versão pública](https://github.com/theusz-dev/meridian/releases/latest/download/appcast.xml). [Guia de publicação do Sparkle](https://sparkle-project.org/documentation/publishing/).

## Licença

[MIT](LICENSE). A identidade visual está descrita em [BRAND.md](BRAND.md).

O pacote do app inclui a licença do [Sparkle](https://github.com/sparkle-project/Sparkle).
