# quickticket prod search stack — meilisearch + one-shot index init.
#
# Mirrors the dev stack in the quickticket repo
# (deploy/k8s/meilisearch-dev.yaml + search-init-dev.yaml). Dev is owned
# there (CI-applied on every merge); prod is owned here.
#
# Clients query meilisearch directly: the backend hands out its PUBLIC_URL
# (search-qt.aerosol.dev, routed in ingress.tf) plus a search-only key that
# meilisearch derives from BACKEND__SEARCH__MASTER_API_KEY — so that key
# must exist in quickticket-secret-prod before rollout (optional:false).

resource "kubernetes_deployment_v1" "meilisearch_prod" {
  metadata {
    name      = "quickticket-meilisearch-prod"
    namespace = var.namespace
    labels    = { app = "quickticket-meilisearch-prod" }
  }
  spec {
    replicas = 1
    strategy {
      type = "Recreate"
    }
    selector {
      match_labels = { app = "quickticket-meilisearch-prod" }
    }
    template {
      metadata {
        labels = { app = "quickticket-meilisearch-prod" }
      }
      spec {
        automount_service_account_token = false
        enable_service_links            = false
        container {
          name              = "meilisearch"
          image             = "docker.io/getmeili/meilisearch:v1.60.1" # same as dev
          image_pull_policy = "IfNotPresent"
          port {
            name           = "http"
            container_port = 7700
          }
          env {
            name = "MEILI_MASTER_KEY"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__SEARCH__MASTER_API_KEY"
              }
            }
          }
          # Renovate bumps meili minors frequently; meili refuses to boot on
          # an older db format without this flag (1.59 -> 1.60.1 crashloop,
          # 2026-12-11: "database version is incompatible with your current
          # engine version"). No-op when the format already matches.
          env {
            name  = "MEILI_UPGRADE_DB"
            value = "true"
          }
          # Production mode requires a master key and quiets dev logging.
          env {
            name  = "MEILI_ENV"
            value = "production"
          }
          env {
            name  = "MEILI_NO_ANALYTICS"
            value = "true"
          }
          env {
            name  = "MEILI_DB_PATH"
            value = "/meili_data/data"
          }
          readiness_probe {
            http_get {
              path = "/health"
              port = "http"
            }
            initial_delay_seconds = 5
            period_seconds        = 10
          }
          liveness_probe {
            http_get {
              path = "/health"
              port = "http"
            }
            initial_delay_seconds = 30
            period_seconds        = 20
          }
          resources {
            requests = { cpu = "25m", memory = "128Mi" }
            limits   = { cpu = "500m", memory = "512Mi" }
          }
          volume_mount {
            name       = "meili-data"
            mount_path = "/meili_data"
          }
        }
        volume {
          name = "meili-data"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.meilisearch_data_prod.metadata[0].name
          }
        }
      }
    }
  }
}

resource "kubernetes_service_v1" "meilisearch_prod" {
  metadata {
    name      = "quickticket-meilisearch-prod"
    namespace = var.namespace
  }
  spec {
    selector = { app = "quickticket-meilisearch-prod" }
    port {
      name        = "http"
      port        = 7700
      target_port = 7700
    }
  }
}

# One-shot init (creates the search-only key + indexes), same command as the
# dev Job in the quickticket repo. Runs once at creation; TF replaces it if
# the spec ever changes. Deliberately NO ttlSecondsAfterFinished — a TTL
# would delete the completed Job behind terraform's back and churn on every
# plan. Runs against the pinned prod image on purpose (never :dev).
resource "kubernetes_job_v1" "search_init_prod" {
  metadata {
    name      = "quickticket-search-init-prod"
    namespace = var.namespace
    labels    = { app = "quickticket-search-init-prod" }
  }
  # init-key + init-indexes take ~70-80s per run (pod boot + meili round-trips);
  # the provider's default job-completion wait is ~60s and errors "not in
  # complete state" right as the job succeeds. Both applies hit exactly this
  # race — the job itself completed fine (and is idempotent: second run said
  # "key/index up to date"). Give the wait room to match reality.
  timeouts {
    create = "10m"
    update = "10m"
  }
  spec {
    backoff_limit           = 3
    active_deadline_seconds = 300
    template {
      metadata {
        labels = { app = "quickticket-search-init-prod" }
      }
      spec {
        automount_service_account_token = false
        enable_service_links            = false
        restart_policy                  = "Never"
        container {
          name              = "search-init"
          image             = "ghcr.io/thegamecracks/quickticket-api:1.0.0" # PROMOTION: bump with api_prod
          image_pull_policy = "IfNotPresent"
          command           = ["sh", "-c", "quickticket search init-key && quickticket search init-indexes"]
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
          resources {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "250m", memory = "256Mi" }
          }
        }
      }
    }
  }
}
