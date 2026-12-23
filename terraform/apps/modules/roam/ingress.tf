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

# Preview gateway for the Sites pane: one label under vanderloch.com
# (https://pi-<slug>.vanderloch.com/), so the existing lochis-tls wildcard
# cert covers it. The regexp is anchored and the label class excludes dots,
# so it never catches roam.vanderloch.com or other vanderloch services.
# Traefik v3 HostRegexp takes a plain Go regexp.
#
# DNS is the open question: neither Pi-hole addn-hosts nor Headscale
# extra_records can express a one-label wildcard (see the PR description).
resource "kubernetes_manifest" "roam_preview_ir" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "IngressRoute"
    metadata = {
      name      = "roam-preview"
      namespace = var.namespace
      annotations = {
        "kubernetes.io/ingress.class"             = "traefik-external"
        "traefik.ingress.kubernetes.io/websocket" = "true" # dev-server previews (HMR websockets)
      }
    }
    spec = {
      entryPoints = ["websecure"]
      routes = [{
        kind  = "Rule"
        match = "HostRegexp(`^pi-[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\\.vanderloch\\.com$`)"
        services = [{
          name = kubernetes_service_v1.roam_preview.metadata[0].name
          port = var.preview_port
        }]
      }]
      tls = { secretName = "lochis-tls" }
    }
  }
}
