#!/bin/bash
# Render namespace guardrails for a cluster admin to review and apply once,
# before the first app deployment:
#   DEPLOYER_KIND=User DEPLOYER_NAME=... PLATFORM=gke NAMESPACE=nodejs-app \
#     ./scripts/render-platform.sh | kubectl apply -f -
set -euo pipefail

die() { echo "render-platform: $1" >&2; exit 1; }

PLATFORM="${PLATFORM:?}" NAMESPACE="${NAMESPACE:?}"
DEPLOYER_KIND="${DEPLOYER_KIND:?User, Group or ServiceAccount}" DEPLOYER_NAME="${DEPLOYER_NAME:?}"

case "$PLATFORM" in
  aks|eks|gke) overlay=kubernetes ;;
  openshift) overlay=openshift ;;
  *) die "invalid PLATFORM" ;;
esac
[[ $NAMESPACE =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || die "invalid NAMESPACE"
[[ $DEPLOYER_NAME =~ ^[A-Za-z0-9][A-Za-z0-9@._-]*$ ]] || die "invalid DEPLOYER_NAME"
case "$DEPLOYER_KIND" in
  User|Group) subject="{apiGroup: rbac.authorization.k8s.io, kind: $DEPLOYER_KIND, name: $DEPLOYER_NAME}" ;;
  ServiceAccount) subject="{kind: ServiceAccount, name: $DEPLOYER_NAME, namespace: $NAMESPACE}" ;;
  *) die "invalid DEPLOYER_KIND" ;;
esac

root="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$root/k8s/.rendered"
out="$(mktemp -d "$root/k8s/.rendered/platform.XXXXXX")"
trap 'rm -rf "$out"' EXIT

cat > "$out/kustomization.yaml" <<EOF
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: $NAMESPACE
resources:
- ../../platform/overlays/$overlay
patches:
- target: {kind: RoleBinding, name: nodejs-app-deployer}
  patch: |-
    - op: replace
      path: /subjects
      value:
      - $subject
EOF

kubectl kustomize "$out"
# Cluster-scoped, so kept outside Kustomize's namespace rewriting.
echo "---"
cat "$root/k8s/platform/image-policy.yaml"
