# Roam: Pi Roam (pi.dev/roam) on the happy-agent-01 VM (LAN 192.168.10.146).
# The Pi's server listens on its loopback only (127.0.0.1:8799); a
# systemd-socket-proxyd on the VM forwards the LAN address to it, so the
# cluster's Traefik can reach it. This module only publishes it: selector-less
# Service + Endpoints -> IngressRoute on websecure :443.
#
# The preview gateway (pi-<slug>.preview.vanderloch.com) is the same shape on
# the preview port (127.0.0.1:8798 on the VM, forwarded the same way; the VM
# systemd socket unit is separate work) with its own TLS secret. See
# ingress.tf for its host rule and certificate.
#
# TAILNET/LAN-ONLY by design: no Cloudflare tunnel entry and no public DNS
# record, so the hostname never leaves the homelab. The name resolves only
# through Pi-hole split-DNS for LAN clients and through headscale's split-DNS
# for tailnet clients, both to the Traefik address.
#
# Why Endpoints and not ExternalName: cluster CoreDNS forwards to the nodes'
# resolv.conf, which is NOT Pi-hole. Pods resolve public DNS only, so a
# split-DNS upstream name is unreachable from Traefik (lesson: 2026-11-22, a 502
# on this hostname's previous publish). A static Endpoints IP needs no DNS at
# all. The IP is a Pi-hole DHCP address: keep the lease reserved on the VM's
# MAC.

variable "namespace" {
  type = string
}

variable "roam_vm_ip" {
  description = "LAN IP of the happy-agent-01 VM (Pi-hole DHCP-reserved)"
  type        = string
  default     = "192.168.10.146"
}

variable "roam_port" {
  type    = number
  default = 8799
}

variable "preview_port" {
  description = "Preview gateway port on the VM (Sites pane: pi-<slug>.preview.vanderloch.com)"
  type        = number
  default     = 8798
}

resource "kubernetes_service_v1" "roam" {
  metadata {
    name      = "roam"
    namespace = var.namespace
  }
  spec {
    port {
      port        = var.roam_port
      target_port = var.roam_port
    }
    # selector-less: endpoints are managed manually below
  }
}

resource "kubernetes_endpoints_v1" "roam" {
  metadata {
    name      = kubernetes_service_v1.roam.metadata[0].name
    namespace = var.namespace
  }
  subset {
    address {
      ip = var.roam_vm_ip
    }
    port {
      port = var.roam_port
    }
  }
}

resource "kubernetes_service_v1" "roam_preview" {
  metadata {
    name      = "roam-preview"
    namespace = var.namespace
  }
  spec {
    port {
      port        = var.preview_port
      target_port = var.preview_port
    }
    # selector-less: endpoints are managed manually below
  }
}

resource "kubernetes_endpoints_v1" "roam_preview" {
  metadata {
    name      = kubernetes_service_v1.roam_preview.metadata[0].name
    namespace = var.namespace
  }
  subset {
    address {
      ip = var.roam_vm_ip
    }
    port {
      port = var.preview_port
    }
  }
}
