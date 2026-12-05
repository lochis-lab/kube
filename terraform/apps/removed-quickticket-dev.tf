# QuickTicket dev app tier handover (2026-12-05).
#
# The four addresses below leave Terraform management WITHOUT being destroyed:
# the quickticket repo now owns the dev api/web workloads as
# deploy/k8s/api-dev.yaml + web-dev.yaml, kubectl-applied by its CI
# (docker-backend.yml) on every merge to main. Same intent as the auto-school
# handover (PR #157, manual state rm) but as removed blocks so the handover
# is plan-visible and the destroy-trap (config deleted while state still
# tracks the objects — the 2026-10-28 incident) cannot fire by construction.
#
# terraform/ still owns everything else quickticket: namespace, dev/prod
# Postgres/Redis + PVCs, the TCP routes, the HTTP routes, and the prod app
# tier. The dev HTTP route references the handed-over services by literal
# name, so it needs no change.

removed {
  from = module.quickticket.kubernetes_deployment_v1.api_dev

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.quickticket.kubernetes_service_v1.api_dev

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.quickticket.kubernetes_deployment_v1.web_dev

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.quickticket.kubernetes_service_v1.web_dev

  lifecycle {
    destroy = false
  }
}
