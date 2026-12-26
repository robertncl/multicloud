# Multi-Cloud Kubernetes

Terraform and GitHub Actions for running a sample app on AKS, EKS, GKE and an existing
OpenShift cluster, built around zero trust: no stored cloud keys, private control
planes, default-deny networking and signed images.

**Start with the [setup guide](docs/SETUP.md).** Nothing works until it is followed.

## Layout

```
.github/workflows/
  ci.yml                      Tests, scans and validation on every pull request
  terraform-deploy.yml        Plan, approve, apply
  nodejs-app-deployment.yml   Build, scan, sign, verify, deploy
terraform/
  bootstrap/{aws,azure,gcp}/  One-time admin setup: OIDC trust, IAM, state storage
  {aks,eks,gke}/              One root per cloud, sized by env/<environment>.tfvars
k8s/
  platform/                   Namespace guardrails, applied by a cluster admin
  nodejs-app/                 The app, as Kustomize overlays per platform
scripts/                      Rendering, repository protection and local utilities
apps/nodejs-app/              The sample app
```

## Workflows

- **Terraform Multi-Cloud Deployment**: choose an operation, environment and cloud.
  Resize or upgrade clusters by changing `terraform/<cloud>/env/*.tfvars` or
  `kubernetes_version` in a pull request.
- **Node.js App Multi-Cloud Deployment**: choose a platform, environment and version.

## Security

| Area | Control |
|---|---|
| CI identity | OIDC, with separate read, apply and app identities per environment |
| Change control | Only the reviewed plan is applied, after approval |
| Control planes | Private by default; opening one to the whole internet is rejected |
| Cluster access | Cloud identities only; no shared admin certificate on AKS |
| Network | Private nodes on EKS and GKE; default-deny NetworkPolicy in the app namespace |
| Workloads | Restricted pod security, read-only filesystem, no service account token |
| Images | Scanned, signed, deployed by digest; admission allows only this repository |
| Data | Encrypted, versioned state; customer-managed keys for secrets on EKS and GKE |
| Audit | Control plane logs on all three clouds; flow logs on AWS and Google Cloud |

### Known limits

- **No mutual TLS between workloads.** The only app has no service-to-service calls.
  Add a service mesh before adding a second service. TLS ends at the ingress
  controller, so the last hop to the pod is plain HTTP inside the cluster.
- **Signatures are checked in the pipeline, not in the cluster.** Admission control
  enforces the repository and digest. Checking signatures there needs Kyverno or
  sigstore policy-controller.
- **OpenShift uses a stored token**, limited to one namespace and short-lived.
- **The app has no login.** Its endpoints are public and return nothing sensitive.

## Local use

```bash
./scripts/cluster-utils.sh -e development get-credentials eks
./scripts/cluster-utils.sh -e development get-status
./scripts/test-nodejs-app.sh all
```

## License

MIT
