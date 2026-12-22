# TAILNET/LAN-ONLY: websecure :443, no tunnel and no 2459. LAN clients reach
# Traefik through the Pi-hole split record, tailnet clients through headscale's
# split-DNS record, so the wildcard cert gives a real HTTPS origin here.
resource "kubernetes_manifest" "roam_ir" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "IngressRoute"
    metadata = {
      name      = "roam"
      namespace = var.namespace
      annotations = {
        "kubernetes.io/ingress.class"             = "traefik-external"
        "traefik.ingress.kubernetes.io/websocket" = "true" # live transcript, terminals
      }
    }
    spec = {
      entryPoints = ["websecure"]
      routes = [{
        kind  = "Rule"
        match = "Host(`roam.vanderloch.com`)"
        services = [{
          name = kubernetes_service_v1.roam.metadata[0].name
          port = var.roam_port
        }]
      }]
      tls = { secretName = "lochis-tls" }
    }
  }
}
