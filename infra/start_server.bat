@echo off
REM Sobe o servidor MCP ClientesMcp via stdio (Windows).
REM Use este arquivo como "command" no Claude Desktop (veja infra\claude_desktop_config.example.json).
REM IMPORTANTE: nada deste script pode escrever no stdout; mensagens vao para o stderr (>&2).
setlocal
set "INFRA=%~dp0"
set "ROOT=%~dp0.."

REM Carrega infra\.env, se existir (linhas NOME=valor; # comenta).
if exist "%INFRA%.env" (
  for /f "usebackq eol=# tokens=1,* delims==" %%A in ("%INFRA%.env") do set "%%A=%%B"
)

set "REL=%ROOT%\_build\prod\rel\clientes_mcp\bin\clientes_mcp.bat"
if exist "%REL%" (
  call "%REL%" eval "ClientesMcp.Stdio.run()"
  exit /b %ERRORLEVEL%
)

REM Sem release: usa o Mix (rode "mix compile" antes).
echo [start_server] release nao encontrada, usando mix run 1>&2
cd /d "%ROOT%"
call mix clientes_mcp.server --no-compile --no-deps-check
exit /b %ERRORLEVEL%
