#!/bin/bash
# Bootstrap continuation — run on the EC2 instance after k3s is installed.
# Usage: upload to S3, then run via SSM:
#   aws s3 cp IAC/bootstrap-continue.sh s3://storeme-userfiles-610274502728/bootstrap/bootstrap-continue.sh
#   aws ssm send-command --instance-ids <ID> --document-name AWS-RunShellScript \
#     --parameters '{"commands":["aws s3 cp s3://storeme-userfiles-610274502728/bootstrap/bootstrap-continue.sh /tmp/bootstrap-continue.sh && bash /tmp/bootstrap-continue.sh"]}'
set -euo pipefail
exec >> /var/log/userdata.log 2>&1

AWS_REGION="ap-southeast-1"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ECR_REGISTRY="${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
DOMAIN="storeme.cloudfabric.dev"
KUBECONFIG=/etc/rancher/k3s/k3s.yaml

echo "=== Bootstrap continuation starting $(date) ==="

# ── Install k3s (skip if already installed) ──────────────────────────────────
# Uncomment if running on a fresh instance where k3s has not been installed yet.
# curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="server --write-kubeconfig-mode=644" sh -

# ── Wait for k3s ─────────────────────────────────────────────────────────────
echo "Waiting for k3s node Ready..."
until kubectl --kubeconfig $KUBECONFIG get nodes 2>/dev/null | grep -q ' Ready'; do
  sleep 5
done
echo "k3s is Ready."

# ── Traefik ACME (Let's Encrypt) ─────────────────────────────────────────────
echo "Applying Traefik HelmChartConfig..."
kubectl --kubeconfig $KUBECONFIG apply -f - <<'TRAEFIK'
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
TRAEFIK

# ── ECR credential helper + cronie ───────────────────────────────────────────
echo "Installing amazon-ecr-credential-helper and cronie..."
dnf install -y amazon-ecr-credential-helper cronie
systemctl enable --now crond

mkdir -p /root/.docker
cat > /root/.docker/config.json <<DOCKERCFG
{
  "credHelpers": {
    "${ECR_REGISTRY}": "ecr-login"
  }
}
DOCKERCFG

# ── k3s registries.yaml (ECR auth) ───────────────────────────────────────────
echo "Configuring ECR credentials for k3s..."
ECR_TOKEN=$(aws ecr get-login-password --region $AWS_REGION)
mkdir -p /etc/rancher/k3s
printf 'configs:\n  "%s":\n    auth:\n      username: AWS\n      password: "%s"\n' \
  "$ECR_REGISTRY" "$ECR_TOKEN" > /etc/rancher/k3s/registries.yaml

# ── ECR token refresh script (runs every 6h via cron) ────────────────────────
echo "Setting up ECR token refresh cron..."
mkdir -p /opt/k8s
cat > /opt/k8s/refresh-ecr-token.sh <<'REFRESHSCRIPT'
#!/bin/bash
REGION="ap-southeast-1"
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com"
TOKEN=$(aws ecr get-login-password --region $REGION)
printf 'configs:\n  "%s":\n    auth:\n      username: AWS\n      password: "%s"\n' \
  "$REGISTRY" "$TOKEN" > /etc/rancher/k3s/registries.yaml
systemctl restart k3s
echo "ECR token refreshed at $(date)"
REFRESHSCRIPT
chmod +x /opt/k8s/refresh-ecr-token.sh
echo "0 */6 * * * root /opt/k8s/refresh-ecr-token.sh >> /var/log/ecr-refresh.log 2>&1" \
  > /etc/cron.d/ecr-token

# ── k8s manifests ─────────────────────────────────────────────────────────────
echo "Writing k8s manifests to /opt/k8s/..."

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

cat > /opt/k8s/configsecret.template.yaml <<'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  name: filebrowser-config
  namespace: filebrowser
data:
  config.yaml: |
    server:
      port: 80
      baseURL: "/"
      logging:
        - levels: "info|warning|error"
      databaseType: "bolt"
      database: "/data/database.db"
      sources:
        - path: "/srv"
          name: "Files"
          config:
            createUserDir: true
            defaultUserScope: "/"
    auth:
      methods:
        password:
          enabled: true
          signup: true
    userDefaults:
      darkMode: true
      viewMode: "normal"
      preview:
        image: true
        video: true
        audio: true
      permissions:
        modify: true
        share: true
        download: true
        create: true
        delete: true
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

# Ingress — domain substituted here (not a CI/CD template)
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
    - host: ${DOMAIN}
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

# StatefulSet template — ECR_REPOSITORY_URL and IMAGE_TAG substituted by CI/CD
cat > /opt/k8s/statefulset.yaml <<'EOF'
# ${ECR_REPOSITORY_URL} and ${IMAGE_TAG} are substituted by CI/CD before apply.
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: filebrowser
  namespace: filebrowser
  labels:
    app: filebrowser
spec:
  replicas: 1
  selector:
    matchLabels:
      app: filebrowser
  serviceName: filebrowser
  template:
    metadata:
      labels:
        app: filebrowser
    spec:
      securityContext:
        runAsUser: 0
        fsGroup: 0
      containers:
        - name: filebrowser
          image: ${ECR_REPOSITORY_URL}:${IMAGE_TAG}
          ports:
            - name: http
              containerPort: 80
              protocol: TCP
          env:
            - name: FILEBROWSER_CONFIG
              value: /data/config.yaml
            - name: FILEBROWSER_DATABASE
              value: /data/database.db
          volumeMounts:
            - name: data
              mountPath: /data
            - name: userfiles
              mountPath: /srv
            - name: config
              mountPath: /data/config.yaml
              subPath: config.yaml
              readOnly: true
            - name: tmp
              mountPath: /tmp
          resources:
            requests:
              cpu: 100m
              memory: 128Mi
            limits:
              cpu: 500m
              memory: 512Mi
          livenessProbe:
            httpGet:
              path: /health
              port: 80
            initialDelaySeconds: 30
            periodSeconds: 30
            failureThreshold: 3
          readinessProbe:
            httpGet:
              path: /health
              port: 80
            initialDelaySeconds: 10
            periodSeconds: 10
            failureThreshold: 3
      volumes:
        - name: data
          persistentVolumeClaim:
            claimName: filebrowser-data
        - name: userfiles
          persistentVolumeClaim:
            claimName: filebrowser-userfiles
        - name: config
          configMap:
            name: filebrowser-config
        - name: tmp
          emptyDir: {}
EOF

# ── Apply manifests ───────────────────────────────────────────────────────────
echo "Applying k8s manifests..."
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

kubectl apply -f /opt/k8s/namespace.yaml
kubectl apply -f /opt/k8s/pv.yaml
kubectl apply -f /opt/k8s/pvc.yaml
kubectl apply -f /opt/k8s/configsecret.template.yaml
kubectl apply -f /opt/k8s/service.yaml
kubectl apply -f /opt/k8s/ingress.yaml

# ── Restart k3s to pick up registries.yaml ───────────────────────────────────
echo "Restarting k3s to load ECR registry config..."
systemctl restart k3s
until kubectl --kubeconfig $KUBECONFIG get nodes 2>/dev/null | grep -q ' Ready'; do
  sleep 5
done

echo ""
echo "=== Bootstrap continuation complete $(date) ==="
echo "Next step: push to main branch to trigger first deploy via GitHub Actions."
kubectl --kubeconfig $KUBECONFIG get all -n filebrowser
