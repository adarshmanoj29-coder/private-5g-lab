#!/usr/bin/env bash
# Start Prometheus (port 9091) and Grafana (port 3000) for the Open5GS core.
# Run from the monitoring folder. Uses host networking so both can reach 127.0.0.x.
set -e
cd "$(dirname "$0")"
sudo docker rm -f prometheus grafana node-exporter >/dev/null 2>&1 || true
# node_exporter: kernel interface counters, used for the UPF tunnel interface ogstun
sudo docker run -d --name node-exporter --network host --pid host --restart unless-stopped \
  -v /:/host:ro,rslave prom/node-exporter --path.rootfs=/host
sudo docker run -d --name prometheus --network host --restart unless-stopped \
  -v "$PWD/prometheus.yml:/etc/prometheus/prometheus.yml:ro" \
  prom/prometheus --config.file=/etc/prometheus/prometheus.yml --web.listen-address=:9091
sudo docker run -d --name grafana --network host --restart unless-stopped \
  -v "$PWD/grafana/provisioning:/etc/grafana/provisioning:ro" \
  -v "$PWD/grafana/dashboards:/var/lib/grafana/dashboards:ro" \
  grafana/grafana-oss
echo "Prometheus: http://localhost:9091   Grafana: http://localhost:3000 (admin / admin)"
