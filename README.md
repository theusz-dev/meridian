# Lume

Visualizador de imagens para macOS 14 ou posterior, com suporte a Apple Silicon e Intel. Interface em português.

## Abrir

Abra [Lume.app](dist/Lume.app) no Finder. O [ZIP](dist/Lume-macOS.zip) contém o mesmo aplicativo e pode ser extraído para mover o Lume para Aplicativos. A cópia local tem assinatura ad hoc.

Abra uma pasta ou arraste uma imagem para a janela. Ao abrir um arquivo, o Lume mostra também as outras imagens da mesma pasta em ordem natural de nome. Você pode filtrar a lista pelo nome do arquivo.

## Atalhos

| Ação | Atalho |
| --- | --- |
| Abrir imagem | ⌘O |
| Abrir pasta | ⇧⌘O |
| Imagem anterior ou seguinte | ← ou → |
| Filtrar imagens | ⌘F |
| Ajustar à janela ou exibir a 100% | ⌘0 ou ⌘1 |
| Aumentar ou diminuir zoom | ⌘+ ou ⌘− |
| Girar à esquerda ou à direita | ⌘L ou ⇧⌘L |
| Recortar | ⌘K |
| Cancelar recorte ou sair do modo só imagem | Esc |
| Salvar cópia | ⇧⌘S |

Use a pinça do trackpad ou a roda do mouse para ampliar. Quando a imagem estiver ampliada, arraste para mover. No recorte, arraste os cantos para redimensionar ou arraste a área selecionada para movê-la.

Quando o zoom preenche toda a janela, o Lume mostra só a imagem. Leve o cursor ao topo para acessar as ferramentas ou pressione Esc para ajustar a imagem e voltar à interface. O botão de informações reúne as dimensões, o formato e o tamanho do arquivo.

O recorte e o giro podem ser exportados em PNG ou JPEG, na resolução da imagem de origem. O Lume preserva o arquivo original. Formatos como GIF e TIFF de múltiplas páginas são exibidos como imagem estática.

## Compilar

Execute `./Scripts/build-app.sh` com as ferramentas de linha de comando do Xcode. O script cria o aplicativo universal e o ZIP em `dist/`.
