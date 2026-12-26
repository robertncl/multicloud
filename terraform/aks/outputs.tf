# Kubeconfig is deliberately not an output: use `az aks get-credentials`.
output "cluster_name" {
  description = "Name of the AKS cluster"
  value       = azurerm_kubernetes_cluster.aks.name
}
