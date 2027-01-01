# Versão do Meridian

Toda tarefa que altera o app (`Sources/`, `Resources/` ou o empacotamento em `Scripts/`) sobe a versão em `Resources/Info.plist` na mesma tarefa, antes de gerar o app:

- `CFBundleShortVersionString`: recurso novo sobe o número do meio (1.7.0 → 1.8.0); correção sobe o último (1.8.0 → 1.8.1).
- `CFBundleVersion`: soma 1 a cada mudança de versão. O Sparkle compara este número, e quem está com o mesmo build não recebe a atualização.

A tarefa termina quando o app em `dist/` mostra a versão nova e a resposta ao usuário a informa. Mudanças só no `README.md`, na landing page ou em instruções para agentes mantêm a versão.

# Distribuição do Meridian

Ao mudar links de download, nome do arquivo distribuído, requisitos do macOS, fluxo de instalação ou atualização, visualizador padrão ou outra informação pública do app, confira o `README.md` e a landing page em `docs/index.html` na mesma tarefa.

- Verifique os links em todos os botões e instruções afetados. Compare o URL e o nome do arquivo com o destino da publicação e confirme que o arquivo é servido quando a distribuição estiver no ar.
- Confira caminhos, comandos e nomes de menus contra o app e os scripts atuais. Revise também os formatos compatíveis, os requisitos e as instruções de versões anteriores quando a mudança afetar essas informações.
