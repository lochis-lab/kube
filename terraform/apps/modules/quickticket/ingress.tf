
resource "kubernetes_manifest" "postgres_alpn_tlsoption" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "TLSOption"
    metadata = {
      name      = "quickticket-alpn"
      namespace = var.namespace
      annotations = {
        "kubernetes.io/ingress.class" = "traefik-external"
      }
    }
    spec = {
      alpnProtocols = ["postgresql"]
    }
  }
}

resource "kubernetes_manifest" "postgres_dev_irtcp" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "IngressRouteTCP"
    metadata = {
      name      = "quickticket-postgres-dev"
      namespace = var.namespace
      annotations = {
        # traefik's CRD provider only watches resources with this class
        "kubernetes.io/ingress.class" = "traefik-external"
      }
    }
    spec = {
      entryPoints = ["outbound"]
      routes = [{
        match = "HostSNI(`postgres-dev-qt.aerosol.dev`)"
        services = [{
          name = "quickticket-postgres-dev"
          port = 5432
        }]
      }]
      tls = {
        secretName = "aerosol-tls"
        # this cluster's traefik CRD types `options` as an object, not the
        # "ns/name@kubernetescrd" string form
        options = {
          name      = "quickticket-alpn"
          namespace = var.namespace
        }
      } # valid *.aerosol.dev wildcard, Reflector-reflected into this ns
    }
  }
}

resource "kubernetes_manifest" "redis_dev_irtcp" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "IngressRouteTCP"
    metadata = {
      name      = "quickticket-redis-dev"
      namespace = var.namespace
      annotations = {
        "kubernetes.io/ingress.class" = "traefik-external"
      }
    }
    spec = {
      entryPoints = ["outbound"]
      routes = [{
        match = "HostSNI(`redis-dev-qt.aerosol.dev`)"
        services = [{
          name = "quickticket-redis-dev"
          port = 6379
        }]
      }]
      tls = {
        secretName = "aerosol-tls"
        # same option: harmless for redis (redis-py offers no ALPN)
        options = {
          name      = "quickticket-alpn"
          namespace = var.namespace
        }
      } # valid *.aerosol.dev wildcard, Reflector-reflected into this ns
    }
  }
}

# ---- HTTP app routes (added 2026-11) ---------------------------------------
# One host per env; the SPA (web) serves /, the API is path-split under /api.
# The frontend builds with no VITE_API_URL (same-origin ""), so no CORS is
# involved. Same cert/entrypoint/class as the TCP routes above.

resource "kubernetes_manifest" "qt_dev_ir" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "IngressRoute"
    metadata = {
      name      = "quickticket-dev"
      namespace = var.namespace
      annotations = {
        "kubernetes.io/ingress.class" = "traefik-external"
      }
    }
    spec = {
      entryPoints = ["websecure"]
      routes = [
        {
          kind     = "Rule"
          match    = "Host(`qt-dev.aerosol.dev`) && PathPrefix(`/api`)"
          services = [{ name = "quickticket-dev", port = 8000, scheme = "http" }]
        },
        {
          kind     = "Rule"
          match    = "Host(`qt-dev.aerosol.dev`)"
          priority = 1 # lower precedence than the /api rule
          services = [{ name = "quickticket-dev-web", port = 80, scheme = "http" }]
        }
      ]
      tls = { secretName = "aerosol-tls" } # *.aerosol.dev wildcard, Reflector
    }
  }
}

resource "kubernetes_manifest" "qt_prod_ir" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "IngressRoute"
    metadata = {
      name      = "quickticket-prod"
      namespace = var.namespace
      annotations = {
        "kubernetes.io/ingress.class" = "traefik-external"
      }
    }
    spec = {
      entryPoints = ["websecure"]
      routes = [
        {
          kind     = "Rule"
          match    = "Host(`quickticket.aerosol.dev`) && PathPrefix(`/api`)"
          services = [{ name = "quickticket-prod", port = 8000, scheme = "http" }]
        },
        {
          kind     = "Rule"
          match    = "Host(`quickticket.aerosol.dev`)"
          priority = 1
          services = [{ name = "quickticket-prod-web", port = 80, scheme = "http" }]
        }
      ]
      tls = { secretName = "aerosol-tls" }
    }
  }
}

# ---- Search + S3 public routes (prod) --------------------------------------
# search: browsers query meilisearch directly (the api hands out a
# search-only key derived from the master key). garage: raw TCP through the
# outbound entrypoint, same shape as the dev DB/redis routes. The s3-http1
# TLSOption it references is UNMANAGED (applied from the quickticket repo's
# ingress-dev.yaml for the dev route; same namespace) — do NOT redeclare it
# here, the live object would conflict.

resource "kubernetes_manifest" "meilisearch_prod_ir" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "IngressRoute"
    metadata = {
      name      = "quickticket-meilisearch-prod"
      namespace = var.namespace
      annotations = {
        "kubernetes.io/ingress.class" = "traefik-external"
      }
    }
    spec = {
      entryPoints = ["websecure"]
      routes = [{
        kind     = "Rule"
        match    = "Host(`search-qt.aerosol.dev`)"
        services = [{ name = "quickticket-meilisearch-prod", port = 7700, scheme = "http" }]
      }]
      tls = { secretName = "aerosol-tls" }
    }
  }
}

resource "kubernetes_manifest" "garage_prod_irtcp" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "IngressRouteTCP"
    metadata = {
      name      = "quickticket-garage-prod"
      namespace = var.namespace
      annotations = {
        "kubernetes.io/ingress.class" = "traefik-external"
      }
    }
    spec = {
      entryPoints = ["outbound"]
      routes = [{
        match = "HostSNI(`garage-qt.aerosol.dev`)"
        services = [{
          name = "quickticket-garage-prod"
          port = 3900
        }]
      }]
      tls = {
        secretName = "aerosol-tls"
        # pins ALPN to http/1.1 — traefik TCP routes are raw TCP after TLS
        # termination and its default h2 offer breaks S3 clients (HTTP2
        # framing error against garage's HTTP/1.1-only API)
        options = {
          name      = "s3-http1"
          namespace = var.namespace
        }
      }
    }
  }
}
