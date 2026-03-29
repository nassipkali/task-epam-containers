#!/bin/bash
set -euo pipefail

export PATH="$HOME/bin:$PATH"

echo "=== Activity 1: Create k3d cluster ==="
k3d cluster list | grep -q epam-lab && echo "Cluster already exists" || \
  k3d cluster create epam-lab --port "8080:80@loadbalancer" --port "8443:443@loadbalancer" --agents 2 --wait

echo "Verifying cluster..."
kubectl cluster-info
kubectl get nodes

echo ""
echo "=== Activity 3: Build and import Docker image ==="
docker build -t webapp:latest -f Dockerfile .
k3d image import webapp:latest -c epam-lab

echo ""
echo "=== Activity 4: Deploy Redis and Web App ==="
kubectl apply -f k8s/redis-configmap.yaml
kubectl apply -f k8s/redis-secret.yaml
kubectl apply -f k8s/redis-pv.yaml
kubectl apply -f k8s/redis-deployment.yaml
kubectl apply -f k8s/app-configmap.yaml
kubectl apply -f k8s/app-deployment.yaml

echo "Waiting for Redis to be ready..."
kubectl rollout status deployment/redis --timeout=120s
echo "Waiting for webapp to be ready..."
kubectl rollout status deployment/webapp --timeout=120s

echo ""
echo "=== Activity 5: Deploy Prometheus and HPA ==="
# Install metrics-server
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
# Patch metrics-server for k3d (insecure kubelet TLS)
kubectl patch deployment metrics-server -n kube-system --type='json' \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' 2>/dev/null || true

# Install Prometheus via helm
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts 2>/dev/null || true
helm repo update
helm upgrade --install prometheus prometheus-community/kube-prometheus-stack \
  --namespace monitoring --create-namespace \
  --set prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues=false \
  --wait --timeout 5m

# Apply HPA
kubectl apply -f k8s/hpa.yaml

echo ""
echo "============================================"
echo "=== DEPLOYMENT STATUS REPORT ==="
echo "============================================"

echo ""
echo "[Activity 1] Kubernetes Cluster"
echo "--------------------------------"
kubectl cluster-info | head -2
echo ""
kubectl get nodes -o wide

echo ""
echo "[Activity 2] Dockerfile, ConfigMaps, and Secrets"
echo "--------------------------------------------------"
echo "Dockerfile:"
echo "  Base image: $(grep '^FROM' Dockerfile)"
echo "  Exposed port: $(grep '^EXPOSE' Dockerfile)"
echo "  Entrypoint: $(grep '^CMD' Dockerfile)"
echo ""
echo "App ConfigMap (app-config):"
kubectl get configmap app-config -o jsonpath='{.data}' | python3 -m json.tool 2>/dev/null
echo ""
echo "Redis ConfigMap (redis-config):"
kubectl get configmap redis-config -o jsonpath='{.data}' | python3 -m json.tool 2>/dev/null
echo ""
echo "Redis Secret (redis-secret):"
kubectl get secret redis-secret -o jsonpath='{.data}' | python3 -c "import sys,json,base64; d=json.load(sys.stdin); print({k: base64.b64decode(v).decode() for k,v in d.items()})" 2>/dev/null
echo ""
echo "App source files:"
ls -lh app/
echo ""
echo "Dependencies:"
cat app/requirements.txt

echo ""
echo "[Activity 3] Docker Image Build & Registry"
echo "---------------------------------------------"
echo "Image details:"
docker images webapp:latest --format "  Repository: {{.Repository}}\n  Tag:        {{.Tag}}\n  Image ID:   {{.ID}}\n  Size:       {{.Size}}\n  Created:    {{.CreatedSince}}"
echo ""
echo "Image layers:"
docker history webapp:latest --format "  {{.CreatedBy}}" --no-trunc | head -10
echo ""
echo "Image imported into k3d cluster:"
k3d image list -c epam-lab 2>/dev/null | grep webapp || echo "  webapp:latest (imported via k3d image import)"
echo ""
echo "Local container test (quick smoke test):"
docker rm -f webapp-test 2>/dev/null || true
docker run -d --name webapp-test -p 5001:5000 webapp:latest
sleep 3
echo "  GET /:"
curl -s http://localhost:5001/ | python3 -m json.tool 2>/dev/null || echo "  Not reachable"
docker rm -f webapp-test > /dev/null 2>&1
echo "  Container test cleanup: done"

echo ""
echo "[Activity 4] Web App & Redis Deployment"
echo "-----------------------------------------"
echo "Pods:"
kubectl get pods -l 'app in (webapp,redis)' -o wide
echo ""
echo "Services:"
kubectl get svc webapp redis
echo ""
echo "Ingress:"
kubectl get ingress webapp-ingress
echo ""
echo "PersistentVolumeClaim:"
kubectl get pvc redis-pvc

echo ""
echo "[Activity 5] Monitoring & Autoscaling"
echo "---------------------------------------"
echo "Metrics Server:"
kubectl get deployment metrics-server -n kube-system --no-headers 2>/dev/null || echo "  Not ready yet"
echo ""
echo "Prometheus Stack (monitoring namespace):"
kubectl get pods -n monitoring --no-headers 2>/dev/null | head -10
echo ""
echo "HPA:"
kubectl get hpa webapp-hpa

echo ""
echo "============================================"
echo "=== FUNCTIONAL TESTS ==="
echo "============================================"
echo ""
echo "Waiting for ingress to be ready..."
for i in $(seq 1 12); do
  if curl -sf http://localhost:8080/health > /dev/null 2>&1; then
    break
  fi
  echo "  Attempt $i/12 - waiting 5s..."
  sleep 5
done

echo ""
echo "GET /health:"
curl -s http://localhost:8080/health | python3 -m json.tool 2>/dev/null || echo "  Not reachable yet"

echo ""
echo "PUT /items/test1:"
curl -s -X PUT http://localhost:8080/items/test1 -H 'Content-Type: application/json' -d '{"value":"hello"}' | python3 -m json.tool 2>/dev/null || echo "  Failed"

echo ""
echo "GET /items/test1:"
curl -s http://localhost:8080/items/test1 | python3 -m json.tool 2>/dev/null || echo "  Failed"

echo ""
echo "GET /items (all):"
curl -s http://localhost:8080/items | python3 -m json.tool 2>/dev/null || echo "  Failed"

echo ""
echo "DELETE /items/test1:"
curl -s -X DELETE http://localhost:8080/items/test1 | python3 -m json.tool 2>/dev/null || echo "  Failed"

echo ""
echo "============================================"
echo "App accessible at: http://localhost:8080"
echo "============================================"
