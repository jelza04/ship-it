#!/usr/bin/env bash
# cleanup.sh [-y] [--keep-repo]: remove everything Ship It created. Safe to run any time, any number of times.
#
#   cleanup.sh               asks first, then removes the platform (Jenkins, Git server, registry, staging, production) AND your
#                            app repo copy ~/chai-stall
#   cleanup.sh -y            do not ask first
#   cleanup.sh --keep-repo   keep ~/chai-stall (your code and commits) and remove only what runs in the cluster
#
# Leaves alone (other projects use them; remove with: kubectl delete ns mail envoy-gateway-system): the mail catcher and Envoy Gateway.
# ~/chai-stall is only deleted when it really is YOUR copy of the Chai Stall (a Git repository that pushes to the in-cluster Git server).
set -uo pipefail
cd "$(dirname "$0")/../../../.." || exit 1
. cicd-observability/scripts/k8s-lib.sh
YES=0; KEEP=0
for a in "$@"; do case "$a" in -y) YES=1 ;; --keep-repo) KEEP=1 ;; *) die "unknown option: $a   (use -y or --keep-repo)" ;; esac; done
REPO="$HOME/chai-stall"

if [ "$YES" = 0 ]; then
  printf 'This deletes the namespaces cicd, stall-staging and stall-prod (Jenkins, Git server, registry, every release)%s. Continue? [y/N] ' \
    "$([ "$KEEP" = 0 ] && echo ", AND your folder ~/chai-stall")"
  read -r a; [ "$a" = y ] || [ "$a" = Y ] || exit 0
fi

cicd-observability/scripts/forward.sh stop >/dev/null 2>&1 || true

if kubectl get --raw /readyz >/dev/null 2>&1; then
  say "Removing the platform from the cluster"
  cicd-observability/scripts/k8s-down.sh -y 2>&1 | sed '/^$/d' || true
else
  warn "Can't reach the cluster: nothing to remove there."
fi

if [ "$KEEP" = 1 ]; then
  warn "Kept your repo copy $REPO (--keep-repo)."
elif [ -d "$REPO/.git" ] && git -C "$REPO" remote get-url origin 2>/dev/null | grep -q 'localhost:3001'; then
  say "Removing your app repo copy $REPO"
  rm -rf "$REPO"
  ok "removed $REPO"
elif [ -e "$REPO" ]; then
  warn "$REPO exists but does not look like the course's app repo (its remote is not the in-cluster Git server): left alone."
fi

left=$(kubectl get ns cicd stall-staging stall-prod --no-headers 2>/dev/null | wc -l | tr -d ' ')
if [ "${left:-0}" = 0 ]; then ok "Clean: nothing from Ship It is left in the cluster."; else warn "$left namespace(s) still terminating: they finish by themselves (kubectl get ns)."; fi
