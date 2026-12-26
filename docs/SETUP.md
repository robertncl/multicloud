# Setup guide

No long-lived cloud keys are stored in GitHub. Workflows prove their identity
with short-lived OIDC tokens, and each cloud trusts only a specific GitHub
environment. Do the steps in order: until step 3 is done, workflows have no
access to anything.

## 1. Protect the repository

```bash
./scripts/setup-github-protection.sh
```

This requires pull requests and passing CI on the default branch, creates all
deployment environments (limited to the default branch, with a reviewer for
every Terraform apply and every staging or production deployment), generates
`TF_PLAN_KEY`, and requires SHA-pinned actions. With more than one maintainer, run
it with `REQUIRED_APPROVALS=1 PREVENT_SELF_REVIEW=true`.

| Environment | Used for | Cloud access |
|---|---|---|
| `tf-plan-<aks\|eks\|gke>-<env>` | Planning | Read only |
| `tf-apply-<aks\|eks\|gke>-<env>` | Applying a reviewed plan | Manage that cluster and its network; cannot create roles |
| `app-<aks\|eks\|gke\|openshift>-<env>` | Deploying the app | Find the cluster; one namespace inside it |

> Terraform plans are printed in the workflow log. While this repository is
> public, so are those logs. Make it private before deploying anything real.

## 2. Bootstrap each cloud

An administrator runs this once per cloud with their own credentials. It creates
the OIDC trust, encrypted state storage and all IAM roles. Use a separate account,
subscription or project for production, by setting `environments` in each.

```bash
# AWS
cd terraform/bootstrap/aws
terraform init && terraform apply -var state_bucket_name=<unique-name>

# Azure (Owner on the subscription)
cd terraform/bootstrap/azure
az provider register -n Microsoft.ContainerService
az provider register -n Microsoft.OperationalInsights
export ARM_SUBSCRIPTION_ID=<subscription-id>
terraform init && terraform apply -var state_storage_account_name=<uniquename>

# Google Cloud: one project per environment
cd terraform/bootstrap/gcp
terraform init && terraform apply -var google_project_id=<project> -var 'environments=["development"]'
```

Bootstrap state is written locally. Keep it somewhere safe and encrypted; it is
ignored by git.

If the AWS account already has a GitHub OIDC provider, import it first:
`terraform import aws_iam_openid_connect_provider.github <arn>`.

## 3. Set the environment variables

Each bootstrap prints the variables for each environment. None are secret. To load
them:

```bash
terraform output -json github_environment_variables |
  jq -r 'to_entries[] | .key as $e | .value | to_entries[] | [$e, .key, .value] | @tsv' |
  while IFS=$'\t' read -r env name value; do
    gh variable set "$name" --env "$env" --body "$value" < /dev/null
  done
```

Then set these by hand:

| Variable | Where | Meaning |
|---|---|---|
| `TF_VAR_ADMIN_GROUP_OBJECT_IDS` | `tf-plan-aks-*` | **Required.** JSON list of Entra ID admin groups |
| `TF_VAR_ADMIN_PRINCIPAL_ARNS` | `tf-plan-eks-*` | JSON list of IAM roles with cluster admin. Without it nobody can administer the cluster |
| `TF_VAR_API_AUTHORIZED_CIDRS` | `tf-plan-*` | Optional JSON list of networks allowed to reach the Kubernetes API. Empty keeps it private |
| `INGRESS_HOST` | `app-*` | Public DNS name of the app |
| `DEPLOY_RUNNER` | Repository | Label of a self-hosted runner inside the network |
| `CLUSTER_NAME` | Repository | Optional base name (default `multicloud-cluster`); must match the bootstrap |

**Private API servers.** GitHub-hosted runners cannot reach a private API. Either run
an ephemeral self-hosted runner in the network and set `DEPLOY_RUNNER`, or list
known networks in `TF_VAR_API_AUTHORIZED_CIDRS`. Terraform itself only needs the
cloud APIs. Self-hosted runners on a public repository are risky: use a runner
group restricted to the deployment workflow, or make the repository private.

## 4. Create a cluster

Run **Terraform Multi-Cloud Deployment** with `plan`, then `apply`. Review the plan in
the log before approving the `tf-apply-*` environment: exactly that plan is applied.

Sizes live in `terraform/<cloud>/env/<environment>.tfvars`. To resize or upgrade
Kubernetes, change them (or `kubernetes_version`) in a pull request, then apply.
Production GKE clusters also have `deletion_protection`, which must be turned off in a
pull request before `destroy`.

## 5. Prepare the cluster

A cluster admin applies the namespace guardrails once: restricted pod security,
default-deny networking, quota, image policy, and the deployer's narrow role.

```bash
PLATFORM=eks NAMESPACE=nodejs-app DEPLOYER_KIND=Group DEPLOYER_NAME=nodejs-app-deployers \
  ./scripts/render-platform.sh | kubectl apply -f -
```

| Platform | `DEPLOYER_KIND` | `DEPLOYER_NAME` |
|---|---|---|
| `eks` | `Group` | `nodejs-app-deployers` |
| `aks` | `User` | The environment's value in the `app_deployer_object_ids` output |
| `gke` | `User` | `GCP_SERVICE_ACCOUNT` of the `app-gke-<env>` environment |
| `openshift` | `ServiceAccount` | `github-deployer` |

The app also needs:

- An ingress controller in the `ingress-nginx` namespace. The upstream ingress-nginx
  project has been retired, so use a maintained distribution or change
  `ingressClassName` and the NetworkPolicy to match another controller.
- cert-manager with a `letsencrypt-prod` ClusterIssuer that uses a **DNS-01** solver.
  HTTP-01 solver pods are blocked by the namespace guardrails.
- Pull access to the image: make the `multicloud-nodejs-app` package public, or attach
  a pull secret to the `nodejs-app` service account.

### OpenShift

GitHub's OIDC tokens are not accepted by a default OpenShift installation, so this is
the one stored credential. It belongs to a service account limited to one namespace,
and it expires. Set `APP_NAMESPACE` on the environment if it is not `nodejs-app`.
After applying the guardrails:

```bash
oc create serviceaccount github-deployer -n nodejs-app
oc create token github-deployer -n nodejs-app --duration=24h |
  gh secret set OPENSHIFT_TOKEN --env app-openshift-development
gh variable set OPENSHIFT_SERVER --env app-openshift-development --body https://api.example.com:6443
```

Never use a personal or cluster-admin token.

## 6. Deploy the app

Run **Node.js App Multi-Cloud Deployment**. It builds, scans, signs and pushes the
image, then verifies the signature and deploys it by digest.

## If you used the earlier version

Delete the old secrets and revoke the credentials behind them: `AZURE_CREDENTIALS`,
`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `GCP_SA_KEY`, `TF_API_TOKEN`, and any
long-lived `OPENSHIFT_TOKEN`.
