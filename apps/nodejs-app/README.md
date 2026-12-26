# MultiCloud Node.js Application

A sample Node.js application designed for deployment across multiple cloud providers' managed Kubernetes clusters.

## Features

- **Express.js Web Server**: Lightweight and fast web framework
- **Health Check Endpoint**: `/health` for Kubernetes liveness/readiness probes
- **Security Headers**: Using Helmet.js for security
- **CORS**: Denied unless origins are listed in `CORS_ORIGINS`
- **Rate Limiting**: 100 requests per client per 15 minutes on each replica
- **Request Logging**: Morgan middleware for HTTP request logging
- **Environment Awareness**: Displays the cloud platform
- **Docker Ready**: Containerized with multi-stage build
- **Kubernetes Ready**: Complete K8s manifests included

## Application Endpoints

- `GET /` - Main application endpoint with platform information
- `GET /health` - Health check endpoint for Kubernetes probes
- `GET /api/info` - Application version and platform

## Local Development

### Prerequisites

- Node.js 22+
- npm or yarn

### Installation

```bash
cd apps/nodejs-app
npm install
```

### Running Locally

```bash
npm start
# or for development with auto-reload
npm run dev
```

The application will be available at `http://localhost:3000`

### Docker

```bash
# Build the image
npm run docker:build

# Run the container
npm run docker:run
```

## Kubernetes Deployment

### Prerequisites

- Kubernetes cluster (AKS, EKS, GKE, or OpenShift)
- kubectl configured
- Container registry access

### Deployment Components

Manifests are in `k8s/nodejs-app`, as a Kustomize base with an overlay per platform and
a component per environment (replica limits and resources). `k8s/platform` holds the
namespace guardrails a cluster admin applies first.

### Environment Variables

- `NODE_ENV`: Application environment
- `APP_VERSION`: Application version
- `CLOUD_PLATFORM`: Cloud provider (aks/eks/gke/openshift)
- `CORS_ORIGINS`: Comma-separated allowed origins (default: none)
- `RATE_LIMIT_MAX`: Requests per client per 15 minutes (default: 100)

### Deployment

Use the `Node.js App Multi-Cloud Deployment` workflow; see the
[setup guide](../../docs/SETUP.md). To inspect what it would apply:

```bash
PLATFORM=eks ENVIRONMENT=staging NAMESPACE=nodejs-app INGRESS_HOST=app.example.com \
  IMAGE=ghcr.io/robertncl/multicloud/multicloud-nodejs-app@sha256:<digest> \
  ./scripts/render-app.sh
```

## Monitoring and Health Checks

### Health Check Endpoint

The `/health` endpoint returns:

```json
{
  "status": "healthy",
  "timestamp": "2024-01-01T00:00:00.000Z",
  "environment": "production",
  "version": "v1.0.0"
}
```

### Kubernetes Probes

- **Liveness Probe**: Checks if the application is running
- **Readiness Probe**: Checks if the application is ready to serve traffic

## Security Features

- **Non-root User**: Container runs as non-root user (UID 10001; assigned by OpenShift there)
- **Security Headers**: Helmet.js provides security headers
- **Read-only Filesystem**: The container cannot modify itself
- **Resource Limits**: CPU and memory limits configured
- **Capability Dropping**: All Linux capabilities dropped
- **Privilege Escalation**: Disabled

## Scaling

### Horizontal Pod Autoscaler

The HPA automatically scales the deployment based on:

- **CPU Utilization**: Target 70%
- **Memory Utilization**: Target 80%
- **Replica Limits**: Set per environment in `k8s/nodejs-app/environments`

## Troubleshooting

### Check Pod Status

```bash
kubectl get pods -n nodejs-app
kubectl describe pod <pod-name> -n nodejs-app
```

### Check Logs

```bash
kubectl logs <pod-name> -n nodejs-app
kubectl logs -f deployment/nodejs-app -n nodejs-app
```

### Check Service

```bash
kubectl get svc -n nodejs-app
kubectl describe svc nodejs-app-service -n nodejs-app
```

### Port Forward for Testing

```bash
kubectl port-forward svc/nodejs-app-service 8080:80 -n nodejs-app
```

Then access the application at `http://localhost:8080`
