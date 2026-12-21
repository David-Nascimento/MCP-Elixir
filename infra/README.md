# infra/

Tudo o que é de **ambiente e execução** do ClientesMcp fica aqui, separado do código.

| Arquivo | Para quê |
|---|---|
| `.env.example` | Modelo das variáveis de ambiente. Copie para `.env` e ajuste. |
| `.env` | Suas variáveis locais. **Não vai para o Git** (está no `.gitignore`). |
| `start_server.bat` | Sobe o servidor no Windows: carrega o `.env`, usa a release se existir, senão o Mix. |
| `start_server.sh` | O mesmo para Linux/macOS. |
| `claude_desktop_config.example.json` | Exemplo de configuração do Claude Desktop apontando para o `start_server.bat`. |

## Variáveis

| Variável | Padrão | O que faz |
|---|---|---|
| `CLIENTES_MCP_LOG_LEVEL` | `info` | Nível de log (`debug`, `info`, `notice`, `warning`, `error`). Valor inválido impede o servidor de subir, com mensagem no stderr. |
| `CLIENTES_MCP_DATA_DIR` | pasta de dados do usuário | Onde ficam `clientes.json`, `auditoria.jsonl` e `exportacoes/`. Use caminho absoluto. |
| `CLIENTES_MCP_DADOS_EXEMPLO` | `true` | Cria 3 clientes fictícios se a pasta estiver vazia. Use `false` para dados reais. |
| `CLIENTES_MCP_CONTROLADOR` | — | Nome do controlador (LGPD), impresso nas exportações. |
| `RELEASE_DISTRIBUTION` | (da release) | `none` desliga a distribuição Erlang, que um servidor stdio não usa. |

Veja também [`docs/LGPD.md`](../docs/LGPD.md) para o que cada variável tem a ver com a LGPD.

As variáveis são lidas em `config/runtime.exs` **na subida** do programa, então
mudar o `.env` não exige recompilar nem gerar outra release.

## Passo a passo (Windows)

```
copy infra\.env.example infra\.env
set MIX_ENV=prod
mix release
infra\start_server.bat
```

O último comando fica esperando mensagens no stdin (é o normal de um servidor
stdio). Feche com Ctrl+C duas vezes.

## Regra de ouro

Os scripts de `infra/` **não escrevem nada no stdout**: o stdout é exclusivo
das mensagens JSON-RPC. Qualquer aviso vai para o stderr (`>&2`).
