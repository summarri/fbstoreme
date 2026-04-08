# Bootstrap Guide — Run This Once Before `terraform init`

Terraform needs an S3 bucket to store state before it can manage anything.
This bucket must be created manually (chicken-and-egg problem).

---

## Step 1 — Prerequisites

Install these tools if not already present:
- [Terraform >= 1.5](https://developer.hashicorp.com/terraform/install)
- [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/install-cliv2.html)
- [kubectl](https://kubernetes.io/docs/tasks/tools/)
- [eksctl](https://eksctl.io/installation/) (optional, useful for cluster debugging)

Configure AWS CLI with your account credentials:
```bash
aws configure
# AWS Access Key ID: <your key>
# AWS Secret Access Key: <your secret>
# Default region name: ap-southeast-1
# Default output format: json
```

---

## Step 2 — Create Terraform State Bucket (one-time)

```bash
aws s3api create-bucket \
  --bucket fbstoreme-terraform-state \
  --region ap-southeast-1 \
  --create-bucket-configuration LocationConstraint=ap-southeast-1

# Enable versioning (recover from accidental state corruption)
aws s3api put-bucket-versioning \
  --bucket fbstoreme-terraform-state \
  --versioning-configuration Status=Enabled

# Block all public access
aws s3api put-public-access-block \
  --bucket fbstoreme-terraform-state \
  --public-access-block-configuration \
    BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```

---

## Step 3 — Configure Variables

```bash
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars and set your alert_email at minimum
```

---

## Step 4 — Initialize Terraform

```bash
cd IAC
terraform init
```

Expected output:
```
Initializing the backend...
Successfully configured the backend "s3"!
Initializing provider plugins...
Terraform has been successfully initialized!
```

---

## Step 5 — Plan (dry run, no changes)

```bash
terraform plan
```

Review the output. You should see ~50 resources to be created.
Estimated cost is ~$45 for 15 days if usage stays at 4hr/day.

---

## Step 6 — Apply

```bash
terraform apply
```

Type `yes` when prompted. Full apply takes ~15 minutes (EKS cluster creation is slow).

**After apply completes, run:**
```bash
terraform output
```

Copy these values — you'll need them for Kubernetes manifests and GitHub Actions:
- `kubeconfig_command` → run it to configure kubectl
- `ecr_repository_url` → used in docker push
- `filebrowser_pod_role_arn` → annotate the K8s service account
- `github_actions_role_arn` → set as secret in GitHub repo

---

## Step 7 — Confirm Budget Alert Email

AWS sends a confirmation email to `alert_email` for the SNS subscription.
**You must click the confirmation link** or budget breach emails won't arrive.

Check your inbox for:
```
Subject: AWS Notification - Subscription Confirmation
From: no-reply@sns.amazonaws.com
```

---

## Step 8 — Confirm kubectl Works

```bash
# Update kubeconfig (use the exact command from terraform output)
aws eks update-kubeconfig --region ap-southeast-1 --name storeme-cluster

# Verify connection
kubectl get nodes
# Node count = 0 (node group starts at 0 — Lambda turns it on)

# Start the node manually (Lambda auto_on)
aws lambda invoke \
  --function-name fbstoreme-auto-on \
  --payload '{}' \
  response.json && cat response.json

# Wait ~3 minutes then:
kubectl get nodes
# Should show 1 node in Ready state
```

---

## Step 9 — Access the App (NodePort)

During the 15-day EKS learning phase there is no ALB.
Access the app directly via the EC2 node's public IP.

```bash
# Get node public IP
kubectl get nodes -o wide
# Look for EXTERNAL-IP column

# App is available at:
http://<EXTERNAL-IP>:30080
```

---

## Teardown (After 15 Days)

To delete ALL infrastructure and stop all charges:

```bash
terraform destroy
```

Type `yes` when prompted.
This will delete: EKS cluster, RDS, S3 bucket (and all files!), ECR, VPC, all IAM roles.

> ⚠️ S3 bucket deletion will fail if it contains files.
> Empty it first: `aws s3 rm s3://storeme-userfiles-ACCOUNT_ID --recursive`

---

## Lambda Quick Reference

| Function | Purpose | How to trigger |
|---|---|---|
| `fbstoreme-auto-on` | Start RDS + scale EKS to 1 | AWS Console → Lambda → Test |
| `fbstoreme-auto-off` | Stop RDS + scale EKS to 0 | AWS Console → Lambda → Test (or wait for midnight) |
| `fbstoreme-auto-destroy` | Emergency stop on budget breach | Auto-triggered by SNS budget alarm |

To invoke from CLI:
```bash
# Turn on
aws lambda invoke --function-name fbstoreme-auto-on --payload '{}' out.json

# Turn off
aws lambda invoke --function-name fbstoreme-auto-off --payload '{}' out.json
```

---

## File Structure

```
IAC/
├── main.tf               # Provider, backend, data sources
├── variables.tf          # All input variables with defaults
├── vpc.tf                # VPC, subnets, IGW, security groups
├── eks.tf                # EKS cluster, node group, OIDC provider, add-ons
├── iam.tf                # All IAM roles (EKS, node, pod IRSA, GitHub, Lambda)
├── ecr.tf                # ECR repository + lifecycle policy
├── kms.tf                # KMS CMK for encryption
├── rds.tf                # RDS PostgreSQL instance
├── s3.tf                 # User files bucket + state bucket reference
├── secrets.tf            # Secrets Manager (DB password, JWT key)
├── cloudwatch.tf         # Log groups, alarms, SNS alerts topic
├── budget.tf             # AWS Budget ($45 cap) + breach SNS topic
├── lambda.tf             # Lambda function resources + permissions
├── eventbridge.tf        # EventBridge Scheduler for auto-off at midnight PH
├── outputs.tf            # All useful output values
├── terraform.tfvars.example  # Template — copy to terraform.tfvars
├── .gitignore            # Excludes tfvars, .terraform/, zip files
├── BOOTSTRAP.md          # This file
└── lambda/
    ├── auto_on.py        # Start EKS + RDS
    ├── auto_off.py       # Stop EKS + RDS (scheduled + manual)
    └── auto_destroy.py   # Emergency stop on budget breach
```
