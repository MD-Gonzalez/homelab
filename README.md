# Homelab Infrastructure

A production-style self-hosted infrastructure platform built on Kubernetes, NixOS, OpenBSD, and Proxmox. All services are self-hosted, all configuration is declarative and version-controlled, and nothing is exposed to the internet except a WireGuard VPN endpoint.

## Architecture Overview

![architecture diagram](docs/architecture.svg)

**Security model:** Nothing is exposed to the internet except WireGuard (UDP 51820-51829) on the AWS Lightsail relay. All services are accessed via WireGuard VPN or LAN only. The router keeps the tunnel to the relay up on its own and re-resolves `vpn.sigilos.st` if the relay stops answering.

## Infrastructure Stack

| Layer | Technology |
|-------|-----------|
| OS | NixOS (declarative, flake-based) |
| Container Orchestration | k3s Kubernetes |
| GitOps / CD | ArgoCD (manual sync, drift detection) |
| Infrastructure as Code | Terraform (AWS + Cloudflare DNS) |
| Load Balancer | MetalLB |
| Ingress | nginx ingress controller |
| TLS | cert-manager + Let's Encrypt (Cloudflare DNS-01) |
| Secret Management | Sealed Secrets |
| Network | OpenBSD pf firewall + WireGuard VPN |
| Virtualization | Proxmox VE (GPU passthrough/VFIO) |
| Monitoring | Prometheus + Grafana |
| Backups | Velero (k8s, local + S3 offsite) + Kopia (file-level) |
| Notifications | Diun + ntfy |

## Services (50+ pods)

### Media
| Service | Description |
|---------|-------------|
| Jellyfin | Media server |
| Radarr | Movie management |
| Sonarr | TV management |
| Lidarr | Music management (Deemix integration) |
| Chaptarr | Ebook + audiobook management (Readarr fork) |
| Librarr | Book / audiobook search and download manager (librarr.sigilos.st) |
| Prowlarr | Indexer management |
| Bazarr | Subtitle management |
| Seerr | Media requests (movies & TV) |
| DroppedNeedle | Music requests (formerly MusicSeerr) |
| qBittorrent | Torrent client |
| Navidrome | Music streaming |
| Audiobookshelf | Audiobook streaming (audiobooks.sigilos.st) |
| slskd | Soulseek client |
| Soularr | Soulseek automation |

### Productivity
| Service | Description |
|---------|-------------|
| Nextcloud | File sync, notes, tasks, bookmarks, calendar, contacts |
| OnlyOffice | Document editing (integrated with Nextcloud) |
| Immich | Photo backup + ML (facial recognition, smart search) |
| Syncthing | File synchronization across all devices |
| Calibre-Web-Automated | E-book library + OPDS feed for the e-reader (books.sigilos.st) |
| KOReader Sync | Reading-progress sync for CrossPoint/KOReader (kosync.sigilos.st) |

### Infrastructure
| Service | Description |
|---------|-------------|
| ArgoCD | GitOps continuous deployment |
| Kopia | Backup server |
| Garage | S3-compatible storage (Velero local backend) |
| Velero | Kubernetes state backup (local + AWS S3 offsite) |
| Prometheus | Metrics collection |
| Grafana | Dashboards + alerting |
| ntfy | Push notifications to Android |
| Diun | Container update monitoring |
| Sealed Secrets | Secret management |
| cert-manager | TLS certificate automation |
| MetalLB | Load balancer |
| nginx ingress | Reverse proxy / TLS termination |

### Screenshots

![Jellyfin](docs/screenshots/20260520_01h49m50s_grim.png)
*Jellyfin media server*

![Nextcloud](docs/screenshots/20260520_01h50m38s_grim.png)
*Nextcloud file manager*

![Immich](docs/screenshots/20260520_01h53m11s_grim.png)
*Immich photo libreary with ML-powered facial recognition*

## NixOS Configuration

All machines are managed declaratively via NixOS flakes. The configuration is fully reproducible - any machine can be rebuilt from scratch using only the flake.

```
nixos/
├── flake.nix              # Flake inputs and host definitions
├── hardware-configuration.nix
└── modules/               # Shared modules
    ├── ssh.nix            # SSH configuration
    ├── syncthing.nix      # Syncthing setup
    ├── kopia.nix          # Backup client (systemd timer)
    ├── sudo.nix           # Sudo rules
    └── ...
```

## Kubernetes Manifests & GitOps

All services are defined as Kubernetes manifests organized by service and managed via ArgoCD. Each service directory typically contains:

```
kubernetes/
└── service-name/
    ├── deployment.yaml      # Pod spec and container config
    ├── service.yaml         # Internal cluster networking
    ├── ingress.yaml         # External access via nginx
    ├── certificate.yaml     # TLS cert via cert-manager
    └── *-sealed.yaml        # Encrypted secrets (Sealed Secrets)
```

ArgoCD monitors this repository and detects any drift between the git state and the live cluster. All syncs are manually approved — nothing is applied automatically without review.

## Secret Management

All secrets are managed via [Sealed Secrets](https://github.com/bitnami-labs/sealed-secrets). Rather than storing plaintext credentials in the repository, secrets are encrypted using the cluster's public key before being committed. The encrypted values are completely safe to store in a public repository. They can only be decrypted by the Sealed Secrets controller running inside the specific cluster that generated the key pair. This allows the entire infrastructure to be version-controlled and publicly shared without exposing any sensitive data.

## Network Architecture

- **AWS Lightsail relay**: Debian 12 Nano instance ($5/month flat) with a static IPv4, running WireGuard; the endpoint for all VPN clients and the router. Declared in `terraform/aws/lightsail.tf`
- **Tunnel watchdog**: Router-side cron script pings the relay over both links (wg0 home, wg1 Argentina exit) every minute and repairs missing peers or routes; after 3 failed checks in a row it re-resolves `vpn.sigilos.st`, so a relay IP change is picked up automatically (the Vultr standby was retired)
- **Router (OpenBSD + pf)**: Firewall, NAT, WireGuard client, Unbound DNS resolver
- **VPN exits**: clients pick a profile — *Home* (split tunnel, only `10.10.0.0/24` + LAN), *Exit AR* (all traffic out of the Buenos Aires router) or *Exit US* (all traffic out of the relay). Each exit has its own client range (`10.10.<n>.x`) and the relay policy-routes by source; site exits use a separate link to the relay (`wg-x-<site>`). See `relay/README.md`
- **Internal DNS**: All `*.sigilos.st` subdomains resolve to the nginx ingress IP (10.0.0.210) via Unbound on the router
- **TLS**: cert-manager automatically issues and renews Let's Encrypt certificates via Cloudflare DNS-01 challenge — no ports need to be open for certificate issuance

## Backup Strategy

- **Kubernetes state (local)**: Velero daily snapshots → Garage (local S3-compatible storage, `kubernetes/garage/`), 30-day retention
- **Kubernetes state (offsite)**: Velero daily snapshots → AWS S3 bucket, 30-day retention, dedicated least-privilege IAM credentials
- **File-level**: Kopia daily snapshots to the Kopia server running on the homelab
- **Clients**: PC and laptop back up `/home` daily at 2am via systemd timer with `Persistent=true` (runs on boot if the scheduled time was missed)

## Monitoring

Prometheus + Grafana with a custom home dashboard tracking:
- CPU, RAM, and disk usage (with alerting thresholds)
- Pod restart counts per service
- Non-running deployments
- Network traffic (inbound/outbound)
- CPU temperature
- System uptime

Alerts fire to ntfy (self-hosted push notification server) which delivers notifications to Android phones when disk usage exceeds 85%, pods fail, CPU temperature spikes, or RAM usage is high.

![Grafana dashboard](docs/screenshots/20260520_01h48m06s_grim.png)

## Machines

| Host | OS | Role |
|------|----|------|
| Homelab | NixOS | k3s single-node cluster |
| Nix | NixOS | Desktop workstation |
| LL-Nix | NixOS | Laptop (AMD+NVIDIA Prime offload) |
| Proxmox | Proxmox VE | Virtualization server |
| nixos-htb | NixOS (VM) | Cybersecurity / HTB labs (NVIDIA GPU passthrough) |

## Prerequisites

To deploy this infrastructure you will need:

- A server or PC running NixOS (this setup uses a single-node k3s cluster)
- A VPS for the WireGuard endpoint (AWS Lightsail, or any small VPS with a static IP)
- A domain name with Cloudflare DNS (required for cert-manager DNS-01 challenge)
- A Cloudflare API token with DNS edit permissions
- A Sealed Secrets controller deployed in your cluster (required to decrypt the sealed secrets in this repo.
- MetalLB configured with an IP range on your LAN
- Basic familiarity with Kubernetes, NixOS, and networking

## Deployment

> **Note:** The Sealed Secrets in this repository are encrypted for this specific cluster's key pair. If you are deploying on a new cluster you will need to generate your own secrets and seal them with your cluster's public key.

### 1. Bootstrap the cluster

```bash
# Install k3s on NixOS
services.k3s.enable = true;

# Apply core infrastructure (order matters)
kubectl apply -f kubernetes/namespaces/
kubectl apply -f kubernetes/metallb/
kubectl apply -f kubernetes/ingress-nginx/
kubectl apply -f kubernetes/cert-manager/
kubectl apply -f kubernetes/storage/
```

### 2. Deploy Sealed Secrets controller

```bash
kubectl apply -f https://github.com/bitnami-labs/sealed-secrets/releases/latest/download/controller.yaml
```

### 3. Create your own sealed secrets

Each service that requires secrets has a `*-sealed.yaml` file. You will need to recreate these with your own credentials using your cluster's public key:

```bash
# Fetch your cluster's public key
kubeseal --fetch-cert --controller-name=sealed-secrets-controller \
  --controller-namespace=kube-system > pub.pem

# Seal a new secret
kubectl create secret generic my-secret \
  --from-literal=key=value \
  --dry-run=client -o yaml | \
  kubeseal --cert pub.pem --format yaml > my-secret-sealed.yaml
```

### 4. Deploy ArgoCD

```bash
kubectl create namespace argocd
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
```

### 5. Deploy services via ArgoCD

```bash
argocd app create homelab \
  --repo https://github.com/YOUR_USERNAME/homelab.git \
  --path kubernetes \
  --dest-server https://kubernetes.default.svc \
  --dest-namespace homelab \
  --sync-policy none \
  --directory-recurse
```

## Infrastructure as Code (Terraform)

All cloud infrastructure and DNS is managed declaratively using Terraform, organized under `terraform/`:

```
terraform/
├── cloudflare/    # Cloudflare DNS records for sigilos.st
└── aws/           # AWS infrastructure (S3, IAM, Lightsail WireGuard relay)
```

**Cloudflare DNS** — all public DNS records for `sigilos.st` declared as code including the VPN endpoint, CloudFront distribution, and ACM certificate validation records.

**AWS** — all AWS resources declared and version-controlled: S3 buckets, IAM users with scoped least-privilege policies, IAM group, all IAM policies, and the Lightsail WireGuard relay (instance, static IP, firewall). Any infrastructure change goes through `terraform plan` review before `terraform apply`.

## Known Issues & Limitations

- **Single node**: The k3s cluster runs on a single node — there is no high availability. If the homelab goes down, all services go down.
- **CGNAT**: The homelab ISP uses CGNAT so the homelab has no public IP. All external access is routed through the VPS via WireGuard.
- **OnlyOffice version pinning**: OnlyOffice is pinned to version 8.2 due to a compatibility issue with the Nextcloud ONLYOFFICE app and newer OnlyOffice versions.
- **Sealed Secrets are cluster-specific**: The encrypted secrets in this repo cannot be decrypted outside of the original cluster. Anyone deploying this will need to generate and seal their own secrets.
- **GPU passthrough**: The NVIDIA GTX 1070 is passed through to either the Windows VM or the NixOS HTB VM — not both simultaneously. Switching requires stopping one VM before starting the other.
- **Music stack**: Some albums are not available on Soulseek or Deezer and require manual sourcing and/or managing.
- **WireGuard endpoint**: Single AWS endpoint. Clients and the router use the hostname `vpn.sigilos.st`, so an IP change only needs the Cloudflare record updated.
