# Alternativa: Zabbix

## Análise

Zabbix combina recolha, histórico, triggers, gestão de problemas e dashboards num produto. Uma arquitetura completa usaria Zabbix Server + PostgreSQL + frontend, agentes Zabbix nas quatro VMs e HTTP agent para a Bookstore. A demonstração presente reutiliza os endpoints Node Exporter e Micrometer, recolhidos diretamente pelo Zabbix; não consulta o Prometheus nem o Grafana.

| Aspeto | Solução principal | Zabbix |
|---|---|---|
| Recolha | Scrape pull de exporters e Actuator | Agentes ativos/passivos, HTTP agent e outros tipos de item |
| Identidade | Séries com labels env/job/instance | Hosts, grupos, tags e itens |
| Cálculos | PromQL e recording rules | Preprocessing e itens calculados; mudança por segundo para counters |
| Alertas | Regras Prometheus e Alertmanager separado | Triggers, severidades, ações e problemas integrados |
| Dashboards | Grafana com variáveis e PromQL | Widgets, hosts, grupos e templates do próprio Zabbix |
| Como código | YAML e JSON provisionados | API e templates exportados; IDs resolvidos pelo script |
| Dados | TSDB Prometheus | Histórico e trends em PostgreSQL |

Para cobrir todo o CA6, adicionaríamos agregação/descoberta de todas as séries HTTP, cálculo de taxa de 5xx e p95, ações por severidade e um dashboard com seletores de hosts e grupos. O modelo integrado simplifica a operação, mas a tradução de consultas PromQL e filtros de labels exige mais configuração de itens. Grafana oferece consultas ad hoc e comparação entre fontes; no Zabbix, a investigação começa pelos hosts, problemas e histórico dos itens.

## Implementação

`compose.yml` fixa PostgreSQL 16.8 e Zabbix 7.0.10. `configure.py` cria/atualiza quatro hosts num grupo `CA6 / dev`, métricas de memória e CPU0, livros armazenados/adicionados, triggers de ausência de dados e CPU elevada, e um dashboard. A senha da base de dados é gerada na VM e guardada fora do repositório.

Executar depois de validar a solução principal, a partir de `CA6/Part1`:

```powershell
$env:CA6_PART2='1'
vagrant ssh monitoring -c "sudo bash /vagrant/CA6/Part2/Alternative/deploy.sh"
```

Abrir http://192.168.56.40:8082 e entrar com as credenciais iniciais de laboratório `Admin` / `zabbix`. O Docker é instalado **dentro da VM monitoring**, onde a rede permite recolher também as métricas da BD; não é necessário Docker Desktop no host. O Zabbix acrescenta consumo de recursos à VM e não deve ser instalado durante a experiência de CPU da solução principal.

Para repetir apenas a configuração, dentro da VM:

```bash
cd /vagrant/CA6/Part2/Alternative
ZABBIX_PASSWORD=zabbix python3 configure.py
```

Depois de alterar a senha do utilizador, usar a nova senha na variável de ambiente. O script resolve os IDs pela API e atualiza os recursos existentes. A senha da BD não é apresentada no relatório. Os volumes persistem quando os containers são parados.

## Cobertura e limitações

A demonstração cobre recolha independente, taxas de counters, métricas de negócio, triggers warning/high e visualização de valores com acesso ao histórico. A trigger `nodata` deteta que deixaram de chegar métricas; tal como `up`, não prova que todas as operações de negócio funcionam.

Limitações explícitas: CPU representa apenas o core 0; não há p95 HTTP, taxa de 5xx nem agregação de throughput HTTP; não foram configuradas ações de notificação por severidade; os widgets não reproduzem as três variáveis encadeadas do Grafana. O dashboard demonstra o modelo do Zabbix, sem pretender equivalência completa. Estas limitações pertencem à alternativa, não substituem a implementação principal.

### Validação

Deployment executado em 29/11/2026 na VM monitoring. A [evidência da API](../evidence/zabbix-validation.json) confirma 4 hosts, 19 itens com dados (5 recolhas HTTP e 14 itens dependentes), 9 triggers sem erro e o dashboard `CA6 - Zabbix`. As métricas de negócio mostram 4 livros armazenados; os quatro endpoints Node Exporter foram recolhidos diretamente, incluindo a BD.

O script de configuração foi repetido com sucesso, mantendo os mesmos quatro hosts e o total de 19 itens. Foram corrigidos os parâmetros obrigatórios de tratamento de erros no preprocessing e a atualização de itens, que não aceita mudar `hostid`. A [verificação no navegador](../evidence/zabbix-dashboard-validation.txt) não registou erros JavaScript. Os widgets identificam a VM e apresentam memória em MB/GB.

![Dashboard Zabbix com dados reais](../evidence/zabbix-dashboard.png)

Para repetir a validação dentro da VM:

```bash
cd /vagrant/CA6/Part2/Alternative
ZABBIX_PASSWORD=zabbix python3 verify.py
```

A recolha e visualização da alternativa foram demonstradas. Não se repetiram as experiências de falha no Zabbix; a validação de ativação e resolução pertence à solução principal. O Zabbix confirmou a vantagem de um catálogo integrado de hosts e itens, mas a configuração via API exigiu mais detalhe por métrica do que as queries PromQL. O consumo adicional de recursos e as limitações funcionais acima impedem tratar esta demonstração como substituição integral da solução principal.

## Referências

- [Containers oficiais](https://www.zabbix.com/documentation/7.0/en/manual/installation/containers)
- [Recolha direta do formato Prometheus](https://www.zabbix.com/documentation/7.0/en/manual/config/items/itemtypes/http/prometheus)
- [API de itens](https://www.zabbix.com/documentation/7.0/en/manual/api/reference/item/create)
- [API de dashboards](https://www.zabbix.com/documentation/7.0/en/manual/api/reference/dashboard/create)
