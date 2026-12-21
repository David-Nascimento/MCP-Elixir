@echo off
REM Validacao completa do ClientesMcp no Windows.
REM Uso: scripts\validar_windows.bat   (ou duplo clique)
REM Resultado: validacao_windows.log na raiz do projeto.
setlocal
cd /d "%~dp0.."
set "LOG=%CD%\validacao_windows.log"
set "VAL=%TEMP%\clientes_mcp_validacao"
echo Validando o ClientesMcp... (veja validacao_windows.log)
echo === Validacao ClientesMcp no Windows === > "%LOG%"
echo %DATE% %TIME% >> "%LOG%"

echo. >> "%LOG%" & echo ### versoes >> "%LOG%"
call elixir --version >> "%LOG%" 2>&1
echo [saida: %ERRORLEVEL%] >> "%LOG%"

echo. >> "%LOG%" & echo ### mix deps.update mint hpax >> "%LOG%"
call mix deps.update mint hpax >> "%LOG%" 2>&1
echo [saida: %ERRORLEVEL%] >> "%LOG%"

echo. >> "%LOG%" & echo ### mix deps.get >> "%LOG%"
call mix deps.get >> "%LOG%" 2>&1
echo [saida: %ERRORLEVEL%] >> "%LOG%"

echo. >> "%LOG%" & echo ### mix hex.audit >> "%LOG%"
call mix hex.audit >> "%LOG%" 2>&1
echo [saida: %ERRORLEVEL%] >> "%LOG%"

echo. >> "%LOG%" & echo ### mix compile --warnings-as-errors >> "%LOG%"
call mix compile --force --warnings-as-errors >> "%LOG%" 2>&1
echo [saida: %ERRORLEVEL%] >> "%LOG%"

echo. >> "%LOG%" & echo ### mix format --check-formatted >> "%LOG%"
call mix format --check-formatted >> "%LOG%" 2>&1
echo [saida: %ERRORLEVEL%] >> "%LOG%"

echo. >> "%LOG%" & echo ### mix test >> "%LOG%"
call mix test >> "%LOG%" 2>&1
echo [saida: %ERRORLEVEL%] >> "%LOG%"

echo. >> "%LOG%" & echo ### teste ponta a ponta >> "%LOG%"
call mix run scripts/test_mcp_client.exs >> "%LOG%" 2>&1
echo [saida: %ERRORLEVEL%] >> "%LOG%"

echo. >> "%LOG%" & echo ### mix release (prod) >> "%LOG%"
set "MIX_ENV=prod"
call mix release --overwrite >> "%LOG%" 2>&1
echo [saida: %ERRORLEVEL%] >> "%LOG%"
set "MIX_ENV="

echo. >> "%LOG%" & echo ### infra\start_server.bat via stdio (pasta temporaria) >> "%LOG%"
if exist "%VAL%" rmdir /s /q "%VAL%"
set "CLIENTES_MCP_DATA_DIR=%VAL%"
set "CLIENTES_MCP_LOG_LEVEL=warning"
> "%TEMP%\clientes_mcp_req.jsonl" echo {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"validacao","version":"1"}}}
>> "%TEMP%\clientes_mcp_req.jsonl" echo {"jsonrpc":"2.0","method":"notifications/initialized"}
>> "%TEMP%\clientes_mcp_req.jsonl" echo {"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
>> "%TEMP%\clientes_mcp_req.jsonl" echo {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_clients","arguments":{}}}
>> "%TEMP%\clientes_mcp_req.jsonl" echo {"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"export_client_data","arguments":{"id":1}}}
(type "%TEMP%\clientes_mcp_req.jsonl" & ping -n 8 127.0.0.1 >nul) | call infra\start_server.bat > "%CD%\validacao_stdout.txt" 2> "%CD%\validacao_stderr.txt"
echo [saida: %ERRORLEVEL%] >> "%LOG%"
echo --- arquivos na pasta de dados: >> "%LOG%"
dir /b /s "%VAL%" >> "%LOG%" 2>&1
echo --- auditoria: >> "%LOG%"
type "%VAL%\auditoria.jsonl" >> "%LOG%" 2>&1

echo. >> "%LOG%" & echo ### MCP Inspector oficial - cliente Node, como o Claude Desktop >> "%LOG%"
where npx >nul 2>&1
if errorlevel 1 goto sem_npx
call npx -y @modelcontextprotocol/inspector --cli -e CLIENTES_MCP_DATA_DIR=%VAL% cmd.exe /c mix clientes_mcp.server --no-compile --no-deps-check --method tools/call --tool-name list_clients >> "%LOG%" 2>&1
echo [saida: %ERRORLEVEL%] >> "%LOG%"
goto depois_npx
:sem_npx
echo npx nao encontrado: teste do Inspector pulado >> "%LOG%"
:depois_npx

echo. >> "%LOG%" & echo ### processos erl.exe que sobraram (deve ser nenhum) >> "%LOG%"
ping -n 3 127.0.0.1 >nul
tasklist /FI "IMAGENAME eq erl.exe" >> "%LOG%" 2>&1

if exist "%VAL%" rmdir /s /q "%VAL%"
del "%TEMP%\clientes_mcp_req.jsonl" 2>nul
echo. >> "%LOG%" & echo === FIM === >> "%LOG%"
echo Pronto. Resultado em validacao_windows.log
endlocal
