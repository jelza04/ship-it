#!/usr/bin/env bash
# deploy.sh ENVIRONMENT IMAGE_REPOSITORY TAG
#   ENVIRONMENT       staging | prod   -> namespace stall-<env>, values file chart/chai-stall/values-<env>.yaml
#   IMAGE_REPOSITORY  where the cluster pulls the image from, e.g. localhost:30500/chai-stall
#   TAG               the version, e.g. 1.0.7
#
# Shared by Jenkins AND GitHub Actions: one deploy logic, two CI systems, and you can run it by hand.
# It installs/upgrades the Helm release, waits until it is healthy, runs the chart's smoke test (helm test).
# If anything fails it prints the EVIDENCE first (a rollback would delete it), THEN rolls back, and exits 1.
set -euo pipefail

ENVIRONMENT=${1:?usage: deploy.sh staging|prod IMAGE_REPOSITORY TAG}
REPO=${2:?usage: deploy.sh staging|prod IMAGE_REPOSITORY TAG}
TAG=${3:?usage: deploy.sh staging|prod IMAGE_REPOSITORY TAG}

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
CHART="$ROOT/chart/chai-stall"
NS="stall-$ENVIRONMENT"
REL=chai-stall
TIMEOUT=${HELM_TIMEOUT:-3m}

case "$ENVIRONMENT" in
  staging|prod) ;;
  *) echo "✖ ENVIRONMENT must be 'staging' or 'prod', not '$ENVIRONMENT'"; exit 2 ;;
esac
kubectl get namespace "$NS" >/dev/null || { echo "✖ namespace $NS does not exist: kubectl apply -f k8s/namespaces.yaml"; exit 1; }

echo "▶ deploying $REPO:$TAG to $NS"
rc=0
helm upgrade --install "$REL" "$CHART" -n "$NS" -f "$CHART/values-$ENVIRONMENT.yaml" \
  --set image.repository="$REPO" --set image.tag="$TAG" \
  --wait --timeout "$TIMEOUT" || rc=$?

if [ "$rc" -eq 0 ]; then
  echo "▶ smoke test (helm test)"
  helm test "$REL" -n "$NS" --timeout 2m || rc=$?
  kubectl -n "$NS" logs "$REL-smoke" 2>/dev/null || true
fi

if [ "$rc" -ne 0 ]; then
  echo "✖ $NS is NOT healthy. Evidence, collected BEFORE rolling back:"
  bash "$HERE/diagnose.sh" "$NS" "$REL" || true
  revisions=$(helm history "$REL" -n "$NS" -o json 2>/dev/null | grep -o '"revision"' | wc -l)
  if [ "$revisions" -gt 1 ]; then
    echo "↩ rolling back to the previous revision"
    helm rollback "$REL" -n "$NS" --wait --timeout 2m || true
  else
    echo "↩ this was the first release: uninstalling it"
    helm uninstall "$REL" -n "$NS" || true
  fi
  exit 1
fi

echo "✔ $NS runs $REPO:$TAG and passed its smoke test"
kubectl -n "$NS" get deploy,pods -l app.kubernetes.io/instance="$REL" -o wide
