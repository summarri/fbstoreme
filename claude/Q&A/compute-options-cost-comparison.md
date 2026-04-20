# Compute Options Cost Comparison
# FileBrowser StoreMe — 4 hours/day, ap-southeast-1

## The 4 Options

| Option | Control Plane | Worker Compute | K8s? |
|---|---|---|---|
| A — EKS + EC2 nodes | AWS managed ($0.10/hr, 24/7) | EC2 (stoppable) | Yes |
| B — ECS Fargate | AWS managed (free) | Fargate tasks (pay per run) | No |
| C — ECS + EC2 | AWS managed (free) | EC2 (stoppable) | No |
| D — Self-managed K8s on EC2 | EC2 master node (24/7) | EC2 worker (stoppable) | Yes |

---

## What Runs 24/7 Regardless (all options share this)

These cannot be stopped without breaking connectivity or the setup.

| Service | Monthly | Why always-on |
|---|---|---|
| NAT Gateway | $32.40 | Private subnet outbound access |
| ALB | $16.43 | Entry point for HTTPS traffic |
| RDS storage (even when stopped) | $2.30 | Storage billed when stopped |
| EBS 10GB | $0.80 | Attached to pod/task |
| S3 100GB | $2.56 | Object storage |
| ECR 5GB | $0.50 | Image storage |
| Secrets Manager (2) | $0.80 | Flat fee |
| KMS (1 CMK) | $1.00 | Flat fee |
| CloudWatch | $5.00 | Logs always flowing |
| **Shared floor** | **$61.79/mo** | |

> This $61.79/mo is unavoidable across ALL four options.
> The difference between options is only in the compute layer above this floor.

---

## Option A — EKS + EC2 Nodes (current plan)

```
Always-on floor:           $61.79/mo
+ EKS control plane:       $72.00/mo  ← 24/7, cannot stop
+ EC2 t3.large (120hr):    $9.96/mo   ← only 4hr/day
+ RDS instance (120hr):    $2.52/mo   ← only 4hr/day
────────────────────────────────────
Total:                    $146.27/mo  ($4.88/day)
```

| | |
|---|---|
| **Monthly** | **$146/mo** |
| **Daily** | **$4.88/day** |
| **Cost per active hour** | **$1.22/hr** |
| **% of cost while idle** | **82% ($120/mo)** |

---

## Option B — ECS Fargate (pay-per-run)

No control plane fee. Fargate charges only while the task is running.
Fargate pricing: vCPU $0.04048/hr + memory $0.004445/GB/hr
Config: 2 vCPU, 4GB RAM (sufficient for single pod)

```
Always-on floor:           $61.79/mo
+ Fargate vCPU (120hr):    $9.72/mo   ← 2 vCPU × $0.04048 × 120
+ Fargate memory (120hr):  $2.13/mo   ← 4GB × $0.004445 × 120
+ RDS instance (120hr):    $2.52/mo   ← only 4hr/day
────────────────────────────────────
Total:                     $76.16/mo  ($2.54/day)
```

| | |
|---|---|
| **Monthly** | **$76/mo** |
| **Daily** | **$2.54/day** |
| **Cost per active hour** | **$0.63/hr** |
| **% of cost while idle** | **81% ($61.79/mo)** |
| **Saving vs EKS** | **$70/mo** |

---

## Option C — ECS + EC2 Launch Type

AWS manages ECS scheduling for free. You bring your own EC2 instance.
EC2 only charged when running — stop it when app is idle.

```
Always-on floor:           $61.79/mo
+ EC2 t3.large (120hr):    $9.96/mo   ← $0.083/hr × 120hr
+ RDS instance (120hr):    $2.52/mo   ← only 4hr/day
────────────────────────────────────
Total:                     $74.27/mo  ($2.48/day)
```

| | |
|---|---|
| **Monthly** | **$74/mo** |
| **Daily** | **$2.48/day** |
| **Cost per active hour** | **$0.62/hr** |
| **% of cost while idle** | **83% ($61.79/mo)** |
| **Saving vs EKS** | **$72/mo** |

---

## Option D — Self-Managed K8s on EC2

No EKS fee, but you must run your own Kubernetes control plane (master node).
The master node must run 24/7 — turning it off breaks the cluster.

Control plane requires at minimum:
- etcd (stores cluster state)
- kube-apiserver
- kube-controller-manager
- kube-scheduler

Smallest viable master: `t3.small` (2 vCPU, 2GB RAM)

```
Always-on floor:            $61.79/mo
+ EC2 t3.small master:      $18.72/mo  ← 24/7, CANNOT stop ($0.026/hr × 720)
+ EC2 t3.large worker:       $9.96/mo  ← only 4hr/day
+ RDS instance (120hr):      $2.52/mo  ← only 4hr/day
────────────────────────────────────
Total:                      $92.99/mo  ($3.10/day)
```

| | |
|---|---|
| **Monthly** | **$93/mo** |
| **Daily** | **$3.10/day** |
| **Cost per active hour** | **$0.78/hr** |
| **% of cost while idle** | **87% ($80.51/mo)** |
| **Saving vs EKS** | **$53/mo** |
| **Operational burden** | **High** — you manage K8s upgrades, etcd backups, master HA |

> **Hidden cost**: Self-managed K8s requires significant operational effort.
> etcd corruption = cluster down. Master node failure = cluster down.
> AWS does not provide support for self-managed K8s issues.

---

## Full Comparison Table

| | EKS + EC2 | ECS Fargate | ECS + EC2 | Self-managed K8s |
|---|---|---|---|---|
| **Monthly cost** | $146 | $76 | **$74** | $93 |
| **Daily cost** | $4.88 | $2.54 | **$2.48** | $3.10 |
| **Cost/active hour** | $1.22 | $0.63 | **$0.62** | $0.78 |
| **Idle monthly cost** | $120 | $62 | **$62** | $81 |
| **Saving vs EKS** | — | $70/mo | **$72/mo** | $53/mo |
| **K8s compatible** | Yes | No | No | Yes |
| **Operational effort** | Low | **Lowest** | Low | High |
| **Scale to zero** | Partial | Full | Full | Partial |
| **AWS support** | Full | Full | Full | Limited |
| **Upgrade burden** | Low (managed) | None | None | **High** |

---

## Cost Visualized Per Day

```
EKS + EC2          ████████████████████████  $4.88/day
Self-managed K8s   ████████████████          $3.10/day
ECS Fargate        █████████████             $2.54/day
ECS + EC2          █████████████             $2.48/day
```

---

## Recommendation for 4hr/day Usage

### Winner: ECS + EC2 at $74/mo ($2.48/day)

Narrowly beats ECS Fargate ($2/mo cheaper) while giving you a predictable
EC2 instance size. Choose between them based on:

| | ECS + EC2 | ECS Fargate |
|---|---|---|
| Cost | $74/mo ✓ | $76/mo |
| Cold start time | ~2 min (EC2 boot) | ~30 sec (Fargate) |
| Right-sizing | Manual (you pick t3.large) | Flexible (set CPU/RAM) |
| Spot instance eligible | Yes (save extra ~70%) | Yes (Fargate Spot) |

### If you want to stay on Kubernetes: ECS is not K8s

ECS and K8s are different orchestrators. If you need:
- Kubernetes-native tooling (Helm, kubectl, K8s RBAC)
- Future multi-service K8s cluster sharing the control plane cost
→ Use **EKS** and accept the $72/mo floor

If FileBrowser is the only workload and K8s is not a requirement:
→ Use **ECS + EC2** or **ECS Fargate**

---

## Bonus: Fargate Spot (Biggest Possible Saving)

Fargate Spot uses spare AWS capacity at 70% discount.
Acceptable for a 4hr/day internal tool — interruptions are rare and brief.

```
Fargate Spot pricing: ~70% off Fargate on-demand
Fargate on-demand:    $11.85/mo (compute only)
Fargate Spot:         ~$3.56/mo (compute only)

Total with Spot:      $61.79 (floor) + $3.56 + $2.52 (RDS) = $67.87/mo
```

| | Monthly | Daily |
|---|---|---|
| ECS Fargate Spot | **$68/mo** | **$2.27/day** |

> Risk: Task can be interrupted with 2-minute warning. For a 4hr internal
> tool this is acceptable. In-progress file uploads would be interrupted.
> Mitigation: use Fargate Spot with a fallback to on-demand in the task definition.

---

## Final Ranking (4hr/day, ap-southeast-1)

| Rank | Option | Monthly | Daily | Trade-off |
|---|---|---|---|---|
| 1 | ECS Fargate Spot | $68 | $2.27 | Rare interruptions possible |
| 2 | ECS + EC2 | $74 | $2.48 | Best balance |
| 3 | ECS Fargate | $76 | $2.54 | Slightly pricier than EC2 |
| 4 | Self-managed K8s | $93 | $3.10 | High ops burden |
| 5 | EKS + EC2 | $146 | $4.88 | Most expensive for 4hr/day |
