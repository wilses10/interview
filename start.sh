#!/usr/bin/env sh
set -e

# Force Docker client to use the local dind socket (avoid tcp://docker:2375)
unset DOCKER_HOST
export DOCKER_HOST=unix:///var/run/docker.sock

# Start Docker daemon (Docker-in-Docker)
dockerd-entrypoint.sh >/var/log/dockerd.log 2>&1 &

# Wait for Docker
for i in $(seq 1 60); do
  if docker info >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

# If docker is still not ready, print logs and exit
if ! docker info >/dev/null 2>&1; then
  echo "Docker daemon failed to start. Logs:"
  tail -n 200 /var/log/dockerd.log || true
  exit 1
fi

# Create k3d cluster
k3d cluster create wiki \
  --servers 1 --agents 1 \
  -p "8080:80@loadbalancer" \
  --k3s-arg "--disable=metrics-server@server:0"

export KUBECONFIG="$(k3d kubeconfig write wiki)"

# Build the FastAPI image inside the container
docker build -t wiki-service:local /workspace/wiki-service

# Import image into k3d
k3d image import wiki-service:local -c wiki

# Install the Helm chart (uses the imported image)
helm upgrade --install wiki /workspace/wiki-chart \
  --set fastapi.image_name=wiki-service:local

# Wait for core components
kubectl rollout status deploy/wiki-chart-postgres --timeout=180s || true
kubectl rollout status deploy/wiki-chart-fastapi --timeout=180s || true
kubectl rollout status deploy/wiki-chart-prometheus --timeout=180s || true
kubectl rollout status deploy/wiki-chart-grafana --timeout=180s || true

echo ""
echo "Ready:"
echo " - FastAPI:   http://localhost:8080/users (and /posts, /metrics)"
echo " - Grafana:   http://localhost:8080/Grafana/d/creation-dashboard-678/creation"
echo ""

tail -f /dev/null
