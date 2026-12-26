#!/bin/bash
# Apply the repository settings the workflows rely on. Safe to run again.
# Needs gh authenticated as a repository admin.
#
#   REVIEWER            GitHub login that approves deployments (default: you)
#   REQUIRED_APPROVALS  approvals per pull request (default 0; use 1+ in a team)
#   PREVENT_SELF_REVIEW true once there is a second reviewer (default false)
set -euo pipefail

repo="$(gh repo view --json nameWithOwner -q .nameWithOwner)"
reviewer="${REVIEWER:-$(gh api user -q .login)}"
reviewer_id="$(gh api "users/$reviewer" -q .id)"
approvals="${REQUIRED_APPROVALS:-0}"
prevent_self="${PREVENT_SELF_REVIEW:-false}"
[[ $approvals =~ ^[0-9]$ ]] || { echo "REQUIRED_APPROVALS must be 0-9" >&2; exit 1; }
[[ $prevent_self =~ ^(true|false)$ ]] || { echo "PREVENT_SELF_REVIEW must be true or false" >&2; exit 1; }

read -r -p "Change settings of $repo, with $reviewer approving deployments? [y/N] " answer
[[ $answer == y ]] || exit 1

echo "Protecting the default branch"
ruleset="$(gh api "repos/$repo/rulesets" -q '.[] | select(.name=="protect-default-branch") | .id')"
code_owners=$([[ $approvals -gt 0 ]] && echo true || echo false)
gh api --silent -X "$([[ -n $ruleset ]] && echo PUT || echo POST)" "repos/$repo/rulesets${ruleset:+/$ruleset}" --input - <<EOF
{
  "name": "protect-default-branch",
  "target": "branch",
  "enforcement": "active",
  "conditions": {"ref_name": {"include": ["~DEFAULT_BRANCH"], "exclude": []}},
  "rules": [
    {"type": "deletion"},
    {"type": "non_fast_forward"},
    {"type": "pull_request", "parameters": {
      "required_approving_review_count": $approvals,
      "dismiss_stale_reviews_on_push": true,
      "require_code_owner_review": $code_owners,
      "require_last_push_approval": false,
      "required_review_thread_resolution": true}},
    {"type": "required_status_checks", "parameters": {
      "strict_required_status_checks_policy": true,
      "required_status_checks": [{"context": "ci-ok"}]}}
  ]
}
EOF

branch="$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name)"
make_environment() {
  local name="$1" reviewers="$2"
  echo "Environment $name"
  gh api --silent -X PUT "repos/$repo/environments/$name" --input - <<EOF
{"prevent_self_review": $prevent_self, "reviewers": $reviewers,
 "deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
EOF
  if ! gh api "repos/$repo/environments/$name/deployment-branch-policies" -q '.branch_policies[].name' | grep -xF "$branch" > /dev/null; then
    gh api --silent -X POST "repos/$repo/environments/$name/deployment-branch-policies" -f name="$branch"
  fi
}

approve="[{\"type\": \"User\", \"id\": $reviewer_id}]"
for environment in development staging production; do
  for cloud in aks eks gke; do
    make_environment "tf-plan-$cloud-$environment" null
    make_environment "tf-apply-$cloud-$environment" "$approve"
  done
  for platform in aks eks gke openshift; do
    if [[ $environment == development ]]; then
      make_environment "app-$platform-$environment" null
    else
      make_environment "app-$platform-$environment" "$approve"
    fi
  done
done

if ! gh secret list --json name -q '.[].name' | grep -x TF_PLAN_KEY > /dev/null; then
  echo "Creating the plan encryption key"
  openssl rand -base64 48 | gh secret set TF_PLAN_KEY
fi

echo "Hardening Actions and enabling security features"
gh api --silent -X PUT "repos/$repo/actions/permissions" -F enabled=true -f allowed_actions=all -F sha_pinning_required=true
gh api --silent -X PUT "repos/$repo/actions/permissions/workflow" -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false
gh api --silent -X PUT "repos/$repo/actions/permissions/fork-pr-contributor-approval" -f approval_policy=all_external_contributors
gh api --silent -X PUT "repos/$repo/automated-security-fixes"
gh api --silent -X PUT "repos/$repo/private-vulnerability-reporting"
echo "Done"
