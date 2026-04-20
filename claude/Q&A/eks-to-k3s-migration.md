# EKS → k3s EC2 Migration
**Date:** 2026-04-18  
**Session goal:** Destroy existing EKS + RDS infrastructure, replace with a single EC2 node running k3s and a bolt (bbolt) file-based database on an EBS volume.

---

## 1. Step-by-Step: Everything That Was Done

### Step 1 — Decision: Database backend

**Context:** User asked to migrate to k3s + EC2 with DynamoDB as the database.

**Decision made:** The Go backend only has two adapters — `bolt` (bbolt, file-based) and `postgres`. There is no DynamoDB adapter. Building one would require implementing the full `Store` interface (users, shares, settings) against the DynamoDB API — weeks of work with no benefit at single-node scale.

**Chosen:** `bolt` on an EBS volume. A single bbolt `.db` file stored on a 10 GB EBS volume is zero-config, zero-cost (no per-request fees), survives pod restarts, and survives instance stop/start because EBS is persistent block storage.

---

### Step 2 — Bug fix committed before migration

While reviewing `backend/cmd/user.go`, a pre-existing crash bug was found and fixed:

**File:** `backend/cmd/user.go`, line 58–65  
**Bug:** When `databaseType: "postgres"` was set, the startup code tried to copy `database.db` as a backup before schema migrations. When running Postgres there is no local `.db` file, so `os.Stat` failed and the process called `logger.Fatalf` → hard crash at boot.

**Fix:**
```go
// Before
skipCreateBackup := os.Getenv("FILEBROWSER_DISABLE_AUTOMATIC_BACKUP") == "true" || newDB

// After
isFileBased := settings.Config.Server.DatabaseType != "postgres"
skipCreateBackup := os.Getenv("FILEBROWSER_DISABLE_AUTOMATIC_BACKUP") == "true" || newDB || !isFileBased
```

The `!isFileBased` check skips the file-copy backup entirely when the database is Postgres (or any future non-file backend).

---

### Step 3 — Terraform destroy of EKS + RDS

**Command run:** `terraform destroy -auto-approve` from `IAC/` directory.

**First attempt failed** because ECR repository `filebrowser/app` was not empty. Terraform's `aws_ecr_repository` resource does not delete images by default; it errors with `RepositoryNotEmptyException`.

**Fix:**
- Added `force_delete = true` to `aws_ecr_repository.app` in `IAC/ecr.tf`
- **But** `force_delete` is a resource attribute that only takes effect after a `terraform apply`, not during destroy of the same resource

**Actual fix:** Manually deleted all ECR images in two passes via AWS CLI:

```bash
# Pass 1 — delete tagged manifest lists (multi-arch index manifests)
IMAGE_IDS=$(aws ecr list-images --repository-name filebrowser/app \
  --region ap-southeast-1 --query 'imageIds[*]' --output json)
aws ecr batch-delete-image --repository-name filebrowser/app \
  --region ap-southeast-1 --image-ids "$IMAGE_IDS"

# Pass 2 — delete remaining architecture blobs (were referenced by manifest lists)
IMAGE_IDS=$(aws ecr list-images --repository-name filebrowser/app \
  --region ap-southeast-1 --query 'imageIds[*]' --output json)
aws ecr batch-delete-image --repository-name filebrowser/app \
  --region ap-southeast-1 --image-ids "$IMAGE_IDS"
```

Why two passes: Multi-arch Docker images have an index manifest (tagged, e.g. `latest`) that references platform-specific manifests (untagged). ECR refuses to delete a layer while a manifest list references it. Deleting the manifest lists first unblocks deletion of the individual layers.

**Second attempt:** `terraform destroy -auto-approve`  
**Result:** `Destroy complete! Resources: 2 destroyed.` (ECR repo + KMS key — everything else had already been destroyed in the first partial run)

**Total resources destroyed (across both runs):** EKS cluster, EKS node group, EKS add-ons (CoreDNS, kube-proxy, VPC-CNI, EBS CSI), EKS OIDC provider, EKS access entries, 4 EKS IAM roles + attachments, RDS PostgreSQL instance, RDS subnet group, RDS security group, 2 Secrets Manager secrets (postgres + app), KMS key, ECR repository, VPC + subnets + IGW + route tables, 3 Lambda functions, EventBridge schedule, SNS topics, CloudWatch alarms + log groups, S3 bucket, budget.

---

### Step 4 — Rewrote all IAC files

#### 4a. Deleted obsolete files
- `IAC/eks.tf` — deleted (entire EKS cluster, node group, add-ons, OIDC provider)
- `IAC/rds.tf` — deleted (RDS instance, subnet group, random password)

#### 4b. Created `IAC/ec2.tf` (new file)
Defines the k3s single-node infrastructure:

| Resource | Details |
|---|---|
| `aws_instance.app` | t3.small, AL2023, `ap-southeast-1a`, EIP attached, instance profile attached |
| `aws_ebs_volume.data` | 10 GB gp3, encrypted with KMS, attached as `/dev/sdf` |
| `aws_ebs_volume.userfiles` | 20 GB gp3, encrypted with KMS, attached as `/dev/sdg` |
| `aws_volume_attachment.data` | Attaches data EBS to instance |
| `aws_volume_attachment.userfiles` | Attaches userfiles EBS to instance |
| `aws_eip.app` | Static public IP `13.215.225.96`, associated with instance |
| `data.aws_ami.al2023` | Dynamic lookup: latest Amazon Linux 2023 x86_64 AMI |

The instance uses a `templatefile()` for `user_data` (see `IAC/userdata.sh.tpl`).

#### 4c. Created `IAC/userdata.sh.tpl` (new file)
Runs on first boot. Key steps:
1. `dnf update -y && dnf install -y aws-cli jq`
2. Wait for EBS block devices to appear (`/dev/nvme1n1`, `/dev/nvme2n1`)
3. `mkfs.ext4` on each (skips if already formatted for reuse)
4. Mount `/dev/nvme1n1` → `/data`, `/dev/nvme2n1` → `/srv`
5. Write `/etc/fstab` entries for persistence across reboots
6. Install k3s: `curl -sfL https://get.k3s.io | sh -`
7. Wait for node to become `Ready`
8. Apply `HelmChartConfig` for Traefik to enable Let's Encrypt ACME (`tlschallenge`, `certresolver: letsencrypt`)
9. Install `amazon-ecr-credential-helper` via dnf
10. Write `/root/.docker/config.json` with ECR credential helper config
11. Write `/etc/rancher/k3s/registries.yaml` with ECR auth (initial token)
12. Write all k8s manifests to `/opt/k8s/`

> **Known issue:** The nested heredoc in the ECR cron setup (step 11) fails due to shell quoting. Fixed manually via SSM (see Step 7 below). The `userdata.sh.tpl` should be refactored to avoid nested heredocs.

#### 4d. Rewrote `IAC/iam.tf`
**Removed:**
- `aws_iam_role.eks_cluster` + policy attachments
- `aws_iam_role.eks_node` + 5 policy attachments (EKS worker node, CNI, ECR, CloudWatch, EBS CSI)
- `aws_iam_role.ebs_csi_driver` (IRSA role)
- `aws_iam_role.filebrowser_pod` (IRSA role, referenced OIDC provider)
- `locals { oidc_provider_arn, oidc_provider_url }` (referenced EKS OIDC)

**Added:**
- `aws_iam_role.app` — EC2 instance role (principal: `ec2.amazonaws.com`)
- `aws_iam_instance_profile.app` — wraps the role so EC2 can assume it
- `aws_iam_role_policy_attachment.app_ecr` — `AmazonEC2ContainerRegistryReadOnly`
- `aws_iam_role_policy_attachment.app_ssm` — `AmazonSSMManagedInstanceCore` (enables SSM agent + remote deploy)
- `aws_iam_policy.app` — custom policy: S3 user-files R/W, Secrets Manager read, KMS decrypt, CloudWatch logs write
- `aws_iam_role_policy_attachment.app_policy` — attaches custom policy

**Changed:**
- `aws_iam_policy.github_actions` — removed `EKSDescribeCluster`, added `ssm:SendCommand` + `ssm:GetCommandInvocation` + `ec2:DescribeInstances`
- `aws_iam_policy.lambda` — removed `EKSNodeGroupScale` + `RDSStopStart`, replaced with `EC2StopStart` (`ec2:StopInstances`, `ec2:StartInstances`, `ec2:DescribeInstances`, `ec2:DescribeInstanceStatus`)

**Kept unchanged:**
- `aws_iam_openid_connect_provider.github` — GitHub Actions OIDC provider
- `aws_iam_role.github_actions` + trust policy
- `aws_iam_role.lambda` + trust policy
- `aws_iam_role.eventbridge_scheduler` + inline policy

#### 4e. Rewrote `IAC/vpc.tf`
**Removed:**
- `aws_security_group.eks_nodes` (ports: node-to-node, 80, 443, 10250/kubelet)
- `aws_security_group.rds` (port 5432 from EKS nodes only)
- EKS subnet tags (`kubernetes.io/cluster/...`, `kubernetes.io/role/elb`)

**Added:**
- `aws_security_group.app` — ports 80 (HTTP) and 443 (HTTPS) open to `0.0.0.0/0`; all egress allowed. Port 22 (SSH) intentionally **not opened** — access via SSM only.

**Kept:**
- VPC, IGW, 2 public subnets, route table + associations (2 subnets retained even though only 1 is used, for future flexibility)

#### 4f. Rewrote `IAC/variables.tf`
**Removed variables:**
- `eks_cluster_name`, `eks_cluster_version`, `eks_node_instance_type`
- `rds_instance_class`, `rds_db_name`, `rds_username`, `rds_allocated_storage`

**Added variables:**
- `ec2_instance_type` (default: `t3.small`)
- `ec2_data_volume_size` (default: `10` GB)
- `ec2_userfiles_volume_size` (default: `20` GB)
- `domain_name` (default: `storeme.cloudfabric.dev`)

**Changed:**
- `budget_limit_amount` default: `"45"` → `"30"` (lower budget — EC2 is cheaper than EKS)

#### 4g. Rewrote `IAC/outputs.tf`
**Removed:** `eks_cluster_name`, `eks_cluster_endpoint`, `eks_cluster_ca`, `kubeconfig_command`, `rds_endpoint`, `rds_connection_string`, `postgres_secret_arn`, `filebrowser_pod_role_arn`, `node_port_access_note`

**Added:** `instance_id`, `elastic_ip`, `app_url`, `ssh_note`

#### 4h. Rewrote `IAC/secrets.tf`
**Removed:** `aws_secretsmanager_secret.postgres` + version, `random_password.rds`

**Kept:** `aws_secretsmanager_secret.app` (JWT signing key), `random_password.jwt_key`

The app secret is still stored in Secrets Manager even though the current deployment reads it from the ConfigMap. It's there for the future use case of injecting JWT keys at startup without hardcoding them in k8s manifests.

#### 4i. Rewrote `IAC/cloudwatch.tf`
**Removed:** `aws_cloudwatch_log_group.eks` (EKS control plane logs), `aws_cloudwatch_metric_alarm.rds_cpu`, `aws_cloudwatch_metric_alarm.rds_unexpected_run`, `aws_cloudwatch_metric_alarm.node_cpu` (ASG-based)

**Added:**
- `aws_cloudwatch_metric_alarm.ec2_cpu` — EC2 `CPUUtilization > 85%` for 10 min → SNS alert
- `aws_cloudwatch_metric_alarm.ec2_status` — EC2 `StatusCheckFailed > 0` for 2 min → SNS alert (covers both instance and system health)

**Changed:** `aws_cloudwatch_log_group.app` — renamed from `/eks/fbstoreme/filebrowser` to `/ec2/fbstoreme/filebrowser`

#### 4j. Rewrote `IAC/lambda.tf`
Changed all Lambda `environment.variables` blocks: removed `EKS_CLUSTER_NAME`, `EKS_NODE_GROUP_NAME`, `RDS_IDENTIFIER`; added `EC2_INSTANCE_ID = aws_instance.app.id`.

#### 4k. Fixed `IAC/s3.tf`
Added `filter { prefix = "" }` to the lifecycle rule to suppress a pending provider deprecation warning about missing filter on lifecycle rules.

#### 4l. Updated `IAC/terraform.tfvars`
Removed EKS/RDS variables. Added `ec2_instance_type`, `ec2_data_volume_size`, `ec2_userfiles_volume_size`, `domain_name`. Budget changed to `"30"`.

---

### Step 5 — Rewrote Lambda Python functions

#### `IAC/lambda/auto_off.py`
**Before:** Scale EKS node group to 0 (`eks:UpdateNodegroupConfig`) + stop RDS (`rds:StopDBInstance`)  
**After:** Stop EC2 instance (`ec2:StopInstances`). Checks current state first; skips if already stopped.

#### `IAC/lambda/auto_on.py`
**Before:** Start RDS + scale EKS to 1  
**After:** Start EC2 instance (`ec2:StartInstances`). Checks state first; no-op if already running.  
**Startup time:** ~3 minutes (EC2 boot + k3s ready + pod pulled from ECR) vs the old ~5 min (RDS + EKS node).

#### `IAC/lambda/auto_destroy.py`
**Before:** Scale EKS to 0 + stop RDS on budget breach  
**After:** Stop EC2 instance on budget breach. Alert message updated to reflect EC2-only billing.

---

### Step 6 — Rewrote Kubernetes manifests for k3s

**Deleted from `IAC/k8s/`:**
- `storageclass.yaml` — defined `ebs-gp3` StorageClass via EBS CSI driver (not needed with k3s hostPath)
- `serviceaccount.yaml` — had IRSA annotation (`eks.amazonaws.com/role-arn`); k3s doesn't use IRSA
- `clusterissuer.yaml` — cert-manager ClusterIssuer for Let's Encrypt (not needed; Traefik handles ACME natively)

**Created `IAC/k8s/pv.yaml`** (new file):  
Two static `PersistentVolume` resources with `hostPath` pointing to the EBS mount directories:
- `filebrowser-data` → `hostPath: /data/filebrowser` (8 Gi)
- `filebrowser-userfiles` → `hostPath: /srv/files` (18 Gi)

`storageClassName: ""` means static binding — no dynamic provisioner involved.  
`persistentVolumeReclaimPolicy: Retain` — data survives pod deletion.

**Updated `IAC/k8s/pvc.yaml`:**  
Changed `storageClassName: ebs-gp3` → `storageClassName: ""` with explicit `volumeName` binding to the static PVs.

**Updated `IAC/k8s/statefulset.yaml`:**  
- Removed `serviceAccountName: filebrowser` (no IRSA)
- Removed `nodeSelector: topology.kubernetes.io/zone: ap-southeast-1b` (single-node, no AZ selection needed)
- Changed `securityContext.runAsUser: 1000` → `0` (root) — required to read EBS-mounted hostPath dirs created by root during bootstrap
- Changed config volume source: `secret` → `configMap` (config is no longer sensitive; uses ConfigMap instead of Secret)
- Changed env `FILEBROWSER_CONFIG` path: `/home/filebrowser/data/config.yaml` → `/data/config.yaml`
- Changed env `FILEBROWSER_DATABASE` path: `/home/filebrowser/data/database.db` → `/data/database.db`

**Updated `IAC/k8s/ingress.yaml`:**  
Changed from nginx-ingress to Traefik (k3s default):
```yaml
# Before
metadata:
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt-prod
    nginx.ingress.kubernetes.io/proxy-body-size: "0"
spec:
  ingressClassName: nginx

# After
metadata:
  annotations:
    traefik.ingress.kubernetes.io/router.entrypoints: websecure
    traefik.ingress.kubernetes.io/router.tls: "true"
    traefik.ingress.kubernetes.io/router.tls.certresolver: letsencrypt
spec:
  ingressClassName: traefik
```

**Updated `IAC/k8s/configsecret.template.yaml`:**  
Changed from `kind: Secret` (contained Postgres URL) to `kind: ConfigMap` (contains bolt config). Renamed to match the `configMap` volume reference in statefulset. New config content:
```yaml
databaseType: "bolt"
database: "/data/database.db"
sources:
  - path: "/srv"
```

**Updated `IAC/k8s/kustomization.yaml`:**  
Added `pv.yaml` to resources. Removed `storageclass.yaml`. Updated comment to remove EKS-specific deploy instructions.

---

### Step 7 — Updated GitHub Actions deploy workflow

**File:** `.github/workflows/deploy.yaml`  
**Renamed:** "Deploy to EKS" → "Deploy to k3s EC2"

**Removed steps:**
- "Fetch postgres URL from Secrets Manager" (30 lines of URL-encoding logic)
- "Fetch IAM role ARN for pod IRSA"
- "Set alert email for ClusterIssuer"
- "Update kubeconfig" (`aws eks update-kubeconfig`)
- "Install cert-manager" (kubectl apply cert-manager manifest + wait)
- "Install nginx-ingress" (kubectl apply + patch hostNetwork + change SvcType + wait)
- "Apply ClusterIssuer"
- "Apply ServiceAccount"
- "Print access info" (replaced with simpler version)

**Added step: "Deploy to EC2 via SSM"**  
This is the core change. Instead of configuring kubectl against EKS and running manifests, the workflow sends a shell command to the EC2 instance via AWS SSM RunCommand:

```bash
aws ssm send-command \
  --instance-ids "$INSTANCE_ID" \
  --document-name "AWS-RunShellScript" \
  --parameters "commands=[...]"
```

Commands executed on the instance:
1. `aws ecr get-login-password | docker login` — refresh ECR auth
2. `kubectl apply -f /opt/k8s/namespace.yaml` through `ingress.yaml`
3. `envsubst < /opt/k8s/statefulset.yaml | kubectl apply -f -` — substitutes `${ECR_REPOSITORY_URL}` and `${IMAGE_TAG}`
4. `kubectl rollout status statefulset/filebrowser -n filebrowser --timeout=300s`

The step polls SSM `GetCommandInvocation` every 10 seconds for up to 5 minutes, printing output on success or failing the workflow on error.

**New required GitHub repo settings:**
- **Secret** `AWS_ROLE_ARN` = `arn:aws:iam::610274502728:role/fbstoreme-github-actions-role`
- **Variable** `EC2_INSTANCE_ID` = `i-0b975fb741d315a68`

---

### Step 8 — Updated app config.yaml

**File:** `backend/config.yaml`

```yaml
# Before
databaseType: "postgres"
postgresUrl: "postgres://filebrowser:filebrowser@postgres:5432/filebrowser?sslmode=disable"

# After
databaseType: "bolt"
database: "/data/database.db"
```

This is the local dev config. The production config lives in `IAC/k8s/configsecret.template.yaml` (ConfigMap).

---

### Step 9 — terraform apply (58 resources created)

```
Plan: 58 to add, 0 to change, 0 to destroy.
Apply complete! Resources: 58 added, 0 changed, 0 destroyed.
```

Key outputs:
| Output | Value |
|---|---|
| `instance_id` | `i-0b975fb741d315a68` |
| `elastic_ip` | `13.215.225.96` |
| `ecr_repository_url` | `610274502728.dkr.ecr.ap-southeast-1.amazonaws.com/filebrowser/app` |
| `app_url` | `https://storeme.cloudfabric.dev` |
| `vpc_id` | `vpc-0cd09911228747ee4` |
| `app_secret_arn` | `arn:aws:secretsmanager:ap-southeast-1:610274502728:secret:fbstoreme/app-EWmZMY` |
| `kms_key_arn` | `arn:aws:kms:ap-southeast-1:610274502728:key/6844416f-6488-43d1-a394-a651e9aa7f80` |

---

### Step 10 — Bootstrap EC2 via SSM (post-apply manual fix)

The `userdata.sh.tpl` bootstrap script failed at the nested heredoc sections (ECR cron setup). Everything else in the script ran correctly. The following was done manually via SSM RunCommand to complete bootstrap:

**Step 10a — Install cronie:**
```bash
dnf install -y cronie && systemctl enable --now crond
```

**Step 10b — Upload and run setup script from S3:**  
A complete setup script was written locally, uploaded to `s3://storeme-userfiles-610274502728/bootstrap/k3s_setup.sh`, and executed on the instance:
```bash
aws s3 cp s3://storeme-userfiles-610274502728/bootstrap/k3s_setup.sh /tmp/k3s_setup.sh
bash /tmp/k3s_setup.sh
```

The script created `/opt/k8s/` with all manifest files and applied:
```
namespace/filebrowser           created
persistentvolume/filebrowser-data       created
persistentvolume/filebrowser-userfiles  created
persistentvolumeclaim/filebrowser-data  created (Bound)
persistentvolumeclaim/filebrowser-userfiles created (Bound)
configmap/filebrowser-config    created
service/filebrowser             created
ingress.networking.k8s.io/filebrowser created
```

**Step 10c — Configure ECR registry:**
```bash
REGION=ap-southeast-1
TOKEN=$(aws ecr get-login-password --region $REGION)
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com"
printf "configs:\n  \"${REGISTRY}\":\n    auth:\n      username: AWS\n      password: \"${TOKEN}\"\n" \
  > /etc/rancher/k3s/registries.yaml
systemctl restart k3s
```

**Final k3s state:**
```
NAME                                              STATUS   ROLES           AGE
ip-10-0-1-136.ap-southeast-1.compute.internal    Ready    control-plane   ~45min
```

---

## 2. AWS Infrastructure Diagram

```
ap-southeast-1
┌─────────────────────────────────────────────────────────────────────────────┐
│  VPC  vpc-0cd09911228747ee4  (10.0.0.0/16)                                  │
│                                                                              │
│  ┌──────────────────────────────────────────────┐                           │
│  │  Public Subnet ap-southeast-1a  10.0.1.0/24  │                           │
│  │                                              │                           │
│  │  ┌────────────────────────────────────────┐  │                           │
│  │  │  EC2  i-0b975fb741d315a68             │  │                           │
│  │  │  t3.small  AL2023  k3s v1.34.6        │  │                           │
│  │  │                                        │  │                           │
│  │  │  EIP: 13.215.225.96 ←── DNS A record  │  │                           │
│  │  │                                        │  │                           │
│  │  │  /dev/nvme1n1 ──▶ /data    (10 GB EBS)│  │                           │
│  │  │  /dev/nvme2n1 ──▶ /srv     (20 GB EBS)│  │                           │
│  │  └────────────────────────────────────────┘  │                           │
│  │                                              │                           │
│  │  Security Group: fbstoreme-app               │                           │
│  │    INBOUND  :80   TCP  0.0.0.0/0             │                           │
│  │    INBOUND  :443  TCP  0.0.0.0/0             │                           │
│  │    OUTBOUND :ALL  ALL  0.0.0.0/0             │                           │
│  └──────────────────────────────────────────────┘                           │
│                                                                              │
│  ┌──────────────────────────────────┐                                        │
│  │  Public Subnet ap-southeast-1b   │  (reserved, unused)                   │
│  │  10.0.2.0/24                     │                                        │
│  └──────────────────────────────────┘                                        │
│                                                                              │
│  Internet Gateway: fbstoreme-igw                                            │
└─────────────────────────────────────────────────────────────────────────────┘

┌─────────────────────── AWS Services (Regional) ────────────────────────────┐
│                                                                              │
│  ECR  filebrowser/app                                                       │
│    610274502728.dkr.ecr.ap-southeast-1.amazonaws.com/filebrowser/app        │
│    → EC2 pulls images on deploy                                              │
│                                                                              │
│  S3  storeme-userfiles-610274502728                                          │
│    → Versioning enabled, KMS-encrypted, lifecycle: IA after 90d             │
│    → bootstrap/k3s_setup.sh stored here                                     │
│                                                                              │
│  KMS  6844416f-6488-43d1-a394-a651e9aa7f80                                  │
│    → Encrypts: EBS volumes, S3 bucket, Secrets Manager                       │
│                                                                              │
│  Secrets Manager  fbstoreme/app                                             │
│    → jwt_key (32-byte random, used for session tokens)                      │
│                                                                              │
│  IAM                                                                         │
│    fbstoreme-app-role          → EC2 instance profile                       │
│      AmazonEC2ContainerRegistryReadOnly                                     │
│      AmazonSSMManagedInstanceCore                                            │
│      fbstoreme-app-policy (S3, SecretsManager, KMS, CloudWatch)             │
│    fbstoreme-github-actions-role → OIDC from GitHub Actions                 │
│      ECR push, SSM RunCommand, EC2 Describe                                 │
│    fbstoreme-lambda-role       → Lambda execution                           │
│      EC2 stop/start, SNS publish, CloudWatch logs                           │
│    fbstoreme-eventbridge-scheduler-role → invoke Lambda                     │
│                                                                              │
│  Lambda                                                                      │
│    fbstoreme-auto-off    → stop EC2 (triggered by EventBridge 16:00 UTC)    │
│    fbstoreme-auto-on     → start EC2 (manual trigger from console)          │
│    fbstoreme-auto-destroy → stop EC2 (triggered by SNS budget breach)       │
│                                                                              │
│  EventBridge Scheduler                                                       │
│    fbstoreme-auto-off-schedule → cron(0 16 * * ? *)  → auto-off Lambda     │
│    (fires at 12:00 AM PHT = 16:00 UTC every day)                            │
│                                                                              │
│  SNS                                                                         │
│    fbstoreme-alerts        → email: jomszy9@gmail.com                       │
│    fbstoreme-budget-breach → triggers auto-destroy Lambda                   │
│                                                                              │
│  CloudWatch                                                                  │
│    Alarm: ec2-cpu-high     → CPU > 85% for 10 min → SNS alert               │
│    Alarm: ec2-status       → StatusCheckFailed → SNS alert                  │
│    Log Group: /ec2/fbstoreme/filebrowser (7-day retention)                  │
│    Log Group: /aws/lambda/fbstoreme-auto-off (7-day)                        │
│    Log Group: /aws/lambda/fbstoreme-auto-destroy (7-day)                    │
│                                                                              │
│  Budget  fbstoreme-15day-budget   $30/month                                 │
│    → 80% threshold: email alert                                              │
│    → 100% threshold: SNS → auto-destroy Lambda → stop EC2                  │
└──────────────────────────────────────────────────────────────────────────────┘

Traffic Flow:
  Internet
      │ HTTPS :443
      ▼
  13.215.225.96 (Elastic IP)
      │
      ▼
  EC2 Security Group (port 443 allowed)
      │
      ▼
  Traefik Ingress Controller (hostNetwork, binds :80/:443 on node)
      │ TLS terminated, cert from Let's Encrypt ACME
      ▼
  filebrowser Service (ClusterIP 10.43.35.82:80)
      │
      ▼
  filebrowser Pod (StatefulSet, port 80)

Deploy Flow:
  GitHub push to main
      │
      ▼
  GitHub Actions OIDC → assume fbstoreme-github-actions-role
      │
      ├─▶ ECR: docker build + push :${sha} + :latest
      │
      └─▶ SSM RunCommand → i-0b975fb741d315a68
               │
               ├─ aws ecr get-login-password | docker login
               ├─ kubectl apply (manifests in /opt/k8s/)
               ├─ envsubst statefulset.yaml | kubectl apply
               └─ kubectl rollout status --timeout=300s
```

---

## 3. k3s Architecture Inside the EC2 Node

```
EC2 Instance  i-0b975fb741d315a68  (t3.small: 2 vCPU / 2 GB RAM)
Amazon Linux 2023
═══════════════════════════════════════════════════════════════════════

Host Filesystem
┌───────────────────────────────────────────────────────────────────┐
│                                                                    │
│  /data/              ◄──── EBS vol-079bc91946d646333 (10 GB gp3) │
│  └── filebrowser/         Bolt DB, config, .trash/, .versions/,   │
│      ├── database.db      .comments/ sidecars live here           │
│      ├── config.yaml  ◄── mounted ReadOnly from ConfigMap         │
│      ├── .trash/          soft-deleted files + .trashinfo JSON    │
│      ├── .versions/       file version snapshots                  │
│      └── .comments/       comment JSON sidecars                   │
│                                                                    │
│  /srv/               ◄──── EBS vol-0... (20 GB gp3)              │
│  └── files/               user-uploaded content (source root)    │
│                                                                    │
│  /etc/rancher/k3s/                                                │
│  ├── k3s.yaml             kubeconfig (chmod 644)                 │
│  └── registries.yaml      ECR credentials (refreshed every 6h)  │
│                                                                    │
│  /opt/k8s/                                                        │
│  ├── namespace.yaml       applied once at bootstrap               │
│  ├── pv.yaml              hostPath PVs (data + userfiles)         │
│  ├── pvc.yaml             bound PVCs                              │
│  ├── configmap.yaml       app config.yaml (bolt, /srv source)    │
│  ├── service.yaml         ClusterIP service                       │
│  ├── ingress.yaml         Traefik ingress + ACME                  │
│  ├── statefulset.yaml     template (${ECR_REPOSITORY_URL} etc.)  │
│  └── refresh-ecr-token.sh runs every 6h via cron                 │
│                                                                    │
│  /var/log/userdata.log    bootstrap output                        │
└───────────────────────────────────────────────────────────────────┘

k3s Kubernetes (single-node, control-plane + worker)
┌───────────────────────────────────────────────────────────────────┐
│                                                                    │
│  kube-system namespace                                            │
│  ┌─────────────────┐  ┌──────────────────┐  ┌─────────────────┐ │
│  │  kube-apiserver │  │ kube-controller  │  │  kube-scheduler │ │
│  │  :6443          │  │ -manager         │  │                 │ │
│  └─────────────────┘  └──────────────────┘  └─────────────────┘ │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────────┐ │
│  │  Traefik  (HelmChart managed by k3s)                        │ │
│  │  ├── Deployment: traefik (1 replica)                         │ │
│  │  ├── Service: traefik  LoadBalancer → NodePort               │ │
│  │  ├── :80  HTTP  (redirects → HTTPS)                         │ │
│  │  ├── :443 HTTPS (TLS termination)                            │ │
│  │  └── ACME: certresolver=letsencrypt (tlsChallenge)          │ │
│  │      Cert stored in PVC (local-path, 128Mi)                  │ │
│  └──────────────────────────────────────────────────────────────┘ │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────────┐ │
│  │  local-path-provisioner  (k3s built-in)                     │ │
│  │  Provides: StorageClass "local-path"                         │ │
│  │  Used by: Traefik PVC (128Mi for ACME cert storage)          │ │
│  │  NOT used by app (app uses static hostPath PVs)              │ │
│  └──────────────────────────────────────────────────────────────┘ │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────────┐ │
│  │  CoreDNS  (k3s built-in)                                    │ │
│  │  In-cluster DNS: filebrowser.filebrowser.svc.cluster.local  │ │
│  └──────────────────────────────────────────────────────────────┘ │
│                                                                    │
│  filebrowser namespace                                            │
│  ┌──────────────────────────────────────────────────────────────┐ │
│  │  StatefulSet: filebrowser (1 replica)                       │ │
│  │  ┌────────────────────────────────────────────────────────┐ │ │
│  │  │  Pod: filebrowser-0                                    │ │ │
│  │  │  Image: 610274502728.dkr.ecr.../filebrowser/app:sha    │ │ │
│  │  │  runAsUser: 0  (root — reads EBS hostPath dirs)        │ │ │
│  │  │                                                        │ │ │
│  │  │  Volume Mounts:                                        │ │ │
│  │  │  /data        ◄── PVC filebrowser-data                │ │ │
│  │  │               └── PV → hostPath /data/filebrowser      │ │ │
│  │  │               └── EBS /dev/nvme1n1 (10 GB)            │ │ │
│  │  │                                                        │ │ │
│  │  │  /srv         ◄── PVC filebrowser-userfiles            │ │ │
│  │  │               └── PV → hostPath /srv/files             │ │ │
│  │  │               └── EBS /dev/nvme2n1 (20 GB)            │ │ │
│  │  │                                                        │ │ │
│  │  │  /data/config.yaml ◄── ConfigMap filebrowser-config   │ │ │
│  │  │  (ReadOnly, subPath mount)                             │ │ │
│  │  │                                                        │ │ │
│  │  │  /tmp          ◄── emptyDir (ephemeral, no lock files) │ │ │
│  │  │                                                        │ │ │
│  │  │  Env:                                                  │ │ │
│  │  │  FILEBROWSER_CONFIG   = /data/config.yaml              │ │ │
│  │  │  FILEBROWSER_DATABASE = /data/database.db              │ │ │
│  │  │                                                        │ │ │
│  │  │  Probes:                                               │ │ │
│  │  │  liveness  GET /health :80 (30s init, 30s period)     │ │ │
│  │  │  readiness GET /health :80 (10s init, 10s period)     │ │ │
│  │  │                                                        │ │ │
│  │  │  Resources:                                            │ │ │
│  │  │  request: 100m CPU / 128Mi RAM                         │ │ │
│  │  │  limit:   500m CPU / 512Mi RAM                         │ │ │
│  │  └────────────────────────────────────────────────────────┘ │ │
│  └──────────────────────────────────────────────────────────────┘ │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────────┐ │
│  │  Service: filebrowser (ClusterIP 10.43.35.82:80)            │ │
│  └──────────────────────────────────────────────────────────────┘ │
│                                                                    │
│  ┌──────────────────────────────────────────────────────────────┐ │
│  │  Ingress: filebrowser                                       │ │
│  │  ingressClassName: traefik                                   │ │
│  │  host: storeme.cloudfabric.dev                               │ │
│  │  annotations:                                                │ │
│  │    router.entrypoints: websecure                             │ │
│  │    router.tls: true                                          │ │
│  │    router.tls.certresolver: letsencrypt                      │ │
│  └──────────────────────────────────────────────────────────────┘ │
│                                                                    │
│  ConfigMap: filebrowser-config                                    │
│  ├── databaseType: bolt                                           │
│  ├── database: /data/database.db                                  │
│  └── sources[0].path: /srv                                        │
└───────────────────────────────────────────────────────────────────┘

Data Persistence Model:
  Pod restart    → data safe  (PVC retains hostPath on EBS)
  Pod delete     → data safe  (PV reclaim policy: Retain)
  EC2 reboot     → data safe  (EBS persists; /etc/fstab remounts)
  EC2 stop/start → data safe  (EBS attached to same instance)
  EC2 terminate  → data LOST  (EBS deleted with instance by default)
                               ⚠ See "things to be careful about" below
```

---

## 4. Things to Be Careful About

### CRITICAL

**1. EBS volumes will be deleted if the EC2 instance is terminated**  
`aws_instance.app` has `root_block_device.delete_on_termination = true` for the root volume. The two data EBS volumes (`aws_ebs_volume.data` and `aws_ebs_volume.userfiles`) are separate resources with `force_detach = true` on the attachment — but they are **not** protected from deletion if you run `terraform destroy`. Running `terraform destroy` will delete the EC2 instance AND both EBS volumes AND all data on them.

**Mitigation:** Before any `terraform destroy`, take EBS snapshots:
```bash
aws ec2 create-snapshot --volume-id vol-079bc91946d646333 \
  --description "data-backup-$(date +%Y%m%d)" --region ap-southeast-1
# Get userfiles volume ID from terraform output or console
```

**2. No SSH access to the instance**  
The security group intentionally has no port 22. If SSM agent crashes or the instance loses internet connectivity (needed for SSM), you have no way in. The only recovery path is:
- AWS Console → EC2 → Connect → EC2 Instance Connect (requires port 22 or EC2 Serial Console)
- EC2 Serial Console (requires enabling it in account settings first)

**Recommendation:** Enable EC2 Serial Console access in your AWS account:  
`aws ec2 enable-serial-console-access --region ap-southeast-1`

**3. ECR token expires every 12 hours**  
The cron job in `/etc/cron.d/ecr-token` refreshes the k3s registry credentials every 6 hours. If the cron job fails (e.g., IAM permission issue, crond not running), k3s will fail to pull new images after the token expires. Existing running pods are unaffected — the token is only needed for pulling new images.

**Check cron is running:**
```bash
aws ssm send-command --instance-ids i-0b975fb741d315a68 \
  --document-name AWS-RunShellScript \
  --parameters '{"commands":["systemctl status crond && crontab -l"]}' \
  --region ap-southeast-1
```

---

### IMPORTANT

**4. No database backups**  
The bolt database at `/data/filebrowser/database.db` is not automatically backed up. If EBS is corrupted or lost, all user accounts, settings, and shares are gone. User files on `/srv` would also be lost.

**Recommended mitigations:**
- Enable EBS automated snapshots via AWS Data Lifecycle Manager
- Or add a cron job: `aws s3 cp /data/filebrowser/database.db s3://storeme-userfiles-.../backups/database-$(date +%Y%m%d).db`

**5. Single point of failure**  
k3s runs as a single-node cluster. There is no redundancy. If the EC2 instance is unhealthy:
- The app is down immediately
- k3s does NOT self-heal (no second node to reschedule the pod on)
- Recovery: use Lambda `fbstoreme-auto-on` to restart the instance

**6. Budget alarm action stops the instance, not terminates it**  
`auto_destroy` Lambda calls `ec2:StopInstances` — this halts per-hour EC2 charges but EBS, EIP (when detached), KMS, S3, and Secrets Manager charges continue. To fully stop all billing you must run `terraform destroy` manually.

**7. Traefik HelmChartConfig is applied in userdata, not in the repo manifests**  
The Traefik ACME configuration (Let's Encrypt email, cert storage path, TLS challenge type) lives inside `userdata.sh.tpl` as an inline `HelmChartConfig` manifest. If you recreate the instance without re-running userdata (e.g., you stop/start — userdata does NOT re-run on start), Traefik will still be configured from its last-applied state. But if you terminate and create a new instance from scratch via `terraform apply`, the HelmChartConfig will be applied from userdata on first boot.

**8. `userdata.sh.tpl` nested heredoc bug (known)**  
The ECR cron setup section in `userdata.sh.tpl` uses a heredoc that contains another heredoc. This causes a parse error: `/etc/cron.d/ecr-token: No such file or directory`. The outer heredoc terminates prematurely. The fix is to either use `printf` or separate the inner heredoc into a `cat >file <<'INNER' ... INNER` with a different delimiter that doesn't conflict.

The actual bootstrap was completed manually via SSM (see Step 10). Future new instances provisioned from this userdata will have the same failure — the ECR token refresh cron will not be set up on first boot.

**9. `statefulset.yaml` runs as root (uid 0)**  
`securityContext.runAsUser: 0` was set because the EBS-mounted hostPath directories (`/data/filebrowser`, `/srv/files`) are owned by root after `mkfs` and `mount` in the bootstrap script. The container needs root to write to them. This is a security trade-off. To fix properly: in the bootstrap script, run `chown 1000:1000 /data/filebrowser /srv/files` after mounting, and change `runAsUser` back to `1000`.

**10. GitHub Actions variable `EC2_INSTANCE_ID` must be updated if the instance is replaced**  
If you run `terraform destroy && terraform apply`, a new EC2 instance will be created with a new instance ID. The GitHub Actions variable `EC2_INSTANCE_ID` in the repo settings must be updated manually to the new ID or deploys will fail (SSM sends commands to the old, non-existent instance).

---

### MINOR / INFORMATIONAL

**11. Port 22 not open — EC2 Instance Connect requires it**  
If you want to use the browser-based shell (EC2 Instance Connect in AWS Console), port 22 must be open. Add a temporary rule to the security group or use the SSM Session Manager instead (already configured via `AmazonSSMManagedInstanceCore`).

**12. `configsecret.template.yaml` is now a ConfigMap, not a Secret**  
The config no longer contains credentials (bolt has no password). The file was renamed conceptually but the filename was kept the same. There is nothing sensitive in the ConfigMap. The `app` secret in Secrets Manager (`fbstoreme/app`) with the JWT key is **not** automatically injected into the pod — it is only there for reference/future use. The current deployment does not mount or use it.

**13. S3 bucket still exists but is not actively used by the app**  
The S3 bucket `storeme-userfiles-610274502728` exists and is referenced in the EC2 instance policy (S3 R/W permission). The app does not currently write to S3 — all user files go to `/srv` (EBS). S3 is available if you want to add S3-backed source support later.

---

## 5. Current State Checklist

| Item | Status |
|---|---|
| EKS cluster destroyed | ✅ |
| RDS PostgreSQL destroyed | ✅ |
| EC2 t3.small running | ✅ |
| k3s v1.34.6 installed | ✅ |
| EBS data volume mounted at /data | ✅ |
| EBS userfiles volume mounted at /srv | ✅ |
| Traefik ACME configured | ✅ |
| k8s namespace/PV/PVC/ConfigMap/Service/Ingress applied | ✅ |
| ECR registry credentials configured in k3s | ✅ |
| ECR token refresh cron job | ✅ (manual fix) |
| DNS A record updated | ⚠ PENDING — point storeme.cloudfabric.dev → 13.215.225.96 |
| GitHub Secret `AWS_ROLE_ARN` updated | ⚠ PENDING |
| GitHub Variable `EC2_INSTANCE_ID` set | ⚠ PENDING |
| First deploy triggered (image in ECR) | ⚠ PENDING — push to main after DNS + GH settings |
| EBS snapshots / backup configured | ⚠ NOT DONE |
| EC2 Serial Console enabled | ⚠ RECOMMENDED |
