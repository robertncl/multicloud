#!/bin/bash
# Render the app manifests for one platform and environment to stdout.
# Every value is validated and passed as data, never spliced in with sed.
#
# Required: PLATFORM ENVIRONMENT IMAGE NAMESPACE
# Optional: APP_VERSION, INGRESS_HOST (no external access when empty)
set -euo pipefail

die() { echo "render-app: $1" >&2; exit 1; }

PLATFORM="${PLATFORM:?}" ENVIRONMENT="${ENVIRONMENT:?}" IMAGE="${IMAGE:?}" NAMESPACE="${NAMESPACE:?}"
APP_VERSION="${APP_VERSION:-unknown}" INGRESS_HOST="${INGRESS_HOST:-}"

[[ $PLATFORM =~ ^(aks|eks|gke|openshift)$ ]] || die "invalid PLATFORM"
[[ $ENVIRONMENT =~ ^(development|staging|production)$ ]] || die "invalid ENVIRONMENT"
[[ $IMAGE =~ ^[a-z0-9][a-z0-9./_-]*@sha256:[a-f0-9]{64}$ ]] || die "IMAGE must be pinned by sha256 digest"
[[ $NAMESPACE =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || die "invalid NAMESPACE"
[[ $APP_VERSION =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ ]] || die "invalid APP_VERSION"

root="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$root/k8s/.rendered"
out="$(mktemp -d "$root/k8s/.rendered/app.XXXXXX")"
trap 'rm -rf "$out"' EXIT

{
  cat <<EOF
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: $NAMESPACE
resources:
- ../../nodejs-app/overlays/$PLATFORM
images:
- name: multicloud-nodejs-app
  newName: ${IMAGE%@*}
  digest: ${IMAGE#*@}
configMapGenerator:
- name: nodejs-app-config
  literals:
  - APP_VERSION=$APP_VERSION
  - CLOUD_PLATFORM=$PLATFORM
components:
- ../../nodejs-app/environments/$ENVIRONMENT
EOF
  if [[ -n $INGRESS_HOST ]]; then
    [[ $INGRESS_HOST =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$ ]] || die "invalid INGRESS_HOST"
    [[ $INGRESS_HOST != *.local ]] || die "INGRESS_HOST must be a public DNS name"
    if [[ $PLATFORM == openshift ]]; then
      cat <<EOF
- ../../nodejs-app/components/route
patches:
- target: {kind: Route, name: nodejs-app-route}
  patch: |-
    - {op: replace, path: /spec/host, value: $INGRESS_HOST}
EOF
    else
      cat <<EOF
- ../../nodejs-app/components/ingress
patches:
- target: {kind: Ingress, name: nodejs-app-ingress}
  patch: |-
    - {op: replace, path: /spec/rules/0/host, value: $INGRESS_HOST}
    - {op: replace, path: /spec/tls/0/hosts/0, value: $INGRESS_HOST}
EOF
    fi
  fi
} > "$out/kustomization.yaml"

kubectl kustomize "$out"
