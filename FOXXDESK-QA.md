# FoxxDesk macOS QA

Adaptação independente do github-mac-remote enviado. Copie os dois arquivos para a raiz do repositório FoxxDesk (preferencialmente privado). Não é necessário executar os workflows antigos de WARP, sessões estendidas ou RustDesk.

1. Em Settings > Secrets and variables > Actions, crie FOXXDESK_TEST_PASSWORD com senha aleatória de pelo menos 16 caracteres.
2. Publique um DMG da arquitetura do runner, com configuração de servidor próprio embutida. Calcule o SHA-256 (`shasum -a 256 arquivo.dmg` ou `Get-FileHash arquivo.dmg -Algorithm SHA256`).
3. Em Actions > FoxxDesk macOS QA > Run workflow, escolha runner, URL HTTPS acessível sem credenciais, SHA-256 e duração.
4. Consulte o ID no log Install and launch FoxxDesk e use a senha do secret no cliente Windows. Confirme registro no servidor e conectividade.

Limitações: labels dependem da disponibilidade do GitHub. Flags --get-id e --password e resposta Done são hipóteses de compatibilidade com RustDesk, não verificadas no FoxxDesk. Não altera TCC/SIP, não desativa Gatekeeper e não concede permissões de captura de tela/acessibilidade. Sem uma sessão gráfica autorizada, a conexão completa pode não funcionar; nesse caso use um Mac de teste com permissões concedidas ou runner próprio. Não há VNC, configuração alternativa de servidor ou criação de administrador nesta versão. A senha deve ser trocada entre testes; não use credenciais de produção. O ID fica no log, portanto prefira repositório privado. A sessão termina com o job. Use apenas para homologação do software.

## Duração
Opções: 15, 30, 60, 120, 180, 240, 300 ou 350 minutos. O job tem limite de 360 minutos incluindo instalação; se a preparação exceder 10 minutos, a sessão máxima poderá ser interrompida antes dos 350 minutos.
