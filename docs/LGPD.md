# LGPD no ClientesMcp

Este documento mapeia o que a Lei Geral de Proteção de Dados (Lei 13.709/2018)
pede e **onde isso está no projeto**. Ele também deixa claro o que **não é
papel do software**: conformidade com a LGPD depende de processos e pessoas,
não só de código.

> Este material é técnico e de estudo, não é parecer jurídico. Para tratar
> dados reais de clientes, valide com o jurídico ou o encarregado (DPO).

## Como os dados fluem

```
Titular ──(cadastro com consentimento)──► Servidor ClientesMcp (seu computador)
                                              │  clientes.json  (dados completos)
                                              │  auditoria.jsonl (sem dados pessoais)
                                              │  exportacoes/   (só quando pedido)
                                              ▼
                         stdio (local) ──► Cliente MCP (Claude Desktop)
                                              │  recebe só a VISÃO PÚBLICA:
                                              │  e-mail e CPF mascarados
                                              ▼
                                      Modelo de IA (nuvem)
```

O ponto central: **tudo o que uma tool devolve vai para o modelo de IA**. Por
isso nenhum dado identificador sai completo do servidor.

## O que o código cobre

| LGPD | O que pede | Onde está |
|---|---|---|
| Art. 6º, I (finalidade) | Tratar para propósito declarado | `Clientes.finalidade/0`, gravada em cada cadastro e no aviso de privacidade |
| Art. 6º, III (necessidade) | Só o mínimo necessário | `Privacidade.publico/1`: e-mail mascarado **sem domínio** (`jo***@***`) e CPF mascarado (`***.982.247-**`) em toda resposta; busca só por nome; CPF opcional |
| Art. 6º, IV e V (livre acesso, qualidade) | Titular consulta e corrige | `export_client_data`, `update_client` |
| Art. 6º, VI (transparência) | Informação clara | Resource `privacidade://aviso` |
| Art. 6º, VII (segurança) e Art. 46 | Medidas técnicas de proteção | Sanitização das entradas, limites de tamanho e quantidade, dados só locais, gravação atômica, logs sem dados pessoais |
| Art. 6º, X e Art. 37 (responsabilização, registro) | Registro das operações | `Auditoria`: `auditoria.jsonl` com data, operação, id e resultado, **sem dados pessoais** |
| Art. 7º, I e Art. 8º (consentimento) | Consentimento livre, informado, inequívoco | `add_client` exige `consentimento: true`; base legal, finalidade e data ficam registradas |
| Art. 18, II e V (acesso, portabilidade) | Entregar os dados ao titular em formato estruturado | `export_client_data`: JSON local completo; a IA recebe só o caminho |
| Art. 18, III (correção) | Corrigir dados | `update_client` |
| Art. 18, IV (anonimização) | Anonimizar dados desnecessários | `anonymize_client` (irreversível, exige `confirmar: true`) |
| Art. 18, VI e IX (eliminação, revogação) | Eliminar dados / revogar consentimento | `delete_client` (irreversível, exige `confirmar: true`) |
| Art. 12 | Dado anonimizado não é dado pessoal | Registro anonimizado guarda só id e datas |

Detalhes de implementação que reforçam a proteção:

- **O domínio do e-mail também é escondido.** A LGPD não define um formato de
  máscara, mas o domínio pode identificar a pessoa (o de uma empresa pequena,
  por exemplo) e a IA não precisa dele.
- **A busca não olha o e-mail.** Como o resultado vai para a IA, buscar por
  e-mail permitiria descobrir domínios e endereços por tentativa ("gmail",
  "empresa"...), mesmo com a resposta mascarada.
- **CPF no padrão de mascaramento usado pelo governo** (`***.982.247-**`),
  mostrando só os dígitos do meio. Se o seu caso exigir, troque por `***` em
  `Privacidade.mascarar_cpf/1`.
- **Mensagens de erro não repetem e-mail completo** (elas também vão para a IA).
- **Ids nunca são reaproveitados**: o contador é persistido, então a trilha de
  auditoria não confunde um titular eliminado com um novo.
- **Arquivo de dados corrompido impede a subida**, em vez de recomeçar vazio e
  sobrescrever dados.
- **Logs** vão para o stderr e o projeto não loga conteúdo de clientes. Em
  produção use `CLIENTES_MCP_LOG_LEVEL=warning` ou acima.

## O que depende de você ou da organização (não é código)

| Item | LGPD | O que fazer |
|---|---|---|
| Controlador e encarregado (DPO) | Art. 41 | Definir quem responde pelos dados e o canal do titular; preencher `CLIENTES_MCP_CONTROLADOR` |
| Base legal correta | Art. 7º | Confirmar se consentimento é mesmo a base adequada para o seu caso |
| Coleta do consentimento | Art. 8º | O consentimento deve ser obtido do titular **antes** do cadastro, e você deve conseguir prová-lo |
| Relatório de impacto (RIPD) | Art. 38 | Avaliar riscos, sobretudo pelo envio de dados (mesmo mascarados) a um serviço de IA |
| Operador e transferência internacional | Arts. 33 a 39 | O provedor do modelo de IA pode processar dados fora do Brasil: verificar contrato, política de privacidade e retenção do serviço |
| Criptografia em repouso | Art. 46 | Guardar a pasta de dados em disco criptografado (BitLocker, FileVault, LUKS) |
| Backup e retenção | Art. 15 e 16 | Definir prazo de guarda e eliminar o que não for mais necessário |
| Resposta a incidentes | Art. 48 | Ter um plano para comunicar a ANPD e os titulares em caso de vazamento |
| Entrega da exportação | Art. 18, § 5º | Entregar o arquivo de `exportacoes/` ao titular por canal seguro e apagá-lo depois |
| Aprovação das tools no cliente | — | No Claude Desktop, não marcar "sempre permitir" para tools de escrita |

## Onde ficam os dados

Pasta definida por `CLIENTES_MCP_DATA_DIR` (veja `infra/.env.example`). Padrão:

- Windows: `%LOCALAPPDATA%\clientes_mcp`
- Linux: `~/.local/share/clientes_mcp`
- macOS: `~/Library/Application Support/clientes_mcp`

| Arquivo | Conteúdo | Dados pessoais? |
|---|---|---|
| `clientes.json` | Cadastro completo | Sim |
| `auditoria.jsonl` | Data, operação, id, resultado | Não |
| `exportacoes/*.json` | Dados completos de um titular | Sim (apague após entregar) |
| `massas/*` | Massa de teste gerada pelo DataSeed | Não: dados fictícios |

### Massa de dados (DataSeed)

As tools de massa não tocam no cadastro de clientes: elas pedem ao DataSeed
dados **inventados** para testes. Os CPFs e CNPJs têm dígitos válidos, mas não
pertencem a ninguém, então não são dados pessoais. Duas regras continuam valendo:

- **Não misture** massa fictícia com o cadastro real (`clientes.json`).
- **Não use dados reais como massa**: para testar com algo parecido com
  produção, gere com o DataSeed em vez de copiar clientes de verdade.

## Referências

- Lei 13.709/2018 (LGPD): https://www.planalto.gov.br/ccivil_03/_ato2015-2018/2018/lei/l13709.htm
- ANPD (Autoridade Nacional de Proteção de Dados): https://www.gov.br/anpd
