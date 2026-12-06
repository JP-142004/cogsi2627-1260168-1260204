# CA6 – Parte 2: Alertas, Alertmanager e Grafana

Continuação da [Parte 1](../Part1/README.md). Branch: `ca6-part2` · Tag: `ca6-part2` · [Issue #26](https://github.com/JP-142004/cogsi2627-1260168-1260204/issues/26).

## 1. Análise e desenho

A Parte 1 recolhe métricas; esta extensão acrescenta cálculo reutilizável, deteção automática, gestão de alertas e investigação visual. As quatro VMs e a instrumentação Micrometer são reutilizadas. Prometheus, Alertmanager e Grafana executam na VM `monitoring` (`192.168.56.40`), separada da Bookstore. A VM passa de 1 para 2 GB de RAM quando se ativa a Parte 2. A indisponibilidade desta VM continua a ser um ponto único de falha; alta disponibilidade está fora do âmbito do laboratório.

| Requisito | Implementação |
|---|---|
| Recording rule de agregação | `service:up:ratio` |
| Recording rule baseada em rate | `instance:http_requests:rate5m` e CPU |
| Indisponibilidade, recursos, aplicação | Três regras em `monitoring/prometheus/rules.yml` |
| Severidade, annotations e for | Todas as regras têm estes campos |
| Encaminhamento e agrupamento | Alertmanager com receivers critical e warning |
| Dashboard e variáveis | JSON provisionado, filtros env/job/instance |
| Dois cenários e recuperação | `scripts/experiments.ps1` e evidências JSON |
| Alternativa | [Análise e implementação Zabbix](Alternative/README.md) |

A ativação é opt-in no Vagrantfile da Parte 1, evitando criar uma segunda VM para cada IP. As configurações específicas ficam em `Part2`; a aplicação não foi copiada nem alterada.

## 2. Instalação reproduzível

Pré-requisitos: VirtualBox, Vagrant, box `ubuntu/jammy64` versão `20241002.0.0`, aproximadamente 5,5 GB de RAM para as VMs além da memória do host, rede para descarregar dependências e portas 8081, 9090, 9093 e 3000 disponíveis.

A partir da raiz do repositório, em PowerShell:

```powershell
$env:CA6_PART2 = '1'
cd CA6/Part1
vagrant validate
vagrant up
```

Se as VMs da Parte 1 já existirem, aplicar a memória, portas e provisioning:

```powershell
$env:CA6_PART2 = '1'
vagrant reload monitoring --provision
```

Manter `CA6_PART2=1` em cada nova sessão em que se faça provisioning da Parte 2. Sem esta variável, o provisioner da Parte 1 volta a ligar a configuração base do Prometheus, sem regras nem Alertmanager. Não executar simultaneamente uma segunda topologia CA6 com os mesmos IPs.

| Serviço | URL no host | Versão fixada |
|---|---|---|
| Bookstore | http://localhost:8081/books | Parte 1 |
| Prometheus | http://localhost:9090 | 2.53.2 |
| Alertmanager | http://localhost:9093 | 0.28.1 |
| Grafana | http://localhost:3000 | 11.6.0 |

O Grafana usa inicialmente `admin` / `admin` e solicita alteração da palavra-passe. Nenhuma credencial pessoal fica versionada. Estas versões são fixadas para reprodução do laboratório, sem pretensão de serem as mais recentes. O provisioner verifica o checksum oficial do Alertmanager e valida as configurações antes de reiniciar os serviços.

Depois de alterar apenas a configuração da Parte 2:

```powershell
vagrant provision monitoring --provision-with observability
vagrant ssh monitoring -c "bash /vagrant/CA6/Part2/scripts/validate.sh"
```

As definições dos serviços são systemd. A pré-instalação automática de plugins externos do Grafana é desativada, mantendo o laboratório independente de atualizações do Loki Drilldown. O dashboard e a fonte de dados são instalados automaticamente; não é necessário importá-los à mão. A fonte de dados usa `localhost:9090` **dentro da VM**, não o localhost do navegador.

## 3. Recording rules

As regras executam a cada 15 segundos, depois do scrape global. Os nomes indicam o nível de agregação e a operação aplicada.

| Métrica gravada | Expressão / finalidade | Consumidor |
|---|---|---|
| `service:up:ratio` | `avg by (env, job) (up)`; fração de targets UP por serviço | Dashboard |
| `instance:node_cpu_utilization:ratio` | `1 - avg by (env, job, instance, role) (rate(node_cpu_seconds_total{mode="idle"}[1m]))` | Alerta CPU e dashboard |
| `instance:http_requests:rate5m` | Soma da taxa dos counters HTTP por env/job/instance | Dashboard e condição de volume mínimo |
| `instance:http_errors:ratio5m` | Taxa de 5xx dividida pela taxa total | Alerta de erros e dashboard |

O `rate` é calculado antes da soma para tratar corretamente resets dos counters. Os pedidos ao Actuator são excluídos do tráfego de utilizadores. Quando ainda não existem séries 5xx, o numerador usa zero com as mesmas labels da taxa total. O denominador é limitado por `clamp_min`; o alerta também exige tráfego mínimo. Não há tentativa de transformar a ausência de um target em disponibilidade: essa condição é medida por `up`.

## 4. Alertas

| Alerta | Condição | for | Severidade | Investigação |
|---|---|---|---|---|
| `ServiceUnavailable` | `up == 0` | 1 minuto | critical | Serviço systemd, rede, logs e Node Exporter da mesma VM |
| `HighCPUUsage` | CPU média acima de 80% | 2 minutos | warning | Processos, throughput e latência |
| `BookstoreHighErrorRate` | Mais de 5% de 5xx e mais de 0,1 pedidos/s | 2 minutos | warning | Logs da Bookstore e ligação H2 |

O tempo `for` evita disparar por um scrape isolado ou um pico curto de arranque. O alerta HTTP usa uma janela de 5 minutos e não classifica 4xx como falhas do servidor. Os limites são valores iniciais do laboratório; devem ser revistos com a carga real e objetivos de serviço. `up` mede a disponibilidade do endpoint de métricas, não garante que todas as operações de negócio funcionam.

`tests/rules.test.yml` testa normalidade, pending, firing e recuperação, cálculo de throughput e ausência de falsos positivos quando não há erros, tráfego ou volume suficiente. Os testes usam séries sintéticas, complementadas pelas experiências reais descritas abaixo.

## 5. Alertmanager

O Prometheus envia os alertas para `localhost:9093`. O agrupamento é por `alertname`, `env` e `job`: instâncias do mesmo serviço podem pertencer ao mesmo grupo, mas ambientes e tipos de falha diferentes permanecem separados.

| Política | Espera inicial | Intervalo do grupo | Repetição |
|---|---|---|---|
| critical | 10 s | 30 s | 5 min |
| warning | 30 s | 1 min | 30 min |

As rotas fazem match na label `severity`. Os receivers são deliberadamente locais, sem integração de e-mail/Slack; a entrega externa é opcional no enunciado. A API e UI mostram os alertas, os grupos e o receiver escolhido. Não se afirma que houve envio de notificações externas. A resolução pode levar alguns segundos a desaparecer do Alertmanager depois de desaparecer do Prometheus.

```powershell
Invoke-RestMethod http://localhost:9093/api/v2/alerts/groups | ConvertTo-Json -Depth 20
```

## 6. Dashboard operacional

Abrir Grafana → Dashboards → CA6 → **CA6 · Operação da Bookstore**. O UID `ca6-bookstore` mantém estável o URL `/d/ca6-bookstore`.

A ordem visual é disponibilidade → recursos → tráfego/erros/latência → negócio → alertas. As séries temporais permitem correlacionar os momentos de falha e recuperação. CPU e memória usam percentagens, throughput usa pedidos/s, latência usa segundos e heap usa bytes. Os títulos e descrições explicam o significado e as limitações das métricas.

As variáveis são encadeadas: `env` filtra ambientes, `job` filtra serviços nesse ambiente e `instance` filtra instâncias desses serviços. Todas aceitam seleção múltipla e All. A agregação por serviço não depende da seleção de instância, conforme descrito no painel; os restantes painéis aplicam os três filtros. Selecionar um job sem determinada métrica mostra ausência de dados nesse painel, em vez de inventar um zero.

Investigação sugerida: selecionar `dev` e All, localizar o serviço com falha, escolher `bookstore` e a instância da app, depois mudar para `node` e a instância `.10:9100` para verificar se a VM também falhou. Repor All permite correlacionar app e infraestrutura na mesma janela temporal.

## 7. Validação e experiências controladas

A partir da raiz:

```powershell
./CA6/Part2/scripts/experiments.ps1
```

O script exige 6 targets UP e nenhum alerta ativo. Guarda snapshots com timestamps UTC em `evidence/<data-hora>/`. Cada snapshot contém targets, regras, alertas Prometheus, alertas/grupos Alertmanager, CPU e disponibilidade. Em caso de falha, os blocos `finally` repõem os serviços. A Bookstore tem também um timer de recuperação de 6 minutos dentro da VM, e a carga de CPU termina automaticamente no mesmo prazo.

1. **Normal:** todos os targets UP e alertas inativos.
2. **Bookstore parada:** `systemctl stop bookstore`. Esperar `ServiceUnavailable` firing e receção pelo Alertmanager. O Node Exporter da app deve continuar UP.
3. **Investigação:** no Grafana, observar a queda de disponibilidade da Bookstore e comparar com a VM; as métricas da aplicação deixam de ter novas amostras. Verificar o grupo critical no Alertmanager.
4. **Recuperação:** `systemctl start bookstore`; esperar o arranque Spring Boot e a resolução nos dois sistemas.
5. **CPU:** `stress-ng` na VM monitoring, utilizando todos os cores durante no máximo 6 minutos. A média de 1 minuto sobe acima de 80%; após 2 minutos de condição contínua, surge o warning.
6. **Recuperação CPU:** parar a unidade transitória; esperar a janela de taxa estabilizar e confirmar ausência do alerta.

As instruções acima são o procedimento reproduzível. Os resultados efetivamente obtidos são registados na secção seguinte; não devem ser confundidos com resultados esperados.

### Resultados desta execução

Execução real de 29/11/2026, com as quatro VMs criadas de raiz nesta máquina. `vagrant up` terminou com sucesso; os seis targets ficaram UP. [Validação](evidence/validation.txt): configuração Prometheus válida, 7 regras, testes unitários SUCCESS e rotas critical/warning confirmadas.

O provisioning final foi repetido com sucesso, sem reinstalar versões já presentes. A [verificação final](evidence/final-health.json) confirmou os seis targets UP, nenhum alerta ativo e a base de dados do Grafana saudável. A geração de tráfego de leitura terminou com 422 pedidos GET concluídos.

Os horários são UTC e correspondem ao início de cada snapshot. As chamadas às APIs dentro do mesmo snapshot são sequenciais, pelo que podem diferir alguns segundos.

| Evidência | Hora UTC | Bookstore UP | CPU monitoring | Alerta Prometheus | Receiver Alertmanager |
|---|---|---|---|---|---|
| [01-normal](evidence/20261129-163519/01-normal.json) | 16:35:23 | 1 | 58.1% | Nenhum | Nenhum |
| [02-bookstore-firing](evidence/20261129-163519/02-bookstore-firing.json) | 16:37:06 | 0 | 8.0% | ServiceUnavailable firing | critical |
| [03-bookstore-resolved](evidence/20261129-163519/03-bookstore-resolved.json) | 16:38:37 | 1 | 9.4% | Nenhum | Nenhum |
| [04-cpu-firing](evidence/20261129-163519/04-cpu-firing.json) | 16:42:03 | 1 | 100.0% | HighCPUUsage firing | warning |
| [05-cpu-resolved](evidence/20261129-163519/05-cpu-resolved.json) | 16:43:40 | 1 | 31.7% | Nenhum | Nenhum |

Na falha da Bookstore, os quatro Node Exporters continuaram UP: a evidência isola o problema na aplicação. Após reiniciar a Bookstore, o endpoint voltou a responder e o grupo critical desapareceu. Na experiência de recursos, a CPU atingiu 100%, o warning foi encaminhado e desapareceu depois de parar a carga e estabilizar a janela de cálculo.

O limiar de 80% e o `for: 2m` permitiram ignorar o pico de instalação/arranque e detetar a carga sustentada. A verificação da regra HTTP foi sintética; não foi provocada uma falha 5xx real nesta execução. Os dois cenários reais exigidos foram indisponibilidade e CPU.

![Dashboard com histórico das experiências](evidence/grafana-overview.png)

![Investigação filtrada à Bookstore](evidence/grafana-bookstore.png)

A [verificação do navegador](evidence/dashboard-validation.txt) terminou sem erros JavaScript e confirmou o filtro `dev / bookstore / 192.168.56.10:8080`. Os gráficos mostram a indisponibilidade e os estados pending/firing, permitindo correlacionar a falha com os recursos e a recuperação. O painel de livros passou de 2 para 4 porque o `DataInitializer` da Parte 1 insere dois livros em cada arranque; não foi criada carga POST durante esta experiência. Isto também explica por que o counter de adições pelo serviço pode manter-se a zero enquanto a gauge aumenta.


## 8. Alternativa

A [alternativa Zabbix](Alternative/README.md) compara monitorização, alertas e dashboards e inclui uma demonstração instalada e validada: quatro hosts, 19 itens com dados, nove triggers e um dashboard configurados por API. As limitações da demonstração são explicitadas separadamente dos requisitos da solução principal.

## 9. Referências

- [Recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/)
- [Testes de regras](https://prometheus.io/docs/prometheus/latest/configuration/unit_testing_rules/)
- [Encaminhamento Alertmanager](https://prometheus.io/docs/alerting/latest/configuration/)
- [Provisioning Grafana](https://grafana.com/docs/grafana/latest/administration/provisioning/)

A autoavaliação individual está preenchida no [README geral do CA6](../README.md): 50% para Luiz Afonso e 50% para João Paulo. A branch e a tag `ca6-part2` identificam a entrega validada no GitHub. A integração na `main` é acompanhada no [Pull Request #27](https://github.com/JP-142004/cogsi2627-1260168-1260204/pull/27).


## 10. Roteiro de apresentação

1. Explicar a topologia das quatro VMs e a separação da aplicação e da monitorização.
2. Mostrar os seis targets UP no Prometheus e as labels `env`, `job`, `instance`, `role` e `tier`.
3. Mostrar `service:up:ratio` e `instance:http_requests:rate5m`: explicar agregação, cálculo de taxas antes da soma e reutilização das métricas.
4. Mostrar os três alertas, justificando severidade, limiar e duração `for`. Distinguir pending de firing.
5. Explicar as rotas critical/warning do Alertmanager e mostrar nas evidências o receiver escolhido; não houve envio de e-mail/Slack.
6. No Grafana, começar por All e filtrar `dev / bookstore / 192.168.56.10:8080`. Comparar depois com o Node Exporter da mesma VM.
7. Percorrer os cinco snapshots das experiências: normal → Bookstore indisponível → recuperação → CPU elevada → recuperação. As capturas e timestamps permitem demonstrar o percurso sem repetir a falha ao vivo.
8. Mostrar os quatro hosts e o dashboard Zabbix, explicar a recolha direta dos exporters e distinguir a cobertura demonstrada das limitações documentadas.

Para uma demonstração ao vivo, seguir a secção de instalação antes da apresentação. O script de experiências provoca falhas reais e deve ser executado apenas no ambiente de laboratório preparado para esse efeito. As evidências versionadas correspondem à execução de 29/11/2026.
