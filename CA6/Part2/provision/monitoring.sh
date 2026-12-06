#!/bin/bash
set -euo pipefail
ROOT=/vagrant/CA6/Part2
AM_VERSION=0.28.1
GRAFANA_VERSION=11.6.0
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y curl ca-certificates adduser libfontconfig1 musl stress-ng
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
if ! /usr/local/bin/alertmanager --version 2>&1 | grep -q "version $AM_VERSION"; then
  curl -fLsS -o am.tar.gz "https://github.com/prometheus/alertmanager/releases/download/v${AM_VERSION}/alertmanager-${AM_VERSION}.linux-amd64.tar.gz"
  curl -fLsS -o sums "https://github.com/prometheus/alertmanager/releases/download/v${AM_VERSION}/sha256sums.txt"
  expected=$(awk "/ alertmanager-${AM_VERSION}.linux-amd64.tar.gz\$/ {print \$1}" sums)
  test -n "$expected"
  echo "$expected  am.tar.gz" | sha256sum -c -
  tar xzf am.tar.gz
  install -m 0755 alertmanager-*/alertmanager alertmanager-*/amtool /usr/local/bin/
fi
id alertmanager >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin alertmanager
install -d /etc/alertmanager /var/lib/alertmanager
chown alertmanager:alertmanager /var/lib/alertmanager
ln -sfn "$ROOT/monitoring/alertmanager/alertmanager.yml" /etc/alertmanager/alertmanager.yml
amtool check-config /etc/alertmanager/alertmanager.yml
cat > /etc/systemd/system/alertmanager.service <<'UNIT'
[Unit]
Description=CA6 Alertmanager
After=network-online.target vagrant.mount
Wants=network-online.target
[Service]
User=alertmanager
ExecStart=/usr/local/bin/alertmanager --config.file=/etc/alertmanager/alertmanager.yml --storage.path=/var/lib/alertmanager --cluster.listen-address=
Restart=on-failure
[Install]
WantedBy=multi-user.target
UNIT
if ! dpkg-query -W -f='${Version}' grafana 2>/dev/null | grep -qx "$GRAFANA_VERSION"; then
  curl -fLsS -o grafana.deb "https://dl.grafana.com/oss/release/grafana_${GRAFANA_VERSION}_amd64.deb"
  apt-get install -y ./grafana.deb
fi
install -d /etc/grafana/provisioning/datasources /etc/grafana/provisioning/dashboards
install -m 0644 "$ROOT/monitoring/grafana/provisioning/datasources/prometheus.yml" /etc/grafana/provisioning/datasources/ca6.yml
install -m 0644 "$ROOT/monitoring/grafana/provisioning/dashboards/ca6.yml" /etc/grafana/provisioning/dashboards/ca6.yml
# O laboratório usa apenas Prometheus; impedir downloads automáticos de plugins
# evita dependências não fixadas (incluindo Loki Drilldown incompatível).
install -d /etc/systemd/system/grafana-server.service.d
cat > /etc/systemd/system/grafana-server.service.d/ca6.conf <<'UNIT'
[Service]
Environment=GF_PLUGINS_PREINSTALL_DISABLED=true
Environment=GF_PLUGINS_DISABLE_PLUGINS=grafana-lokiexplore-app
UNIT
ln -sfn "$ROOT/monitoring/prometheus/prometheus.yml" /etc/prometheus/prometheus.yml
promtool check config /etc/prometheus/prometheus.yml
promtool check rules "$ROOT/monitoring/prometheus/rules.yml"
systemctl daemon-reload
systemctl enable alertmanager grafana-server
systemctl restart alertmanager grafana-server prometheus
for port in 9090 9093; do
  for attempt in $(seq 1 30); do
    curl -fsS "http://localhost:$port/-/ready" && break
    sleep 2
  done
  curl -fsS "http://localhost:$port/-/ready"
done
