# quickticket prod S3 stack — garage, single-node.
#
# Mirrors deploy/k8s/garage-dev.yaml in the quickticket repo (dev is owned
# there; prod is owned here). Object storage for image uploads. The S3
# credentials are consumed two ways from the same secret keys:
#   - GARAGE_DEFAULT_* creates the access key inside garage at first boot
#     (--default-bucket auto-creates the `quickticket` bucket and allows
#     the key on it), and
#   - BACKEND__S3__* on api/worker is how the backend authenticates.
# Both sides must stay in sync — they are the same key pair.
#
# External endpoint: garage-qt.aerosol.dev via the outbound entrypoint
# (garage_prod_irtcp in ingress.tf, :2459). The s3-http1 TLSOption it
# references is UNMANAGED — it was applied for the dev route from the
# quickticket repo's ingress-dev.yaml (2026-11-23) and lives in the same
# namespace, so prod reuses it by name. Do not redeclare it here (live
# object would conflict).

resource "kubernetes_config_map_v1" "garage_config_prod" {
  metadata {
    name      = "quickticket-garage-config-prod"
    namespace = var.namespace
  }
  data = {
    # Copied from backend/config/garage.toml with two prod deltas:
    #   - NO rpc_secret line: it is injected as the GARAGE_RPC_SECRET env
    #     var (garage's documented config override) from
    #     quickticket-secret-prod — dev's is committed to the public
    #     quickticket repo, this one must not live in a public repo or in
    #     terraform state.
    #   - prod root_domain (dev uses .garage-dev-qt.aerosol.dev).
    "garage.toml" = <<-EOT
      # https://garagehq.deuxfleurs.fr/documentation/reference-manual/configuration/
      metadata_dir = "/var/lib/garage/meta"
      data_dir = "/var/lib/garage/data"
      db_engine = "sqlite"
      replication_factor = 1

      rpc_bind_addr = "[::]:3901"
      rpc_public_addr = "127.0.0.1:3901"

      [s3_api]
      s3_region = "garage"
      api_bind_addr = "[::]:3900"
      root_domain = ".garage-qt.aerosol.dev"
    EOT
  }
}

resource "kubernetes_deployment_v1" "garage_prod" {
  metadata {
    name      = "quickticket-garage-prod"
    namespace = var.namespace
    labels    = { app = "quickticket-garage-prod" }
  }
  spec {
    replicas = 1
    strategy {
      type = "Recreate"
    }
    selector {
      match_labels = { app = "quickticket-garage-prod" }
    }
    template {
      metadata {
        labels = { app = "quickticket-garage-prod" }
      }
      spec {
        automount_service_account_token = false
        enable_service_links            = false
        container {
          name              = "garage"
          image             = "docker.io/dxflrs/garage:v2.5.0" # same as dev
          image_pull_policy = "IfNotPresent"
          command = [
            "/garage",
            "server",
            "--single-node",
            "--default-bucket",
          ]
          # named-port target for the tcp probes below + the Service. Without
          # it the probes cannot resolve "s3" and the pod never goes Ready
          # (strconv.Atoi probe errors, 2026-12-11).
          port {
            name           = "s3"
            container_port = 3900
          }
          env {
            name = "GARAGE_DEFAULT_ACCESS_KEY"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__S3__ACCESS_KEY"
              }
            }
          }
          env {
            name = "GARAGE_DEFAULT_SECRET_KEY"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "BACKEND__S3__SECRET_KEY"
              }
            }
          }
          env {
            name  = "GARAGE_DEFAULT_BUCKET"
            value = "quickticket"
          }
          # overrides the rpc_secret line absent from the configmap above
          env {
            name = "GARAGE_RPC_SECRET"
            value_from {
              secret_key_ref {
                name = "quickticket-secret-prod"
                key  = "GARAGE_RPC_SECRET"
              }
            }
          }
          readiness_probe {
            tcp_socket {
              port = "s3"
            }
            initial_delay_seconds = 5
            period_seconds        = 10
          }
          liveness_probe {
            tcp_socket {
              port = "s3"
            }
            initial_delay_seconds = 30
            period_seconds        = 20
          }
          resources {
            requests = { cpu = "25m", memory = "64Mi" }
            limits   = { cpu = "250m", memory = "256Mi" }
          }
          volume_mount {
            name       = "garage-data"
            mount_path = "/var/lib/garage"
          }
          volume_mount {
            name       = "config"
            mount_path = "/etc/garage.toml"
            sub_path   = "garage.toml"
            read_only  = true
          }
        }
        volume {
          name = "garage-data"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.garage_data_prod.metadata[0].name
          }
        }
        volume {
          name = "config"
          config_map {
            name = kubernetes_config_map_v1.garage_config_prod.metadata[0].name
          }
        }
      }
    }
  }
}

resource "kubernetes_service_v1" "garage_prod" {
  metadata {
    name      = "quickticket-garage-prod"
    namespace = var.namespace
  }
  spec {
    selector = { app = "quickticket-garage-prod" }
    port {
      name        = "s3"
      port        = 3900
      target_port = "s3"
    }
  }
}
