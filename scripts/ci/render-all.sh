#!/bin/bash
# Render every supported combination into a directory, for CI scanning.
set -euo pipefail

out="${1:?output directory}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$out"
export NAMESPACE=nodejs-app APP_VERSION=ci INGRESS_HOST=app.example.com
IMAGE="ghcr.io/robertncl/multicloud/multicloud-nodejs-app@sha256:$(printf '0%.0s' {1..64})"
export IMAGE

for platform in aks eks gke openshift; do
  for environment in development staging production; do
    PLATFORM=$platform ENVIRONMENT=$environment "$root/scripts/render-app.sh" > "$out/app-$platform-$environment.yaml"
  done
  PLATFORM=$platform DEPLOYER_KIND=User DEPLOYER_NAME=ci "$root/scripts/render-platform.sh" > "$out/platform-$platform.yaml"
done
