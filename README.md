# Private 5G Standalone Lab (Open5GS + UERANSIM)

A complete 5G SA network running on a single low-end Linux laptop: a 5G core (Open5GS), a simulated gNB and UE (UERANSIM), and real internet traffic flowing from the UE through the GTP-U tunnel and the UPF.

Built to learn how private 5G systems work end to end, from SIM provisioning to user-plane packets.

Companion project: [5g-status-api](https://github.com/adarshmanoj29-coder/5g-status-api), a Go REST API that provisions and lists subscribers in this core, deployed on Kubernetes with Helm. Networking practice: [routing-lab](https://github.com/adarshmanoj29-coder/routing-lab) (OSPF, eBGP, VLANs).

## Result

- UE registers with the core (5G AKA authentication, NAS security mode, registration accept)
- PDU session established, UE gets an IP from the 10.45.0.0/16 pool
- `ping 8.8.8.8` from the UE: **4/4 replies, ~12 ms**, routed UE → gNB → GTP-U → UPF → internet
- Control plane and user plane verified in Wireshark

## Architecture

```
 network namespace "ue1"                       host
┌────────────────────────┐        ┌─────────────────────────────────────────────┐
│ nr-ue (UERANSIM)       │  veth  │ nr-gnb ──NGAP/SCTP:38412──► AMF (127.0.0.5) │
│ uesimtun0  10.45.0.x   │◄──────►│   │                          │              │
│ veth-ue    10.200.1.2  │  RLS   │   └──GTP-U/UDP:2152──► UPF (127.0.0.7)      │
└────────────────────────┘        │                          │                  │
                                  │                       ogstun 10.45.0.1      │
                                  │                          │ NAT              │
                                  │                       internet              │
                                  │  NRF, SMF, AUSF, UDM, UDR, PCF, NSSF, BSF   │
                                  │  MongoDB 4.4 (Docker) - subscriber database │
                                  └─────────────────────────────────────────────┘
```

## Stack

| Component | Role |
|---|---|
| Open5GS (PPA, 17 services) | 5G core network functions |
| UERANSIM v3.4.0 (built from source) | gNB and UE simulator |
| MongoDB 4.4 in Docker | Subscriber database (UDR) |
| Linux network namespace + veth | Isolates the UE like a separate device |
| iptables NAT, sysctl | Routes UE traffic to the internet |
| Wireshark | NGAP, NAS-5GS and GTP-U analysis |
| Prometheus, node_exporter, Grafana (Docker) | Metrics and live dashboard of the core |

Host: Linux Mint 22.3 (Ubuntu 24.04 base), Intel Pentium Silver N5030, 3.7 GB RAM.

## Problems I hit and how I solved them

**1. MongoDB would not run natively.** MongoDB 5.0+ needs the AVX CPU instruction set, and the Pentium N5030 has none (`grep avx /proc/cpuinfo` is empty). Solution: run MongoDB 4.4 in a Docker container.

**2. `open5gs-dbctl` missing and expecting `mongosh`.** The Ubuntu package does not ship the provisioning tool, and the current script calls `mongosh`, which MongoDB 4.4 does not have. Solution: downloaded the script from the Open5GS repo, replaced `mongosh` with `mongo`, and ran it inside the container.

**3. UE registered but no data (100% packet loss).** Signalling worked, the PDU session came up, but pings never returned. Two causes:
- Docker sets the iptables FORWARD policy to DROP, which silently blocked packets from `ogstun`. Fixed with explicit FORWARD accept rules.
- With UE and UPF on the same host, the kernel saw packets from 10.45.0.2 arriving on `ogstun` while it also owned that address on `uesimtun0`, and dropped them as martian. Relaxing `rp_filter` was not enough. Final fix: run the UE in its own network namespace, connected to the gNB over a veth pair, exactly like a separate physical device.

**4. Authentication failure on the first attempt.** The first Authentication Request was rejected with "SQN out of range". This is normal 5G AKA resynchronisation: the UE's sequence number did not match the network's, the UE sent a sync failure, the core resynchronised its counter and the second attempt succeeded.

## Wireshark captures

Filter `ngap`: full registration and PDU session setup in about 300 ms

![NGAP messages](docs/wireshark-ngap.webp)

Flow graph between gNB (127.0.0.1) and AMF (127.0.0.5)

![Flow graph](docs/flow-graph.png)

Filter `gtp`: the UE's ping (10.45.0.x → 8.8.8.8) carried inside a GTP-U tunnel (127.0.0.1 → 127.0.0.7, UDP 2152)

![GTP-U ping](docs/gtp-ping.png)

The raw capture is in [`docs/5g-registration.pcapng`](docs/5g-registration.pcapng).

### Message sequence

| Step | NGAP / NAS message | Meaning |
|---|---|---|
| 1 | InitialUEMessage, Registration request | UE asks to join the network |
| 2 | Authentication request / response | 5G AKA, core and SIM prove identity to each other |
| 3 | Security mode command / complete | NAS integrity and ciphering switched on |
| 4 | InitialContextSetupRequest / Response | Carries the Registration accept, sets up the UE context in the gNB |
| 5 | UplinkNASTransport | Registration complete and PDU Session Establishment Request |
| 6 | PDUSessionResourceSetupRequest / Response | gNB and UPF exchange GTP-U tunnel IDs, data path ready |


## Monitoring (Prometheus + Grafana)

Every Open5GS network function exposes Prometheus metrics. Prometheus scrapes the AMF, SMF, UPF and PCF every 5 seconds, and a provisioned Grafana dashboard shows the live state of the core: connected gNBs and UEs, registrations, authentication (the SQN resyncs show up as auth failures), PDU sessions, user-plane traffic and memory per network function.

![Grafana dashboard](docs/grafana-dashboard.webp)

**Validating the metrics.** Open5GS exposes N3 GTP-U packet counters at the UPF, but they stayed at 0 while pings were flowing. I cross-checked against the kernel and measured the user plane on the UPF tunnel interface `ogstun` (N6 side) with node_exporter instead. The spike in the user-plane panel is a ping from the UE.

Prometheus listens on port 9091 because the network functions already use 9090. Start the monitoring stack with:

```bash
./monitoring/start-monitoring.sh
```

Grafana: http://localhost:3000, dashboard "Open5GS 5G Core" (provisioned from `monitoring/grafana/`).

## How to run it

### Install (once)

```bash
# Docker + MongoDB 4.4
sudo apt install -y docker.io
sudo docker run -d --name mongo --restart unless-stopped -p 27017:27017 -v mongo_data:/data/db mongo:4.4

# Open5GS
sudo add-apt-repository -y ppa:open5gs/latest
sudo apt update && sudo apt install -y open5gs

# UERANSIM
sudo apt install -y make gcc g++ libsctp-dev lksctp-tools iproute2 cmake git
git clone https://github.com/aligungr/UERANSIM ~/UERANSIM
cd ~/UERANSIM && make
```

### Add the test subscriber (once)

Uses the default test SIM from `open5gs-ue.yaml`:

```bash
wget https://raw.githubusercontent.com/open5gs/open5gs/main/misc/db/open5gs-dbctl
sed -i 's/mongosh/mongo/g' open5gs-dbctl
sudo docker cp open5gs-dbctl mongo:/usr/local/bin/open5gs-dbctl
sudo docker exec mongo open5gs-dbctl add 999700000000001 465B5CE8B199B49FAA5F0A2EE238A6BC E8ED289DEBA952E4283B54E88E6183CA
```

### Configure UERANSIM for the namespace (once)

```bash
cd ~/UERANSIM/config
sed -i 's/^linkIp:.*/linkIp: 10.200.1.1/' open5gs-gnb.yaml
cp open5gs-ue.yaml open5gs-ue-ns.yaml
sed -i '/gnbSearchList:/{n;s/.*/  - 10.200.1.1/}' open5gs-ue-ns.yaml
```

### Start the lab (after every reboot)

```bash
./start-lab.sh
```

Then follow the printed commands to start the gNB and UE in two terminals and test with ping. `./stop-lab.sh` shuts everything down to free RAM.

## What I learned

- The 5G SA service-based architecture and what each network function does (AMF, SMF, UPF, NRF, AUSF, UDM, UDR, PCF)
- Control plane vs user plane: NGAP over SCTP, NAS-5GS, GTP-U over UDP 2152
- SIM provisioning (IMSI, K, OPc) and the 5G AKA flow including SQN resynchronisation
- Linux networking for telecom: TUN interfaces, network namespaces, veth pairs, iptables NAT and FORWARD, rp_filter
- Reading protocol traces in Wireshark to debug a network instead of guessing
- Monitoring network functions with Prometheus and Grafana, and validating metrics against the kernel instead of trusting them blindly

## Next steps

- [x] Go REST API for the subscriber database, with tests, Docker and GitHub Actions CI: [5g-status-api](https://github.com/adarshmanoj29-coder/5g-status-api). A SIM provisioned through the API registers on this network.
- [x] Prometheus metrics from Open5GS with a Grafana dashboard
- [ ] Deploy the core on k3s with Helm (on a cloud VM, the laptop has 3.7 GB RAM)
- [ ] Multiple UEs and network slices

## Author

Adarsh Manoj, M.Sc. graduate, TU Ilmenau · [LinkedIn](https://www.linkedin.com/in/adarsh-manoj-582450193)
