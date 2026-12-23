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

# Preview gateway for the Sites pane: one label under preview.vanderloch.com
# (https://pi-<slug>.preview.vanderloch.com/). The regexp is anchored and the
# label class excludes dots, so it never catches roam.vanderloch.com or other
# vanderloch services. Traefik v3 HostRegexp takes a plain Go regexp.
#
# DNS: Pi-hole answers the whole preview subtree with the dnsmasq wildcard
# `address=/preview.vanderloch.com/...` (terraform/platform/main.tf); tailnet
# clients reach Pi-hole through headscale's split DNS for vanderloch.com.
#
# TLS: the lochis-tls wildcard covers only *.vanderloch.com (one label), so
# this host needs its own *.preview.vanderloch.com certificate. The
# letsencrypt-production ClusterIssuer is cluster-installed and NOT managed
# in this repo (see the cert-manager release comment in platform/main.tf);
# the Certificate below is the in-repo piece, and cert-manager issues into
# this namespace, so the IngressRoute references the secret directly (no
# Reflector).
resource "kubernetes_manifest" "roam_preview_cert" {
  manifest = {
    apiVersion = "cert-manager.io/v1"
    kind       = "Certificate"
    metadata = {
      name      = "roam-preview-tls"
      namespace = var.namespace
    }
    spec = {
      secretName = "roam-preview-tls"
      dnsNames   = ["*.preview.vanderloch.com"]
      issuerRef = {
        name = "letsencrypt-production"
        kind = "ClusterIssuer"
      }
    }
  }
}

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
        match = "HostRegexp(`^pi-[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\\.preview\\.vanderloch\\.com$`)"
        services = [{
          name = kubernetes_service_v1.roam_preview.metadata[0].name
          port = var.preview_port
        }]
      }]
      tls = { secretName = "roam-preview-tls" }
    }
  }
}
