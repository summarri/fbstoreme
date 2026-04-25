#!/bin/bash
set -euo pipefail
exec > >(tee /var/log/userdata.log | logger -t userdata) 2>&1

echo "=== StoreMe k3s bootstrap starting ==="

# ─── System packages ────────────────────────────────────────────────────────
dnf update -y
dnf install -y aws-cli jq ec2-hibinit-agent
systemctl enable hibinit-agent || true

# ─── Mount EBS volumes ───────────────────────────────────────────────────────
# Wait for EBS volumes to appear (they can lag a few seconds after attach)
for dev in /dev/nvme1n1 /dev/nvme2n1; do
  for i in $(seq 1 30); do
    [ -b "$dev" ] && break
    sleep 2
  done
done

# /data — bolt database, config, sidecars (.trash, .versions, .comments)
if ! blkid /dev/nvme1n1 | grep -q ext4; then
  mkfs.ext4 -F /dev/nvme1n1
fi
mkdir -p /data
mount /dev/nvme1n1 /data
echo '/dev/nvme1n1 /data ext4 defaults,nofail 0 2' >> /etc/fstab

# /srv — user-uploaded files
if ! blkid /dev/nvme2n1 | grep -q ext4; then
  mkfs.ext4 -F /dev/nvme2n1
fi
mkdir -p /srv
mount /dev/nvme2n1 /srv
echo '/dev/nvme2n1 /srv ext4 defaults,nofail 0 2' >> /etc/fstab

# Directories the container needs
mkdir -p /data/filebrowser /srv/files
chmod 755 /data /srv

# ─── Install k3s (Traefik enabled for ingress + ACME) ───────────────────────
curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="server \
  --write-kubeconfig-mode=644" sh -

# Wait for k3s to be ready
until kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml get nodes 2>/dev/null | grep -q ' Ready'; do
  sleep 3
done
echo "k3s node is Ready"

# ─── Configure Traefik for HTTPS + Let's Encrypt ────────────────────────────
# Patch Traefik HelmChart values so it handles ACME certs natively
kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f - <<'EOF'
apiVersion: helm.cattle.io/v1
kind: HelmChartConfig
metadata:
  name: traefik
  namespace: kube-system
spec:
  valuesContent: |-
    additionalArguments:
      - "--certificatesresolvers.letsencrypt.acme.email=jomszy9@gmail.com"
      - "--certificatesresolvers.letsencrypt.acme.storage=/data/acme.json"
      - "--certificatesresolvers.letsencrypt.acme.tlschallenge=true"
    persistence:
      enabled: true
      storageClass: local-path
      size: 128Mi
    ports:
      web:
        redirectTo:
          port: websecure
      websecure:
        tls:
          certResolver: letsencrypt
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
kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f /opt/k8s/pv.yaml
kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f /opt/k8s/pvc.yaml
kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f /opt/k8s/service.yaml
kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml apply -f /opt/k8s/ingress.yaml

echo "=== Bootstrap complete. Deploy app with: /opt/k8s/deploy.sh <IMAGE> ==="
