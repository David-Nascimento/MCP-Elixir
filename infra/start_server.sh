#!/usr/bin/env bash
# Sobe o servidor MCP ClientesMcp via stdio (Linux/macOS).
# IMPORTANTE: nada deste script pode escrever no stdout; mensagens vão para o stderr.
set -euo pipefail

INFRA="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$INFRA")"

# Carrega infra/.env, se existir (linhas NOME=valor; # comenta).
# Lê linha a linha em vez de usar "source": assim valores com espaços
# (ex.: CLIENTES_MCP_CONTROLADOR=Empresa Exemplo) funcionam e nenhum
# conteúdo do arquivo é executado como comando.
if [[ -f "$INFRA/.env" ]]; then
  while IFS= read -r linha || [[ -n "$linha" ]]; do
    linha="${linha%$'\r'}"
    [[ -z "$linha" || "$linha" == \#* || "$linha" != *=* ]] && continue
    nome="${linha%%=*}"
    [[ "$nome" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    export "$nome=${linha#*=}"
  done < "$INFRA/.env"
fi

REL="$ROOT/_build/prod/rel/clientes_mcp/bin/clientes_mcp"
if [[ -x "$REL" ]]; then
  exec "$REL" eval "ClientesMcp.Stdio.run()"
fi

# Sem release: usa o Mix (rode "mix compile" antes).
echo "[start_server] release não encontrada, usando mix run" >&2
cd "$ROOT"
exec mix clientes_mcp.server --no-compile --no-deps-check
