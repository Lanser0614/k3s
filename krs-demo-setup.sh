#!/usr/bin/env bash
set -euo pipefail

# ============================================================
#  K3s + Kubernetes Dashboard v2.7.0 + Demo Nginx
#  Полный setup для knowledge sharing
#  Запуск:  chmod +x k8s-demo-setup.sh && ./k8s-demo-setup.sh
# ============================================================

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }

# ---------- проверка root ----------
if [[ $EUID -ne 0 ]]; then
  echo "Запусти от root:  sudo ./k8s-demo-setup.sh"
  exit 1
fi

# ---------- переменные ----------
HOSTNAME="k8s-demo"
DASHBOARD_NS="kubernetes-dashboard"
DASHBOARD_MANIFEST="https://raw.githubusercontent.com/kubernetes/dashboard/v2.7.0/aio/deploy/recommended.yaml"
DEMO_DEPLOY="demo-nginx"
DEMO_REPLICAS=3

# ============================================================
# 1. Обновление системы
# ============================================================
info "Обновляю систему..."
apt update && apt upgrade -y
apt install -y curl ca-certificates gnupg

# ============================================================
# 2. Hostname
# ============================================================
info "Устанавливаю hostname → ${HOSTNAME}"
hostnamectl set-hostname "${HOSTNAME}"

# ============================================================
# 3. Firewall (UFW) — если установлен
# ============================================================
if command -v ufw &>/dev/null; then
  info "Настраиваю UFW..."
  ufw allow 22/tcp
  ufw allow 80/tcp
  ufw allow 443/tcp
  ufw allow 6443/tcp
  ufw allow 8443/tcp
  ufw --force enable
  ufw status
else
  warn "UFW не найден — пропускаю настройку firewall"
fi

# ============================================================
# 4. Установка K3s
# ============================================================
info "Устанавливаю K3s..."
curl -sfL https://get.k3s.io | sh -

info "Жду готовности K3s..."
sleep 10
systemctl is-active --quiet k3s || { echo "K3s не запустился"; exit 1; }

export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

grep -qxF 'export KUBECONFIG=/etc/rancher/k3s/k3s.yaml' /root/.bashrc \
  || echo 'export KUBECONFIG=/etc/rancher/k3s/k3s.yaml' >> /root/.bashrc

info "Жду, пока нода станет Ready..."
kubectl wait --for=condition=Ready node --all --timeout=120s
kubectl get nodes

# ============================================================
# 5. Установка Kubernetes Dashboard v2.7.0
# ============================================================
info "Устанавливаю Kubernetes Dashboard..."
kubectl apply -f "${DASHBOARD_MANIFEST}"

info "Жду, пока pod'ы Dashboard станут Ready..."
kubectl wait --for=condition=Ready pod \
  -l k8s-app=kubernetes-dashboard \
  -n "${DASHBOARD_NS}" \
  --timeout=120s

kubectl wait --for=condition=Ready pod \
  -l k8s-app=dashboard-metrics-scraper \
  -n "${DASHBOARD_NS}" \
  --timeout=120s

kubectl get pods -n "${DASHBOARD_NS}"

# ============================================================
# 6. Service Account + Token для Dashboard
# ============================================================
info "Создаю ServiceAccount и ClusterRoleBinding..."

cat <<'EOF' | kubectl apply -f -
apiVersion: v1
kind: ServiceAccount
metadata:
  name: dashboard-admin
  namespace: kubernetes-dashboard
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: dashboard-admin
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: cluster-admin
subjects:
  - kind: ServiceAccount
    name: dashboard-admin
    namespace: kubernetes-dashboard
EOF

TOKEN=$(kubectl -n "${DASHBOARD_NS}" create token dashboard-admin --duration=48h)

# ============================================================
# 7. Demo-приложение
# ============================================================
info "Создаю deployment ${DEMO_DEPLOY} с ${DEMO_REPLICAS} репликами..."
kubectl create deployment "${DEMO_DEPLOY}" --image=nginx
kubectl scale deployment "${DEMO_DEPLOY}" --replicas="${DEMO_REPLICAS}"

info "Жду, пока все pod'ы будут Ready..."
kubectl wait --for=condition=Ready pod \
  -l "app=${DEMO_DEPLOY}" \
  --timeout=120s

kubectl get pods -o wide

# ============================================================
# 8. Итоги
# ============================================================
SERVER_IP=$(hostname -I | awk '{print $1}')

echo ""
echo "=========================================================="
echo -e "${GREEN}  ГОТОВО!${NC}"
echo "=========================================================="
echo ""
echo "  Токен для входа (скопируй целиком):"
echo ""
echo "  ${TOKEN}"
echo ""
echo "=========================================================="
echo ""
echo "  Доступ к Dashboard — в отдельном терминале:"
echo ""
echo "    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml"
echo "    kubectl -n ${DASHBOARD_NS} port-forward svc/kubernetes-dashboard 8443:443 --address 0.0.0.0"
echo ""
echo "  Открой в браузере:"
echo "    https://${SERVER_IP}:8443"
echo ""
echo "  (предупреждение о сертификате — нажми Advanced → Proceed)"
echo ""
echo "=========================================================="
echo ""
echo "  Команды для демо:"
echo "    kubectl get nodes"
echo "    kubectl get pods -o wide"
echo "    kubectl delete pod <POD_NAME>      # покажи recreate"
echo "    kubectl scale deployment ${DEMO_DEPLOY} --replicas=5"
echo "    kubectl logs <POD_NAME>"
echo ""
echo "  Снести всё:"
echo "    /usr/local/bin/k3s-uninstall.sh"
echo ""
echo "=========================================================="
