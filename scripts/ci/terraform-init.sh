#!/bin/bash
# Initialise one cloud's Terraform root against its own encrypted, locked and
# versioned remote state. Usage: terraform-init.sh <aks|eks|gke> <environment>
set -euo pipefail

cloud="$1" environment="$2"
case "$cloud" in
  aks)
    args=(
      "storage_account_name=${TF_STATE_STORAGE_ACCOUNT:?}"
      "container_name=$environment"
      "key=aks.tfstate"
      "use_oidc=true"
      "use_azuread_auth=true"
    ) ;;
  eks)
    args=(
      "bucket=${TF_STATE_BUCKET:?}"
      "key=$environment/eks.tfstate"
      "region=${AWS_REGION:?}"
      "encrypt=true"
      "use_lockfile=true"
    ) ;;
  gke)
    args=("bucket=${TF_STATE_BUCKET:?}" "prefix=gke") ;;
  *) echo "unknown cloud: $cloud" >&2; exit 1 ;;
esac

terraform -chdir="terraform/$cloud" init -input=false -lockfile=readonly "${args[@]/#/-backend-config=}"
