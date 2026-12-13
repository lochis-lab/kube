# --------------------------------------------------------------- api (prod) --
resource "kubernetes_deployment_v1" "api_prod" {
  metadata {
    name      = "quickticket-prod"
    namespace = var.namespace
    labels    = { app = "quickticket-prod" }
  }
  spec {
    replicas = 1
    strategy {
      type = "Recreate"
    }
    selector {
      match_labels = { app = "quickticket-prod" }
    }
    template {
      metadata {
        labels = { app = "quickticket-prod" }
      }
      spec {
        automount_service_account_token = false
        enable_service_links            = false
        container {
          name = "api"
          # PROMOTION = bump this tag in a PR (Atlantis plans/applies it)
          image             = "ghcr.io/thegamecracks/quickticket-api:1.0.0"
          image_pull_policy = "IfNotPresent"
          command           = ["sh", "-c", "alembic upgrade head && quickticket run"]
          port {
            name           = "http"
            container_port = 8000
          }
          env {
            name = "POSTGRES_PASSWORD"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "POSTGRES_PASSWORD"
              }
            }
          }
          env {
            name = "REDIS_PASSWORD"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "REDIS_PASSWORD"
              }
            }
          }
          env {
            name  = "BACKEND__DB__URL"
            value = "postgresql+psycopg://quickticket:$(POSTGRES_PASSWORD)@quickticket-postgres-prod.${var.namespace}.svc.cluster.local:5432/quickticket"
          }
          env {
            name  = "BACKEND__CACHE__URL"
            value = "redis://default:$(REDIS_PASSWORD)@quickticket-redis-prod.${var.namespace}.svc.cluster.local:6379/0"
          }
          # Task queue: the API enqueues sync_event (search) and
          # send_ticket_emails tasks on request teardown; without these
          # asynctasq defaults to localhost:6379 and every dispatch fails
          # ("Failed to dispatch task ... Connection refused"). Mirrors
          # worker_prod below and deploy/k8s/api-dev.yaml in the app repo.
          env {
            name  = "ASYNCTASQ_DRIVER"
            value = "redis"
          }
          env {
            name  = "ASYNCTASQ_REDIS_URL"
            value = "redis://default:$(REDIS_PASSWORD)@quickticket-redis-prod.${var.namespace}.svc.cluster.local:6379/0"
          }
          env {
            name  = "BACKEND__SECURITY__ALLOWED_HOSTS"
            value = "[\"quickticket.aerosol.dev\"]"
          }
          # Search: URL is in-cluster for the pod; PUBLIC_URL is what
          # /api/search/config hands to browsers (routed in ingress.tf).
          env {
            name  = "BACKEND__SEARCH__URL"
            value = "http://quickticket-meilisearch-prod.${var.namespace}.svc.cluster.local:7700"
          }
          env {
            name  = "BACKEND__SEARCH__PUBLIC_URL"
            value = "https://search-qt.aerosol.dev"
          }
          env {
            name = "BACKEND__SEARCH__MASTER_API_KEY"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SEARCH__MASTER_API_KEY"
              }
            }
          }
          # S3 (garage): all four values live in quickticket-secret-prod,
          # mirroring the dev secret layout. The access/secret pair is the
          # SAME pair garage itself boots with (GARAGE_DEFAULT_* in s3.tf).
          env {
            name = "BACKEND__S3__URL"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__S3__URL"
              }
            }
          }
          env {
            name = "BACKEND__S3__REGION"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__S3__REGION"
              }
            }
          }
          env {
            name = "BACKEND__S3__ACCESS_KEY"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__S3__ACCESS_KEY"
              }
            }
          }
          env {
            name = "BACKEND__S3__SECRET_KEY"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__S3__SECRET_KEY"
              }
            }
          }
          # Prod hardening — settings.py defaults these to insecure values
          # (debug on, profiling on, builtin test frontend); dev relies on
          # those defaults, prod must not.
          env {
            name  = "BACKEND__LOG__DEBUG"
            value = "0"
          }
          env {
            name  = "BACKEND__LOG__PROFILING"
            value = "0"
          }
          env {
            name  = "BACKEND__FRONTEND__BUILTIN"
            value = "0"
          }
          # Sessions / CSRF / cookie encryption: fresh-random, set in
          # quickticket-secret-prod (Rancher/kubectl, unmanaged here).
          env {
            name = "BACKEND__SECURITY__SESSION_SECRET"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SECURITY__SESSION_SECRET"
              }
            }
          }
          env {
            name = "BACKEND__SECURITY__COOKIE_ENCRYPTION_SECRETS"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SECURITY__COOKIE_ENCRYPTION_SECRETS"
              }
            }
          }
          env {
            name = "BACKEND__SECURITY__CSRF_SECRET"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SECURITY__CSRF_SECRET"
              }
            }
          }
          # Pods (traefik) are the only proxies in front of the api — same
          # pod-CIDR trust dev uses.
          env {
            name = "BACKEND__SECURITY__TRUSTED_PROXIES"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SECURITY__TRUSTED_PROXIES"
              }
            }
          }
          # OIDC: same Keycloak realm as dev (sso.thegamecracks.xyz,
          # realm quickticket); client redirect allowlist covers the prod
          # host. Frontend redirect URIs are prod-host-only.
          env {
            name = "BACKEND__OPENID__CLIENT_ID"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__OPENID__CLIENT_ID"
              }
            }
          }
          env {
            name = "BACKEND__OPENID__CLIENT_SECRET"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__OPENID__CLIENT_SECRET"
              }
            }
          }
          env {
            name = "BACKEND__OPENID__DISCOVERY_URL"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__OPENID__DISCOVERY_URL"
              }
            }
          }
          env {
            name = "BACKEND__FRONTEND__REDIRECT_URIS"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__FRONTEND__REDIRECT_URIS"
              }
            }
          }
          env {
            name = "BACKEND__FRONTEND__DEFAULT_REDIRECT_URI"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__FRONTEND__DEFAULT_REDIRECT_URI"
              }
            }
          }
          # Stripe: test-mode keys copied from dev for now; unset settings
          # mean checkout/webhook 503. Swap live keys before real payments.
          env {
            name = "BACKEND__STRIPE__API_KEY"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__STRIPE__API_KEY"
              }
            }
          }
          env {
            name = "BACKEND__STRIPE__WEBHOOK_SECRET"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__STRIPE__WEBHOOK_SECRET"
              }
            }
          }
          # SMTP: unset settings make ticket emails fall back to
          # LogEmailSender (log only). Values live in
          # quickticket-secret-prod (Rancher/kubectl, unmanaged here),
          # mirroring the dev secret layout; port 465 implies implicit TLS.
          env {
            name = "BACKEND__SMTP__HOST"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SMTP__HOST"
              }
            }
          }
          env {
            name = "BACKEND__SMTP__PORT"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SMTP__PORT"
              }
            }
          }
          env {
            name = "BACKEND__SMTP__USERNAME"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SMTP__USERNAME"
              }
            }
          }
          env {
            name = "BACKEND__SMTP__PASSWORD"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SMTP__PASSWORD"
              }
            }
          }
          env {
            name = "BACKEND__SMTP__FROM_EMAIL"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SMTP__FROM_EMAIL"
              }
            }
          }
          env {
            name  = "FORCE_COLOR"
            value = "1"
          }
          readiness_probe {
            tcp_socket {
              port = "http"
            }
            initial_delay_seconds = 5
            period_seconds        = 10
          }
          liveness_probe {
            tcp_socket {
              port = "http"
            }
            initial_delay_seconds = 30
            period_seconds        = 20
          }
          resources {
            requests = { cpu = "100m", memory = "256Mi" }
            limits   = { cpu = "1", memory = "1Gi" }
          }
        }
      }
    }
  }
}

resource "kubernetes_service_v1" "api_prod" {
  metadata {
    name      = "quickticket-prod"
    namespace = var.namespace
  }
  spec {
    selector = { app = "quickticket-prod" }
    port {
      name        = "http"
      port        = 8000
      target_port = "http"
    }
  }
}

# -------------------------------------------------------------- web (prod) --
resource "kubernetes_deployment_v1" "web_prod" {
  metadata {
    name      = "quickticket-prod-web"
    namespace = var.namespace
    labels    = { app = "quickticket-prod-web" }
  }
  spec {
    replicas = 1
    selector {
      match_labels = { app = "quickticket-prod-web" }
    }
    template {
      metadata {
        labels = { app = "quickticket-prod-web" }
      }
      spec {
        automount_service_account_token = false
        enable_service_links            = false
        container {
          name = "web"
          # PROMOTION = bump this tag in the same PR as the api tag above
          image             = "ghcr.io/thegamecracks/quickticket-web:1.0.0"
          image_pull_policy = "IfNotPresent"
          port {
            name           = "http"
            container_port = 80
          }
          readiness_probe {
            tcp_socket {
              port = "http"
            }
            initial_delay_seconds = 3
            period_seconds        = 10
          }
          liveness_probe {
            tcp_socket {
              port = "http"
            }
            initial_delay_seconds = 15
            period_seconds        = 20
          }
          resources {
            requests = { cpu = "10m", memory = "32Mi" }
            limits   = { cpu = "200m", memory = "128Mi" }
          }
        }
      }
    }
  }
}

resource "kubernetes_service_v1" "web_prod" {
  metadata {
    name      = "quickticket-prod-web"
    namespace = var.namespace
  }
  spec {
    selector = { app = "quickticket-prod-web" }
    port {
      name        = "http"
      port        = 80
      target_port = "http"
    }
  }
}

# ------------------------------------------------------------ worker (prod) --
# Mirrors deploy/k8s/worker-dev.yaml in the quickticket repo: same env
# contract as the api (search + OpenID refs) plus the asynctasq redis
# driver. Without it, prod queue tasks (emails, search indexing) enqueue
# forever and never run. No ports/probes by design (same as dev).
resource "kubernetes_deployment_v1" "worker_prod" {
  metadata {
    name      = "quickticket-worker-prod"
    namespace = var.namespace
    labels    = { app = "quickticket-worker-prod" }
  }
  spec {
    replicas = 1
    strategy {
      type = "Recreate"
    }
    selector {
      match_labels = { app = "quickticket-worker-prod" }
    }
    template {
      metadata {
        labels = { app = "quickticket-worker-prod" }
      }
      spec {
        automount_service_account_token = false
        enable_service_links            = false
        container {
          name              = "worker"
          image             = "ghcr.io/thegamecracks/quickticket-api:1.0.0" # PROMOTION: bump with api_prod
          image_pull_policy = "IfNotPresent"
          command           = ["quickticket", "worker"]
          env {
            name = "POSTGRES_PASSWORD"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "POSTGRES_PASSWORD"
              }
            }
          }
          env {
            name = "REDIS_PASSWORD"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "REDIS_PASSWORD"
              }
            }
          }
          env {
            name  = "BACKEND__DB__URL"
            value = "postgresql+psycopg://quickticket:$(POSTGRES_PASSWORD)@quickticket-postgres-prod.${var.namespace}.svc.cluster.local:5432/quickticket"
          }
          env {
            name  = "BACKEND__CACHE__URL"
            value = "redis://default:$(REDIS_PASSWORD)@quickticket-redis-prod.${var.namespace}.svc.cluster.local:6379/0"
          }
          env {
            name  = "ASYNCTASQ_DRIVER"
            value = "redis"
          }
          env {
            name  = "ASYNCTASQ_REDIS_URL"
            value = "redis://default:$(REDIS_PASSWORD)@quickticket-redis-prod.${var.namespace}.svc.cluster.local:6379/0"
          }
          env {
            name  = "BACKEND__SEARCH__URL"
            value = "http://quickticket-meilisearch-prod.${var.namespace}.svc.cluster.local:7700"
          }
          env {
            name  = "BACKEND__SEARCH__PUBLIC_URL"
            value = "https://search-qt.aerosol.dev"
          }
          env {
            name = "BACKEND__SEARCH__MASTER_API_KEY"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SEARCH__MASTER_API_KEY"
              }
            }
          }
          env {
            name = "BACKEND__OPENID__CLIENT_ID"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__OPENID__CLIENT_ID"
              }
            }
          }
          env {
            name = "BACKEND__OPENID__CLIENT_SECRET"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__OPENID__CLIENT_SECRET"
              }
            }
          }
          env {
            name = "BACKEND__OPENID__DISCOVERY_URL"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__OPENID__DISCOVERY_URL"
              }
            }
          }
          # SMTP: the worker is where ticket emails are actually sent
          # (tasks/tickets.py -> EmailSenderDep); without these the sender
          # falls back to LogEmailSender. Same secret keys as api_prod.
          env {
            name = "BACKEND__SMTP__HOST"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SMTP__HOST"
              }
            }
          }
          env {
            name = "BACKEND__SMTP__PORT"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SMTP__PORT"
              }
            }
          }
          env {
            name = "BACKEND__SMTP__USERNAME"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SMTP__USERNAME"
              }
            }
          }
          env {
            name = "BACKEND__SMTP__PASSWORD"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SMTP__PASSWORD"
              }
            }
          }
          env {
            name = "BACKEND__SMTP__FROM_EMAIL"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SMTP__FROM_EMAIL"
              }
            }
          }
          env {
            name  = "FORCE_COLOR"
            value = "1"
          }
          resources {
            requests = { cpu = "50m", memory = "128Mi" }
            limits   = { cpu = "500m", memory = "512Mi" }
          }
        }
      }
    }
  }
}
