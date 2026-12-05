resource "kubernetes_manifest" "paloch_web_ir" {
  field_manager {
    # kubectl-client-side-apply also claims these fields
    force_conflicts = true
  }
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "IngressRoute"
    metadata = {
      name      = "paloch-web"
      namespace = var.namespace
      annotations = {
        "kubernetes.io/ingress.class"             = "traefik-external"
        "traefik.ingress.kubernetes.io/websocket" = "true"
      }
    }
    spec = {
      entryPoints = ["websecure"]
      routes = [{
        kind     = "Rule"
        match    = "Host(`paloch.vanderloch.com`)"
        services = [{ name = "paloch-web-service", port = 3000, scheme = "http" }]
      }]
      tls = { secretName = "lochis-tls" }
    }
  }
}
