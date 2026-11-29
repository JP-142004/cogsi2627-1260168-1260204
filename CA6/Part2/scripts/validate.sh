#!/bin/bash
set -euo pipefail
cd /vagrant/CA6/Part2/tests
promtool check config ../monitoring/prometheus/prometheus.yml
promtool test rules rules.test.yml
amtool check-config ../monitoring/alertmanager/alertmanager.yml
amtool config routes test --config.file=../monitoring/alertmanager/alertmanager.yml --verify.receivers=critical severity=critical
amtool config routes test --config.file=../monitoring/alertmanager/alertmanager.yml --verify.receivers=warning severity=warning
python3 -m json.tool ../monitoring/grafana/dashboards/bookstore.json >/dev/null
