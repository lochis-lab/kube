resource "kubernetes_manifest" "vocard_dashboard_ir" {
  field_manager {
    # kubectl-client-side-apply also claims these fields
    force_conflicts = true
  }
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "IngressRoute"
    metadata = {
      name      = "vocard-dashboard"
      namespace = var.namespace
      annotations = {
        "kubernetes.io/ingress.class" = "traefik-external"
      }
    }
    spec = {
      entryPoints = ["websecure"]
      routes = [{
        kind     = "Rule"
        match    = "Host(`spookic.vanderloch.com`)"
        services = [{ name = "vocard-dashboard", port = 8000, scheme = "http" }]
      }]
      tls = { secretName = "lochis-tls" }
    }
  }
}
