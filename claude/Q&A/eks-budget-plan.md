# EKS Learning Plan — $50 Budget, 15 Days
# Then migrate to MicroK8s/Minikube

---

## The Budget Problem

Standard EKS setup for 15 days (360 hours):

```
EKS control plane:  $0.10/hr × 360hr = $36.00  ← unavoidable
NAT Gateway:        $0.045/hr × 360hr = $16.20  ← kills the budget alone
ALB:                $0.023/hr × 360hr =  $8.28  ← also too expensive
─────────────────────────────────────────────────
Just these three:                       $60.48   ← already over $50
```

**We cannot afford NAT Gateway + ALB on a $50 budget with EKS.**
Both must be replaced or eliminated for this to work.

---

## What Gets Cut and Why

| Component | Standard Plan | Budget Plan | Saving (15d) | Trade-off |
|---|---|---|---|---|
| NAT Gateway | $16.20 | **Removed** — public subnets | **$16.20** | Nodes get public IPs (OK for learning) |
| ALB | $8.28 | **Removed** — NodePort direct | **$8.28** | No HTTPS, access via EC2 IP:port |
| t3.large node | $2.99 (60hr) | **t3.medium** $1.39 (60hr) | **$1.60** | Less RAM, fine for 1 pod |
| RDS Multi-AZ | N/A | **Single-AZ db.t3.micro** | Already single | — |

**ACM + Cloudflare DNS** — not needed without ALB. Skip for 15 days.

---

## Budget EKS Architecture (15 days)

```
Internet
    │
    ▼
Cloudflare DNS (disabled proxy)
storeme.cloudfabric.dev → EC2 node public IP
    │
    ▼
┌──────────────────────────────────────────────────────┐
│  VPC — ap-southeast-1                                │
│                                                      │
│  PUBLIC subnets only (no NAT Gateway needed)         │
│                                                      │
│  ┌────────────────────────────────────────────────┐  │
│  │  EKS Cluster                                   │  │
│  │                                                │  │
│  │  EC2 t3.medium (1 node, public subnet)         │  │
│  │  ┌──────────────────────────────────────────┐  │  │
│  │  │  Pod: filebrowser                        │  │  │
│  │  │  ├── /srv        → S3 (via IAM role)     │  │  │
│  │  │  ├── /data/index → EBS gp3 10GB          │  │  │
│  │  │  └── DB conn     → RDS PostgreSQL         │  │  │
│  │  └──────────────────────────────────────────┘  │  │
│  │                                                │  │
│  │  Service: NodePort :30080                      │  │
│  └────────────────────────────────────────────────┘  │
│                                                      │
│  RDS db.t3.micro (private subnet, stopped when idle) │
│                                                      │
└──────────────────────────────────────────────────────┘
```

Access URL: `http://<EC2-public-IP>:30080`
(HTTPS and custom domain skipped for the 15-day learning phase)

---

## 15-Day Cost Breakdown

Period: 15 days = 360 total hours
Active: 4hr/day × 15 days = 60 active hours
Idle: 300 hours (node + RDS stopped)

### Compute (only charged when running)

| Service | Hours | Rate | Cost |
|---|---|---|---|
| EKS control plane | 360 (24/7) | $0.100/hr | **$36.00** |
| EC2 t3.medium node | 60 (4hr×15d) | $0.0464/hr | **$2.78** |
| RDS db.t3.micro | 60 (4hr×15d) | $0.021/hr | **$1.26** |

### Storage (flat, charged even when stopped)

| Service | Size | Rate | 15-day Cost |
|---|---|---|---|
| RDS gp3 storage | 20 GB | $0.115/GB/mo | **$1.15** |
| EBS gp3 | 10 GB | $0.08/GB/mo | **$0.40** |
| S3 | ~10 GB to start | $0.023/GB/mo | **$0.12** |
| ECR | ~3 GB | $0.10/GB/mo | **$0.15** |

### Fixed monthly fees (pro-rated to 15 days)

| Service | Monthly | 15-day |
|---|---|---|
| Secrets Manager (2 secrets) | $0.80 | **$0.40** |
| KMS (1 CMK) | $1.00 | **$0.50** |
| CloudWatch logs + 2 alarms | $5.00 | **$2.50** |

### What we removed (zero cost)

| Removed | Standard 15-day cost | Saved |
|---|---|---|
| NAT Gateway | $16.20 | ✓ |
| ALB | $8.28 | ✓ |
| ACM | $0 (free) | — |

---

### Total

```
EKS control plane        $36.00   (72%)  ← the unavoidable Kubernetes tax
EC2 t3.medium            $2.78    (6%)
RDS instance             $1.26    (3%)
CloudWatch               $2.50    (5%)
RDS storage              $1.15    (2%)
EBS                      $0.40    (1%)
KMS                      $0.50    (1%)
Secrets Manager          $0.40    (1%)
S3 + ECR                 $0.27    (1%)
──────────────────────────────────────
TOTAL                   $45.26   ✓ under $50
Buffer remaining         $4.74
```

**Daily breakdown:**
| | Cost |
|---|---|
| Per day (averaged) | $3.02/day |
| Active 4-hour window cost | $0.26 (EC2 + RDS compute only) |
| Idle 20 hours cost | $2.76/day (EKS floor + storage) |

---

## Cost Guardrails — Never Exceed $50

Set up a **AWS Budget Alert** on day 1:

```
AWS Budgets → Create Budget
  Type: Cost budget
  Amount: $45 (alert at 90% = $40.50, hard stop mindset at $45)
  Period: Custom — start date to end date (15 days)
  Alert 1: 70% ($31.50) → email warning
  Alert 2: 90% ($40.50) → email + SMS
  Alert 3: 100% ($45)   → email + trigger Lambda to destroy cluster
```

**Auto-destroy Lambda** (safety net):
- Triggered when budget reaches $45
- Calls `eksctl delete cluster` or Terraform destroy
- Prevents runaway charges if you forget to shut down

---

## Start/Stop Schedule (EventBridge)

To keep EC2 + RDS off for 20 hours/day:

```
Daily START  (e.g. 09:00 SGT = 01:00 UTC):
  ├── EKS: set node group min/desired = 1
  └── RDS: start-db-instance

Daily STOP   (e.g. 13:00 SGT = 05:00 UTC):
  ├── EKS: set node group min/desired = 0
  └── RDS: stop-db-instance
```

⚠️ RDS auto-starts after 7 consecutive stopped days (AWS limit).
Add a CloudWatch alarm: if RDS runs outside 01:00–05:00 UTC → trigger stop Lambda.

---

## Phase 2 — Migrate to MicroK8s on EC2

After the 15-day EKS learning window, migrate to self-hosted MicroK8s.

### Why MicroK8s over Minikube

| | MicroK8s | Minikube |
|---|---|---|
| Cloud deployment | Yes — runs on EC2 | No — local dev only |
| Production-like | Yes | No |
| Kubernetes version | Full K8s | Full K8s |
| Ingress | nginx add-on | nginx add-on |
| Storage | hostpath / EBS | local only |
| Multi-node | Yes (snap cluster) | No |
| Footprint | Low | Low |

**Minikube is for local laptop development only.**
**MicroK8s is the right choice for self-hosted cloud.**

### MicroK8s Architecture

```
Internet
    │
    ▼
Cloudflare DNS (grey cloud)
storeme.cloudfabric.dev → EC2 Elastic IP
    │
    ▼
┌──────────────────────────────────────────────────────┐
│  EC2 t3.medium (1 instance, public IP/Elastic IP)    │
│                                                      │
│  MicroK8s (single-node K8s cluster)                  │
│  ├── Control plane  (runs on same instance)          │
│  └── Worker         (same instance)                  │
│                                                      │
│  Add-ons enabled:                                    │
│  ├── dns           (CoreDNS)                         │
│  ├── ingress       (nginx ingress controller)        │
│  ├── storage       (hostpath provisioner)            │
│  └── registry      (optional local registry)        │
│                                                      │
│  Pod: filebrowser                                    │
│  ├── /srv     → S3 (via EC2 instance IAM role)       │
│  ├── /data    → hostPath volume on EBS gp3           │
│  └── DB conn  → RDS PostgreSQL                       │
└──────────────────────────────────────────────────────┘
```

### MicroK8s Monthly Cost (4hr/day, 30 days)

| Service | Hours | Rate | Monthly |
|---|---|---|---|
| EC2 t3.medium (120hr active) | 120 | $0.0464/hr | $5.57 |
| RDS db.t3.micro (120hr active) | 120 | $0.021/hr | $2.52 |
| EBS gp3 20GB (root + data) | flat | $0.08/GB/mo | $1.60 |
| S3 storage | flat | varies | $2.56 |
| Secrets Manager | flat | $0.40/secret | $0.80 |
| KMS | flat | — | $1.00 |
| CloudWatch | flat | — | $3.00 |
| **Total** | | | **$17.05/mo** |

```
No EKS fee:      $0    (was $72/mo)
No NAT Gateway:  $0    (was $32/mo)
No ALB:          $0    (was $16/mo)
──────────────────────────────────
MicroK8s total: $17/mo vs EKS $146/mo
Monthly saving: $129/mo (88% cheaper)
```

---

## What Changes Between EKS and MicroK8s

Most Kubernetes manifests are identical. Only the infrastructure-specific parts change.

| Component | EKS | MicroK8s |
|---|---|---|
| Ingress controller | AWS Load Balancer Controller (ALB) | nginx ingress (`microk8s enable ingress`) |
| Storage class | `gp3` (EBS CSI) | `microk8s-hostpath` |
| Image registry | ECR | ECR (still works) or local |
| Secrets | External Secrets Operator → Secrets Manager | Plain K8s Secrets (or keep ESO) |
| Node IAM | IRSA (pod-level IAM role) | EC2 instance IAM role (simpler) |
| DNS | Route 53 / Cloudflare → ALB | Cloudflare → EC2 Elastic IP |
| TLS | ACM on ALB | cert-manager + Let's Encrypt |

### Files That Need Updating for MicroK8s

```
kubernetes/
├── ingress.yaml          ← change annotations from ALB to nginx
├── storageclass.yaml     ← change to microk8s-hostpath
├── pvc.yaml              ← storageClassName: microk8s-hostpath
└── service.yaml          ← change from NodePort to ClusterIP (nginx handles external)

New files needed:
├── cert-manager/         ← replaces ACM (free Let's Encrypt certs)
│   ├── clusterissuer.yaml
│   └── certificate.yaml
└── ingress-nginx/        ← already handled by microk8s enable ingress
```

### Ingress Change (ALB → nginx)

```yaml
# EKS version
metadata:
  annotations:
    kubernetes.io/ingress.class: alb
    alb.ingress.kubernetes.io/scheme: internet-facing
    alb.ingress.kubernetes.io/certificate-arn: arn:aws:acm:...

# MicroK8s version
metadata:
  annotations:
    kubernetes.io/ingress.class: nginx
    cert-manager.io/cluster-issuer: letsencrypt-prod
spec:
  tls:
    - hosts: [storeme.cloudfabric.dev]
      secretName: storeme-tls
```

---

## Migration Steps (EKS → MicroK8s)

```
Step 1 — Spin up EC2 t3.medium with Elastic IP
          └── Amazon Linux 2 or Ubuntu 22.04

Step 2 — Install MicroK8s
          sudo snap install microk8s --classic --channel=1.29
          microk8s enable dns ingress storage

Step 3 — Copy Kubernetes manifests from EKS repo
          └── Update ingress.yaml and storageclass as above

Step 4 — Install cert-manager
          microk8s kubectl apply -f cert-manager.yaml
          └── Configure ClusterIssuer for Let's Encrypt

Step 5 — Update Cloudflare DNS
          storeme.cloudfabric.dev → EC2 Elastic IP (A record)

Step 6 — Deploy application
          microk8s kubectl apply -f kubernetes/

Step 7 — Verify HTTPS works
          https://storeme.cloudfabric.dev

Step 8 — Destroy EKS cluster
          eksctl delete cluster --name filebrowser-cluster
          └── Stops the $72/mo EKS control plane charge
```

---

## Overall Timeline

```
Day 1–15:   EKS phase
            ├── Learn: kubectl, EKS console, ALB Ingress, IRSA, EBS CSI
            ├── Budget: ~$45 total
            └── Goal: working app on EKS, all K8s manifests written

Day 16:     Migration day
            ├── Spin up EC2 + MicroK8s
            ├── Apply same manifests (update ingress + storage)
            ├── Verify app works on MicroK8s
            └── Delete EKS cluster → billing stops

Day 17+:    MicroK8s phase
            ├── Cost: ~$17/mo
            └── Same kubectl experience, no AWS K8s overhead
```

---

## Summary

| Phase | Duration | Cost | K8s Experience |
|---|---|---|---|
| EKS (learning) | 15 days | ~$45 one-time | Full managed K8s, AWS integrations |
| MicroK8s (ongoing) | indefinite | ~$17/mo | Same kubectl, self-managed |
| **Total first month** | | **~$62** | |
| **Every month after** | | **~$17** | |
