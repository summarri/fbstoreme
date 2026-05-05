#!/bin/bash
set -euo pipefail
exec > >(tee /var/log/userdata.log | logger -t userdata) 2>&1

echo "=== StoreMe k3s bootstrap starting ==="

# ─── System packages ────────────────────────────────────────────────────────
dnf update -y
dnf install -y aws-cli jq cronie ec2-hibinit-agent
systemctl enable --now crond
systemctl enable hibinit-agent
systemctl start hibinit-agent || true
grep -q '^/swap' /etc/fstab || echo '/swap swap swap defaults 0 0' >> /etc/fstab
swapon /swap 2>/dev/null || true

# ─── EBS mount service [S4] ──────────────────────────────────────────────────
# Script is stored in S3 (uploaded by Terraform). Downloads to root filesystem
# so it is available before EBS volumes are mounted.
aws s3 cp "s3://${s3_userfiles_bucket}/bootstrap/scripts/ebs-mount.sh" \
  /usr/local/bin/ebs-mount.sh
chmod +x /usr/local/bin/ebs-mount.sh

cat > /etc/systemd/system/ebs-mount.service <<'UNIT'
[Unit]
Description=Mount StoreMe EBS data volumes before k3s
DefaultDependencies=no
Before=k3s.service
After=network.target cloud-init.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/ebs-mount.sh
RemainAfterExit=yes
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable ebs-mount.service
systemctl start ebs-mount.service

# ─── Install k3s (Traefik enabled) ──────────────────────────────────────────
curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="server \
  --write-kubeconfig-mode=644" sh -

# Wait for k3s to be ready
until kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml get nodes 2>/dev/null | grep -q ' Ready'; do
  sleep 3
done
echo "k3s node is Ready"

# ─── Configure Traefik for HTTPS + Let's Encrypt ────────────────────────────
# Patch Traefik HelmChart values so it handles ACME certs natively
# [S5] Traefik serves HTTP only on both entrypoints.
# Cloudflare Origin Certificate + Full (strict) SSL handles TLS at the edge.
# No ACME, no DNS tokens, no renewal. The Origin cert is mounted from a K8s
# secret (created below) and referenced by the websecure entrypoint.
kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f - <<'EOF'
apiVersion: helm.cattle.io/v1
kind: HelmChartConfig
metadata:
  name: traefik
  namespace: kube-system
spec:
  valuesContent: |-
    persistence:
      enabled: false
    ports:
      web:
        expose:
          default: true
      websecure:
        expose:
          default: true
        tls:
          enabled: true
          options: ""
          certResolver: ""
          domains: []
    additionalArguments:
      - "--providers.kubernetescrd.allowCrossNamespace=true"
EOF

# ─── Install cert-manager (used by ClusterIssuer for ingress TLS) ───────────
# We use Traefik's built-in ACME (above), so cert-manager is NOT needed.
# Traefik handles TLS termination and certificate renewal automatically.

# ─── ECR credential helper ──────────────────────────────────────────────────
dnf install -y amazon-ecr-credential-helper

mkdir -p /root/.docker
cat > /root/.docker/config.json <<EOF
{
  "credHelpers": {
    "${ecr_registry}": "ecr-login"
  }
}
EOF

# Also configure for the k3s containerd runtime
mkdir -p /etc/rancher/k3s
cat > /etc/rancher/k3s/registries.yaml <<EOF
configs:
  "${ecr_registry}":
    auth:
      username: AWS
      password: "$(aws ecr get-login-password --region ${aws_region})"
EOF

# Refresh ECR token every 6h via cron (tokens expire after 12h)
# Write a refresh script that cron invokes — simpler than inline heredocs
cat > /usr/local/bin/refresh-ecr-token.sh <<SCRIPT
#!/bin/bash
set -euo pipefail
REGION="${aws_region}"
REGISTRY="${ecr_registry}"
ECR_PW=\$(aws ecr get-login-password --region "\$REGION")
cat > /etc/rancher/k3s/registries.yaml <<YAML
configs:
  "\$REGISTRY":
    auth:
      username: AWS
      password: "\$ECR_PW"
YAML
systemctl restart k3s
SCRIPT
chmod +x /usr/local/bin/refresh-ecr-token.sh

echo "0 */6 * * * root /usr/local/bin/refresh-ecr-token.sh >> /var/log/ecr-token-refresh.log 2>&1" \
  > /etc/cron.d/ecr-token

# ─── Apply k8s manifests ─────────────────────────────────────────────────────
# The manifests are baked into the Terraform templatefile substitution below
# and stored on-disk so CI/CD can re-apply without an AMI rebuild.
mkdir -p /opt/k8s

cat > /opt/k8s/namespace.yaml <<'EOF'
apiVersion: v1
kind: Namespace
metadata:
  name: filebrowser
EOF

cat > /opt/k8s/pv.yaml <<'EOF'
apiVersion: v1
kind: PersistentVolume
metadata:
  name: filebrowser-data
spec:
  storageClassName: ""
  capacity:
    storage: 8Gi
  accessModes: [ReadWriteOnce]
  persistentVolumeReclaimPolicy: Retain
  hostPath:
    path: /data/filebrowser
---
apiVersion: v1
kind: PersistentVolume
metadata:
  name: filebrowser-userfiles
spec:
  storageClassName: ""
  capacity:
    storage: 18Gi
  accessModes: [ReadWriteOnce]
  persistentVolumeReclaimPolicy: Retain
  hostPath:
    path: /srv/files
EOF

cat > /opt/k8s/pvc.yaml <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: filebrowser-data
  namespace: filebrowser
spec:
  storageClassName: ""
  volumeName: filebrowser-data
  accessModes: [ReadWriteOnce]
  resources:
    requests:
      storage: 8Gi
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: filebrowser-userfiles
  namespace: filebrowser
spec:
  storageClassName: ""
  volumeName: filebrowser-userfiles
  accessModes: [ReadWriteOnce]
  resources:
    requests:
      storage: 18Gi
EOF

cat > /opt/k8s/service.yaml <<'EOF'
apiVersion: v1
kind: Service
metadata:
  name: filebrowser
  namespace: filebrowser
spec:
  selector:
    app: filebrowser
  ports:
    - name: http
      port: 80
      targetPort: 80
  type: ClusterIP
EOF

cat > /opt/k8s/ingress.yaml <<EOF
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: filebrowser
  namespace: filebrowser
  annotations:
    traefik.ingress.kubernetes.io/router.entrypoints: websecure
    traefik.ingress.kubernetes.io/router.tls: "true"
    traefik.ingress.kubernetes.io/router.tls.certresolver: letsencrypt
spec:
  ingressClassName: traefik
  rules:
    - host: ${domain}
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: filebrowser
                port:
                  number: 80
EOF

# Config — bolt database, /srv source
cat > /opt/k8s/config.yaml <<'EOF'
server:
  port: 80
  baseURL: "/"
  logging:
    - levels: "info|warning|error"
  databaseType: "bolt"
  database: "/data/database.db"
  sources:
    - path: "/srv"
userDefaults:
  darkMode: true
  viewMode: "normal"
  permissions:
    modify: true
    delete: true
    create: true
    share: true
    download: true
EOF

kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f /opt/k8s/namespace.yaml

# ─── Create filebrowser-secrets from Secrets Manager ──────────────────────────
# Reads the JWT key (set by Terraform) and injects it as a K8s Secret.
# The filebrowser container reads it via FB_KEY env var so the Worker can
# validate session tokens offline using the same shared secret.
JWT_KEY=$(aws secretsmanager get-secret-value \
  --secret-id "${project}/app" \
  --region "${aws_region}" \
  --query 'SecretString' --output text | jq -r '.jwt_key')

kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml create secret generic filebrowser-secrets \
  --from-literal=jwt_key="$JWT_KEY" \
  --namespace filebrowser \
  --dry-run=client -o yaml | \
  kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f -

# ─── Install rclone (used by pre-shutdown.sh to sync snapshot to R2) ──────────
curl -fsSL https://rclone.org/install.sh | bash
mkdir -p /opt/k8s/scripts

kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f /opt/k8s/pv.yaml
kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f /opt/k8s/pvc.yaml
kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f /opt/k8s/service.yaml
kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f /opt/k8s/ingress.yaml

# ─── Create traefik-cloudflare secret (DNS-01 challenge token) ───────────────
# Traefik reads CF_DNS_API_TOKEN from this secret to create/delete TXT records
# in Cloudflare DNS during Let's Encrypt certificate issuance and renewal.
CF_DNS_TOKEN=$(aws secretsmanager get-secret-value \
  --secret-id "${project}/cloudflare" \
  --region "${aws_region}" \
  --query 'SecretString' --output text | jq -r '.dns_token // empty')

if [[ -n "$CF_DNS_TOKEN" ]]; then
  kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml create secret generic traefik-cloudflare \
    --from-literal=cf_dns_token="$CF_DNS_TOKEN" \
    --namespace kube-system \
    --dry-run=client -o yaml | \
    kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f -
  echo "traefik-cloudflare secret created."
else
  echo "WARNING: dns_token not found in ${project}/cloudflare — Traefik DNS-01 challenge will fail."
fi

# ─── Write Cloudflare credentials to data volume ────────────────────────────
# Credentials are needed by pre-shutdown.sh (in the container) and post-boot.sh
# (on the host). They're stored in Secrets Manager and written to /data so both
# scripts can read them without an IAM call at runtime.
CF_CREDS=$(aws secretsmanager get-secret-value \
  --secret-id "${project}/cloudflare" \
  --region "${aws_region}" \
  --query 'SecretString' --output text 2>/dev/null || echo '{}')

echo "$CF_CREDS" | jq -r '.r2_token      // empty' > /data/cloudflare-r2-token
echo "$CF_CREDS" | jq -r '.account_id    // empty' > /data/cloudflare-account-id
# JWT secret is the same key filebrowser uses — already in the app secret.
aws secretsmanager get-secret-value \
  --secret-id "${project}/app" \
  --region "${aws_region}" \
  --query 'SecretString' --output text | jq -r '.jwt_key' > /data/cloudflare-jwt-secret
chmod 600 /data/cloudflare-r2-token /data/cloudflare-account-id /data/cloudflare-jwt-secret

# ─── Deploy lifecycle scripts from S3 ────────────────────────────────────────
# Scripts are uploaded to S3 by Terraform (aws_s3_object). Downloading here
# keeps userdata well under the 16 KB EC2 limit.
mkdir -p /opt/k8s/scripts
aws s3 cp "s3://${s3_userfiles_bucket}/bootstrap/scripts/pre-shutdown.sh" /opt/k8s/scripts/pre-shutdown.sh
aws s3 cp "s3://${s3_userfiles_bucket}/bootstrap/scripts/post-boot.sh"    /opt/k8s/scripts/post-boot.sh
chmod +x /opt/k8s/scripts/pre-shutdown.sh /opt/k8s/scripts/post-boot.sh

cat > /usr/local/bin/post-boot.sh <<'POSTBOOT'
#!/bin/bash
exec /opt/k8s/scripts/post-boot.sh >> /var/log/post-boot.log 2>&1
POSTBOOT
chmod +x /usr/local/bin/post-boot.sh


cat > /etc/systemd/system/storeme-post-boot.service <<'UNIT'
[Unit]
Description=StoreMe post-boot: drain Cloudflare write queue after filebrowser is ready
After=network-online.target k3s.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/post-boot.sh
RemainAfterExit=no
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable storeme-post-boot.service
systemctl start storeme-post-boot.service &

echo "=== Bootstrap complete. Deploy app with: /opt/k8s/deploy.sh <IMAGE> ==="
