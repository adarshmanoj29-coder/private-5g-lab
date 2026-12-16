#!/usr/bin/env bash
# start-lab.sh: bring up the private 5G SA lab after a reboot
# Open5GS core + MongoDB 4.4 (Docker) + UERANSIM UE in its own network namespace
set -e

UE_NS=ue1
HOST_VETH=veth-host
UE_VETH=veth-ue
HOST_IP=10.200.1.1
UE_IP=10.200.1.2
UE_POOL=10.45.0.0/16

echo "[1/5] Starting MongoDB 4.4 container..."
sudo docker start mongo >/dev/null 2>&1 || \
  sudo docker run -d --name mongo --restart unless-stopped -p 27017:27017 -v mongo_data:/data/db mongo:4.4

echo "[2/5] Making sure Open5GS network functions are running..."
sudo systemctl restart 'open5gs-*d.service'
sleep 2
FAILED=$(systemctl list-units 'open5gs-*' --no-legend --state=failed | wc -l)
echo "      failed Open5GS units: $FAILED"

echo "[3/5] Kernel networking (forwarding, rp_filter)..."
sudo sysctl -qw net.ipv4.ip_forward=1
sudo sysctl -qw net.ipv4.conf.all.rp_filter=0
sudo sysctl -qw net.ipv4.conf.default.rp_filter=0

echo "[4/5] NAT and FORWARD rules for the UE pool ($UE_POOL)..."
sudo iptables -t nat -C POSTROUTING -s $UE_POOL ! -o ogstun -j MASQUERADE 2>/dev/null || \
  sudo iptables -t nat -A POSTROUTING -s $UE_POOL ! -o ogstun -j MASQUERADE
sudo iptables -C FORWARD -i ogstun -j ACCEPT 2>/dev/null || sudo iptables -I FORWARD 1 -i ogstun -j ACCEPT
sudo iptables -C FORWARD -o ogstun -j ACCEPT 2>/dev/null || sudo iptables -I FORWARD 1 -o ogstun -j ACCEPT

echo "[5/5] UE network namespace '$UE_NS' with veth link..."
if ! ip netns list | grep -qw $UE_NS; then
  sudo ip netns add $UE_NS
  sudo ip link add $HOST_VETH type veth peer name $UE_VETH
  sudo ip link set $UE_VETH netns $UE_NS
  sudo ip addr add $HOST_IP/24 dev $HOST_VETH
  sudo ip link set $HOST_VETH up
  sudo ip netns exec $UE_NS ip addr add $UE_IP/24 dev $UE_VETH
  sudo ip netns exec $UE_NS ip link set $UE_VETH up
  sudo ip netns exec $UE_NS ip link set lo up
else
  echo "      namespace already exists"
fi

cat <<MSG

Lab is ready. Now open two terminals:

  Terminal 1 (gNB):  cd ~/UERANSIM/build && ./nr-gnb -c ../config/open5gs-gnb.yaml
  Terminal 2 (UE):   cd ~/UERANSIM/build && sudo ip netns exec $UE_NS ./nr-ue -c ../config/open5gs-ue-ns.yaml

Then test the data path:

  sudo ip netns exec $UE_NS ip route add default dev uesimtun0
  sudo ip netns exec $UE_NS ping -c 4 8.8.8.8
MSG
