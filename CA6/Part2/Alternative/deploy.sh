#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y docker.io docker-compose
systemctl enable --now docker
install -d -m 0700 /opt/ca6-zabbix
if [ ! -f /opt/ca6-zabbix/database.env ]; then
  umask 077
  printf 'ZABBIX_DB_PASSWORD=%s\n' "$(openssl rand -hex 24)" > /opt/ca6-zabbix/database.env
fi
cd /vagrant/CA6/Part2/Alternative
docker-compose -p ca6-zabbix --env-file /opt/ca6-zabbix/database.env -f compose.yml up -d
for attempt in $(seq 1 90); do
  if curl -fsS http://localhost:8082/ >/dev/null; then break; fi
  sleep 5
done
curl -fsS http://localhost:8082/ >/dev/null
# Credenciais iniciais do laboratório; nenhuma password pessoal é utilizada.
for attempt in $(seq 1 30); do
  if ZABBIX_PASSWORD=zabbix python3 configure.py; then exit 0; fi
  sleep 5
done
exit 1
