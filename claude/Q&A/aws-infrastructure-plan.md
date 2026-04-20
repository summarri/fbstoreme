# AWS Infrastructure Plan — FileBrowser Quantum (StoreMe)

## Confirmed Configuration
| Parameter | Value |
|---|---|
| Domain | `storeme.cloudfabric.dev` |
| DNS Provider | Cloudflare (not Route 53) |
| SSL Certificate | ACM — already issued for `cloudfabric.dev` domain |
| Region | `ap-southeast-1` (Singapore) |
| Deployment model | Single pod (control + data plane together) |
| AWS Account | Existing |
| CI/CD | GitHub Actions |
| Database | RDS PostgreSQL (replaces BoltDB) |
| File storage | S3 |
| Index cache | EBS gp3 |

---

## Pre-Flight Checklist (Existing Account)

Before provisioning anything, verify these in your existing AWS account:

- [ ] **VPC** — does an existing VPC have private + public subnets in ap-southeast-1? Or do we create a new one?
- [ ] **EKS cluster** — existing cluster to deploy into, or create new?
- [ ] **ACM certificate ARN** — locate the issued cert ARN in ACM console (`ap-southeast-1`). Confirm it covers `storeme.cloudfabric.dev` (either wildcard `*.cloudfabric.dev` or a specific SAN entry).
- [ ] **ECR** — existing registry or create new repository?
- [ ] **Cloudflare proxy mode** — is the orange cloud (proxy) on or off for `cloudfabric.dev`? (see DNS section below)

> Answer these before running any Terraform/CDK to avoid duplicating infrastructure.

---

## Architecture Diagram

```
Internet
    │
    ▼
Route 53
storeme.cloudfabric.dev  →  ALB DNS (alias record)
    │
    ▼
ACM Certificate
storeme.cloudfabric.dev (or *.cloudfabric.dev)
    │
    ▼
┌─────────────────────────────────────────────────────┐
│  ALB  (public subnet, ap-southeast-1)               │
│  ├── :80  → redirect to :443                        │
│  └── :443 → forward to EKS pod :8080               │
│  AWS WAF attached (OWASP ruleset)                   │
└──────────────────────┬──────────────────────────────┘
                       │
                       ▼
┌─────────────────────────────────────────────────────────────┐
│  VPC — ap-southeast-1  (private subnets)                    │
│                                                             │
│  ┌───────────────────────────────────────────────────────┐  │
│  │  EKS Cluster                                          │  │
│  │                                                       │  │
│  │  ┌─────────────────────────────────────────────────┐  │  │
│  │  │  StatefulSet: filebrowser (1 replica)           │  │  │
│  │  │  ┌───────────────────────────────────────────┐  │  │  │
│  │  │  │  Pod: filebrowser                         │  │  │  │
│  │  │  │                                           │  │  │  │
│  │  │  │  /srv            ← S3 CSI mount           │  │  │  │
│  │  │  │  /data/index     ← EBS gp3 PVC (10GB)     │  │  │  │
│  │  │  │  DB → RDS PostgreSQL :5432                │  │  │  │
│  │  │  │  Secrets → Secrets Manager (via IRSA)     │  │  │  │
│  │  │  └───────────────────────────────────────────┘  │  │  │
│  │  └─────────────────────────────────────────────────┘  │  │
│  │                                                       │  │
│  │  EC2 Node: t3.large (1 node, single-AZ)              │  │
│  │                                                       │  │
│  │  System pods:                                         │  │
│  │  ├── aws-load-balancer-controller                     │  │
│  │  ├── ebs-csi-driver                                   │  │
│  │  └── mountpoint-s3-csi-driver                         │  │
│  └───────────────────────────────────────────────────────┘  │
│                                                             │
│  ┌────────────────────┐   ┌──────────────────────────────┐  │
│  │  RDS PostgreSQL    │   │  VPC Endpoints               │  │
│  │  db.t3.micro       │   │  ├── S3 (Gateway — free)     │  │
│  │  single-AZ         │   │  ├── ECR dkr + api           │  │
│  │  private subnet    │   │  ├── Secrets Manager         │  │
│  └────────────────────┘   │  └── CloudWatch Logs         │  │
│                           └──────────────────────────────┘  │
└─────────────────────────────────────────────────────────────┘

Outside VPC:
├── ECR        filebrowser/app image
├── S3         storeme-userfiles-{account-id}
├── Secrets Manager   filebrowser/postgres, filebrowser/jwt-key
├── IAM        IRSA roles
├── KMS        1 CMK for RDS + S3 + Secrets
└── CloudWatch logs + metrics
```

---

## CI/CD Pipeline (GitHub Actions → ECR → EKS)

```
Developer pushes to main branch
    │
    ▼
GitHub Actions Workflow
    ├── 1. Checkout code
    ├── 2. Build frontend  (npm run build:docker)
    ├── 3. Build Go binary (GOOS=linux go build)
    ├── 4. docker build -t filebrowser .
    ├── 5. Authenticate to ECR
    │       aws ecr get-login-password | docker login
    │       (via OIDC — no static AWS keys stored in GitHub)
    ├── 6. docker push to ECR
    │       {account}.dkr.ecr.ap-southeast-1.amazonaws.com/filebrowser:$SHA
    └── 7. kubectl rollout
            kubectl set image statefulset/filebrowser app={new image}
            kubectl rollout status statefulset/filebrowser
```

### GitHub Actions IAM Setup (OIDC — no static keys)

GitHub Actions authenticates to AWS using **OIDC federation** — no `AWS_ACCESS_KEY_ID` stored in GitHub secrets.

```
GitHub Actions runner
    │  assumes role via OIDC token
    ▼
IAM Role: GitHubActionsRole
    Trusted by: token.actions.githubusercontent.com
    Condition: repo = your-org/filebrowser, branch = main
    Policies:
    ├── ECR: GetAuthorizationToken, BatchCheckLayerAvailability,
    │         PutImage, InitiateLayerUpload, UploadLayerPart,
    │         CompleteLayerUpload
    └── EKS: DescribeCluster (for kubeconfig)
             + Kubernetes RBAC binding for rollout permission
```

---

## Service Details

### VPC
- CIDR: `10.0.0.0/16` (or reuse existing)
- Public subnets: `10.0.1.0/24`, `10.0.2.0/24` (ALB, NAT Gateway)
- Private subnets: `10.0.10.0/24`, `10.0.11.0/24` (EKS, RDS)
- 1 NAT Gateway (single-AZ is fine for single-pod deployment — saves ~$32/mo)
- Internet Gateway for public subnets

---

### EKS
- Version: 1.29+
- **Single managed node group**: 1x `t3.large` in one AZ
  - Single AZ keeps EBS volume in same AZ as the pod (EBS is AZ-scoped)
- Add-ons: aws-load-balancer-controller, ebs-csi-driver, mountpoint-s3-csi-driver, CoreDNS, vpc-cni
- OIDC provider enabled on cluster (required for IRSA)

> Single node is fine for single pod. If the node goes down, EKS replaces it and reattaches the EBS volume automatically.

---

### EC2 Node
- Type: `t3.large` (2 vCPU, 8GB RAM)
  - Runs: filebrowser pod + system pods
  - Upgrade to `t3.xlarge` if memory pressure occurs
- Single node, single AZ (matches EBS volume AZ)
- Savings Plan eligible — ~30% discount for 1yr commitment

---

### ECR
- Repository: `filebrowser/app`
- Image tag strategy: Git SHA (`abc1234`) + `latest`
- Lifecycle policy:
  - Keep last 5 tagged images
  - Delete untagged images after 1 day
- Image scan on push: enabled

---

### ALB + Ingress
Managed via Kubernetes `Ingress` resource — the AWS Load Balancer Controller creates the ALB automatically.

```yaml
# kubernetes/ingress.yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: filebrowser
  annotations:
    kubernetes.io/ingress.class: alb
    alb.ingress.kubernetes.io/scheme: internet-facing
    alb.ingress.kubernetes.io/target-type: ip
    alb.ingress.kubernetes.io/certificate-arn: arn:aws:acm:ap-southeast-1:ACCOUNT:certificate/CERT-ID
    alb.ingress.kubernetes.io/ssl-redirect: "443"
    alb.ingress.kubernetes.io/wafv2-acl-arn: arn:aws:wafv2:...
spec:
  rules:
    - host: storeme.cloudfabric.dev
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: filebrowser
                port:
                  number: 8080
```

---

### DNS — Cloudflare
Route 53 is **not used**. DNS is managed entirely in Cloudflare.

**Record to create in Cloudflare:**
```
Type:  CNAME
Name:  storeme
Value: <ALB DNS name>  e.g. k8s-filebrowser-xxxx.ap-southeast-1.elb.amazonaws.com
TTL:   Auto
```

**Cloudflare proxy mode: Disabled (grey cloud)**

DNS-only mode. Traffic flows directly from the browser to ALB:
```
Browser → storeme.cloudfabric.dev (Cloudflare DNS resolves to ALB IP)
        → ALB (SSL terminated by ACM wildcard cert)
        → EKS pod :8080
```

No Cloudflare SSL config needed. ACM handles everything.

---

### ACM Certificate
- Already issued — just locate the ARN in the ACM console (`ap-southeast-1` region)
- Confirm it covers `storeme.cloudfabric.dev` (check the cert's domain names / SANs)
- Reference the ARN in the Ingress annotation:
  ```
  alb.ingress.kubernetes.io/certificate-arn: arn:aws:acm:ap-southeast-1:ACCOUNT:certificate/CERT-ID
  ```

---

### RDS PostgreSQL
- Engine: PostgreSQL 16
- Instance: `db.t3.micro` (start) — sufficient for single-pod, low user count
- Storage: 20GB gp3, auto-scaling to 100GB
- Single-AZ (matches single pod strategy — saves ~50% vs Multi-AZ)
- Automated backups: 7 days retention
- Maintenance window: Sunday 03:00–04:00 SGT
- Subnet group: private subnets only
- Security group: port 5432 open to EKS node security group only
- Encryption: KMS CMK

> Upgrade to Multi-AZ when moving to production HA. For now, single-AZ matches single-pod cost posture.

---

### S3 (User File Storage)
- Bucket: `storeme-userfiles-{account-id}` (account ID makes it globally unique)
- Region: ap-southeast-1
- Versioning: enabled
- Block all public access: ON
- Encryption: SSE-KMS
- Lifecycle:
  - Transition to S3-IA after 90 days
  - Transition to S3 Glacier after 365 days (optional)
- Mounted into pod at `/srv` via Mountpoint for S3 CSI Driver
- Access: IRSA (pod IAM role, no static keys)

---

### EBS (SQLite Cache)
- StorageClass: `gp3`
- Size: 10GB
- PVC bound to filebrowser pod via StatefulSet `volumeClaimTemplates`
- Mount path: `/home/filebrowser/data/`
- AZ: same as EC2 node (EBS is AZ-scoped — this is automatic with single-node setup)

```yaml
# StatefulSet volumeClaimTemplates
volumeClaimTemplates:
  - metadata:
      name: filebrowser-data
    spec:
      accessModes: [ReadWriteOnce]
      storageClassName: gp3
      resources:
        requests:
          storage: 10Gi
```

---

### IAM Roles (IRSA)

| Role | Service Account | Permissions |
|---|---|---|
| `FileBrowserPodRole` | `filebrowser/filebrowser` | S3 read/write on userfiles bucket, Secrets Manager GetSecretValue |
| `EBSCSIDriverRole` | `kube-system/ebs-csi-controller-sa` | EC2 volume manage |
| `S3CSIDriverRole` | `kube-system/s3-csi-driver-sa` | S3 mount operations |
| `LBControllerRole` | `kube-system/aws-load-balancer-controller` | ELBv2 full access |
| `GitHubActionsRole` | GitHub OIDC | ECR push, EKS describe |

---

### Secrets Manager
| Secret | Keys | Used By |
|---|---|---|
| `filebrowser/postgres` | host, port, dbname, username, password | Pod startup — builds postgresUrl |
| `filebrowser/app` | jwt-key | Pod startup — auth signing |

Accessed via **External Secrets Operator** (ESO):
- ESO runs as a pod in the cluster
- Syncs Secrets Manager → Kubernetes Secret on a schedule
- Pod reads Kubernetes Secret as env vars — no Secrets Manager SDK calls in app code needed

---

### KMS
- 1 customer-managed key: `filebrowser/main`
- Used by: RDS, S3, Secrets Manager
- Key rotation: annual (automatic)

---

### CloudWatch
- Log group: `/eks/filebrowser` (pod stdout/stderr via Fluent Bit)
- Alarms:
  - RDS CPU > 80% for 5 min → SNS email
  - Pod restart count > 3 in 10 min → SNS email
  - ALB 5xx rate > 5% → SNS email
- Retention: 30 days (cost control)

---

## GitHub Actions Workflow File

```yaml
# .github/workflows/deploy.yaml
name: Build and Deploy

on:
  push:
    branches: [main]

permissions:
  id-token: write   # OIDC
  contents: read

jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Configure AWS credentials (OIDC)
        uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: arn:aws:iam::ACCOUNT_ID:role/GitHubActionsRole
          aws-region: ap-southeast-1

      - name: Login to ECR
        uses: aws-actions/amazon-ecr-login@v2

      - name: Set up Node
        uses: actions/setup-node@v4
        with:
          node-version: '20'

      - name: Build frontend
        working-directory: frontend
        run: |
          npm ci
          npm run build:docker

      - name: Build and push Docker image
        env:
          ECR_REGISTRY: ACCOUNT_ID.dkr.ecr.ap-southeast-1.amazonaws.com
          IMAGE_TAG: ${{ github.sha }}
        run: |
          docker build -t $ECR_REGISTRY/filebrowser/app:$IMAGE_TAG .
          docker push $ECR_REGISTRY/filebrowser/app:$IMAGE_TAG
          docker tag $ECR_REGISTRY/filebrowser/app:$IMAGE_TAG \
                     $ECR_REGISTRY/filebrowser/app:latest
          docker push $ECR_REGISTRY/filebrowser/app:latest

      - name: Update kubeconfig
        run: |
          aws eks update-kubeconfig \
            --region ap-southeast-1 \
            --name filebrowser-cluster

      - name: Deploy to EKS
        env:
          ECR_REGISTRY: ACCOUNT_ID.dkr.ecr.ap-southeast-1.amazonaws.com
          IMAGE_TAG: ${{ github.sha }}
        run: |
          kubectl set image statefulset/filebrowser \
            app=$ECR_REGISTRY/filebrowser/app:$IMAGE_TAG \
            -n filebrowser
          kubectl rollout status statefulset/filebrowser \
            -n filebrowser --timeout=120s
```

---

## Cost Breakdown — ap-southeast-1 (Singapore), 4 Hours/Day

All prices in USD. Based on AWS on-demand pricing as of 2026.
Usage: **4 hours/day = 120 hours/month** (scale to 0 outside window)

---

### The Core Problem: Always-On vs Stoppable

Not all services can be stopped when the app is idle.

| Service | Can be stopped? | Behavior |
|---|---|---|
| EC2 node | YES | Scale node group 0 → 1 on schedule |
| RDS | YES | AWS allows stop/start (auto-restarts after 7 days) |
| EKS control plane | NO | Charges $0.10/hr 24/7 as long as cluster exists |
| NAT Gateway | NO | Charges $0.045/hr 24/7 as long as it exists |
| ALB | NO | Charges $0.023/hr 24/7 as long as it exists |
| S3, EBS, ECR | N/A | Storage flat fee, no hourly charge |

**Always-on baseline (irreducible minimum with EKS):**
```
EKS control plane  $0.10/hr × 720hr = $72.00/mo
NAT Gateway        $0.045/hr × 720hr = $32.40/mo
ALB                $0.023/hr × 720hr = $16.43/mo
──────────────────────────────────────────────────
Always-on floor                      = $120.83/mo
                                       ($4.03/day just to exist)
```

---

### Option A — EKS with Scheduler (Current Plan)

Use EventBridge Scheduler to:
- Scale node group `0 → 1` at start time daily
- Start RDS at start time
- Scale node group `1 → 0` at end time
- Stop RDS at end time

| Service | Hours/mo | Rate | Monthly | Daily |
|---|---|---|---|---|
| EKS control plane | 720 (24/7) | $0.100/hr | $72.00 | $2.40 |
| NAT Gateway | 720 (24/7) | $0.045/hr | $32.40 | $1.08 |
| ALB | 720 (24/7) | $0.023/hr | $16.43 | $0.55 |
| EC2 t3.large | 120 (4hr×30d) | $0.083/hr | $9.96 | $0.33 |
| RDS db.t3.micro | 120 (4hr×30d) | $0.021/hr | $2.52 | $0.08 |
| RDS gp3 storage | flat | - | $2.30 | $0.08 |
| EBS gp3 10GB | flat | - | $0.80 | $0.03 |
| S3 100GB | flat | - | $2.56 | $0.09 |
| ECR 5GB | flat | - | $0.50 | $0.02 |
| Secrets Manager | 2 secrets | - | $0.80 | $0.03 |
| KMS | 1 CMK | - | $1.00 | $0.03 |
| CloudWatch | logs + alarms | - | $5.00 | $0.17 |
| S3 requests + data | variable | - | $3.00 | $0.10 |
| **Total** | | | **$149.27** | **$4.98** |

```
Cost per active hour: $149.27 ÷ 120hr = $1.24/active hour
Cost while idle:      $120.83/mo fixed ÷ 30 = $4.03/idle day
```

---

### Option B — ECS Fargate with Scheduler (Recommended for 4hr/day)

Replace EKS with ECS Fargate. Fargate charges **only when the task is running**.
No EC2 nodes to manage. No EKS control plane fee ($72/mo saving).

| Service | Hours/mo | Rate | Monthly | Daily |
|---|---|---|---|---|
| ~~EKS control plane~~ | ~~720~~ | ~~$0.100/hr~~ | **$0.00** | **$0.00** |
| NAT Gateway | 720 (24/7) | $0.045/hr | $32.40 | $1.08 |
| ALB | 720 (24/7) | $0.023/hr | $16.43 | $0.55 |
| Fargate task (2vCPU) | 120 (4hr×30d) | $0.08096/hr | $9.72 | $0.32 |
| Fargate task (8GB RAM) | 120 (4hr×30d) | $0.03556/hr | $4.27 | $0.14 |
| RDS db.t3.micro | 120 (4hr×30d) | $0.021/hr | $2.52 | $0.08 |
| RDS gp3 storage | flat | - | $2.30 | $0.08 |
| EBS gp3 10GB | flat | - | $0.80 | $0.03 |
| S3 100GB | flat | - | $2.56 | $0.09 |
| ECR 5GB | flat | - | $0.50 | $0.02 |
| Secrets Manager | 2 secrets | - | $0.80 | $0.03 |
| KMS | 1 CMK | - | $1.00 | $0.03 |
| CloudWatch | logs + alarms | - | $5.00 | $0.17 |
| S3 requests + data | variable | - | $3.00 | $0.10 |
| **Total** | | | **$81.30** | **$2.71** |

```
Cost per active hour: $81.30 ÷ 120hr = $0.68/active hour
Cost while idle:      $48.83/mo fixed ÷ 30 = $1.63/idle day
```

---

### Side-by-Side Comparison

| | EKS + Scheduler | ECS Fargate + Scheduler |
|---|---|---|
| Monthly cost | $149/mo | **$81/mo** |
| Daily cost | $4.98/day | **$2.71/day** |
| Monthly saving vs always-on EKS | $63 | **$131** |
| Complexity | Medium | Low |
| Kubernetes features | Full | No (ECS only) |
| Migration effort from current plan | None | Medium |
| EKS control plane fee | $72/mo | **$0** |

---

### Scheduler Setup (applies to both options)

Use **EventBridge Scheduler** (free tier covers this):

```
Rule 1 — Start (daily at your local time, e.g. 08:00 SGT = 00:00 UTC)
  Targets:
  ├── EKS: Lambda → set node group desired=1
  └── RDS: RDS start-db-instance API call

Rule 2 — Stop (daily at 12:00 SGT = 04:00 UTC)
  Targets:
  ├── EKS: Lambda → set node group desired=0
  └── RDS: RDS stop-db-instance API call
```

> RDS auto-starts after 7 days even if stopped (AWS limitation). If the app is unused for a week, RDS will auto-start and charge ~$0.50/day. Use a CloudWatch alarm to detect idle RDS and re-stop it.

---

### S3 Cost at Different Storage Sizes

S3 is the one cost that scales directly with how much users upload.

| User Data | Monthly S3 Cost | Added to Option B total |
|---|---|---|
| 100 GB | $2.56 | $81/mo |
| 500 GB | $12.80 | $91/mo |
| 1 TB | $25.60 | $104/mo |
| 5 TB | $128.00 | $207/mo |
| 10 TB | $256.00 | $335/mo |

---

### Recommendation

**For 4 hours/day → use Option B (ECS Fargate).**
- Saves $68/mo vs EKS
- Simpler to operate (no node management)
- Fargate is a well-supported AWS service with the same ECR/S3/RDS integrations

The only reason to stay on EKS is if you plan to expand the cluster with other workloads (other apps sharing the same cluster), which would amortize the $72/mo control plane fee across multiple services.

---

## Implementation Order

```
Step 1 — Verify existing account resources
          └── VPC, hosted zone, existing EKS cluster, ACM cert

Step 2 — S3 bucket + KMS key
          └── Create bucket, enable versioning, SSE-KMS

Step 3 — RDS PostgreSQL
          └── Subnet group, security group, instance

Step 4 — EKS setup (if new cluster) or add-ons (if existing)
          └── Install: LB controller, EBS CSI, S3 CSI, OIDC provider

Step 5 — IAM roles (IRSA)
          └── FileBrowserPodRole, GitHubActionsRole, driver roles

Step 6 — ECR repository
          └── Create repo, lifecycle policy

Step 7 — Secrets Manager
          └── Create filebrowser/postgres and filebrowser/app secrets

Step 8 — Build + push first Docker image
          └── Manual push to verify ECR access before wiring GitHub Actions

Step 9 — Kubernetes manifests
          └── Namespace, StatefulSet, Service, Ingress, ExternalSecret

Step 10 — ACM + Route 53
           └── Request cert, create storeme.cloudfabric.dev A record

Step 11 — GitHub Actions workflow
           └── OIDC role trust, workflow file, test deploy

Step 12 — Smoke test
           └── https://storeme.cloudfabric.dev loads, login works,
               file upload goes to S3, DB writes to RDS
```

---

## Remaining Questions

1. **ACM cert scope** — is the issued cert `*.cloudfabric.dev` (wildcard) or `storeme.cloudfabric.dev` (specific)?
   - Wildcard → already covers the subdomain, just grab the ARN
   - Specific → confirm `storeme` is listed as a SAN in the cert details

2. **Cloudflare proxy mode** — orange cloud or grey cloud for the `storeme` subdomain?
   - Grey (DNS only) → recommended, simplest setup
   - Orange (proxied) → works but requires Cloudflare SSL mode set to **Full (Strict)**

3. **Existing EKS cluster?** — if yes, provide the cluster name and we can skip cluster creation in Step 4 of the implementation order.
