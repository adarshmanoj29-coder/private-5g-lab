#!/usr/bin/env bash
# stop-lab.sh: tear down the UE namespace and stop the core to free RAM
sudo pkill -f nr-ue  2>/dev/null || true
sudo pkill -f nr-gnb 2>/dev/null || true
sudo ip netns del ue1 2>/dev/null || true
sudo ip link del veth-host 2>/dev/null || true
sudo systemctl stop 'open5gs-*d.service'
sudo docker stop mongo >/dev/null
echo "Lab stopped. Run ./start-lab.sh to bring it back."
