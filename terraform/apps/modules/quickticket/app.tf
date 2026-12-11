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
          name              = "api"
          # PROMOTION = bump this tag in a PR (Atlantis plans/applies it)
          image             = "ghcr.io/thegamecracks/quickticket-api:1.0.0"
          image_pull_policy = "IfNotPresent"
          command = ["sh", "-c", "alembic upgrade head && quickticket run"]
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
          env {
            name  = "BACKEND__SECURITY__ALLOWED_HOSTS"
            value = "[\"quickticket.aerosol.dev\"]"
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
      name       = "http"
      port       = 8000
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
    # same as before
    replicas = 0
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
          name              = "web"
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
      name       = "http"
      port       = 80
      target_port = "http"
    }
  }
}
