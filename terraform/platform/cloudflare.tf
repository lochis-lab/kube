resource "random_password" "tunnel_secret_seed" { length = 32 }

resource "cloudflare_zero_trust_tunnel_cloudflared" "lochis" {
  account_id    = var.cloudflare_account_id
  name          = "lochis-k3s"
  config_src    = "cloudflare"
  tunnel_secret = base64sha256(random_password.tunnel_secret_seed.result)
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "lochis" {
  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.lochis.id

  config = {
    # move to have vanderloch.com as top level origin server name
    # ingresses don't have to necessarily match the TLS handshake that cloudflare tunnel does
    # vanderloch.com can do the handshake for aerosol.dev too
    origin_request = {
      origin_server_name = "vanderloch.com"
    }
    ingress = [
      { hostname = "osutracker.vanderloch.com", service = "https://traefik.traefik.svc.cluster.local:443" },
      { hostname = "spookic.vanderloch.com", service = "https://traefik.traefik.svc.cluster.local:443" },
      { hostname = "paloch.vanderloch.com", service = "https://traefik.traefik.svc.cluster.local:443" },
      { hostname = "abs.vanderloch.com", service = "https://traefik.traefik.svc.cluster.local:443" },
      # k3s revival 2026-11-16: the frontend pod (auto-school-frontend-dev) is
      # the production server again; the vinext Worker is being retired.
      { hostname = "school.vanderloch.com", service = "https://traefik.traefik.svc.cluster.local:443" },
      { hostname = "devschool.vanderloch.com", service = "https://traefik.traefik.svc.cluster.local:443" },
      # k3s revival 2026-11-16: authentik auth host moves onto the tunnel —
      # forward-auth was broken by stale :2459 in the authentik provider
      # external_host / outpost authentik_host / tenant base_url (all fixed
      # to clean URLs 2026-11-16), so auth must now answer on 443. The manual
      # A record for auth.vanderloch.com must be removed before/at apply —
      # A + proxied CNAME cannot coexist.
      { hostname = "auth.vanderloch.com", service = "https://traefik.traefik.svc.cluster.local:2459" },
      # cloudreve: back on the tunnel (tailscale-only 2026-12-14 to 2026-12-22,
      # PR #205). The vanderloch.com zone still challenges every proxied host,
      # so non-browser clients (desktop/WebDAV/mobile) stay 403 until a WAF
      # skip rule covers this hostname.
      { hostname = "cloudreve.vanderloch.com", service = "https://traefik.traefik.svc.cluster.local:443" },
      { hostname = "gym.vanderloch.com", service = "https://traefik.traefik.svc.cluster.local:443" },

      { hostname = "qt-dev.aerosol.dev", service = "https://traefik.traefik.svc.cluster.local:443" },
      { hostname = "quickticket.aerosol.dev", service = "https://traefik.traefik.svc.cluster.local:443" },
      { hostname = "search-dev-qt.aerosol.dev", service = "https://traefik.traefik.svc.cluster.local:443" },
      # quickticket prod search — browsers query meilisearch directly; the
      # Host-routed IngressRoute lives in terraform/apps (modules/quickticket
      # /ingress.tf, quickticket-meilisearch-prod). Same shape as dev.
      { hostname = "search-qt.aerosol.dev", service = "https://traefik.traefik.svc.cluster.local:443" },
      { service = "http_status:404" }
    ]
  }
}

# cloudflared connector for the remotely-managed tunnel. Ingress rules live in
# cloudflare_zero_trust_tunnel_cloudflared_config above; the chart only runs the
# daemon (it wraps the token into a Secret + rolls pods on token change).
resource "helm_release" "cloudflared" {
  name             = "cloudflared"
  namespace        = "cloudflare"
  create_namespace = true

  repository = "https://cloudflare.github.io/helm-charts"
  chart      = "cloudflare-tunnel-remote"
  version    = "0.1.2"

  values = [yamlencode({
    replicaCount = 2
    image        = { tag = "2026.12.2" } # chart default is 'latest' — pin it
    cloudflare = {
      tunnel_token = base64encode(jsonencode({
        a = cloudflare_zero_trust_tunnel_cloudflared.lochis.account_tag
        t = cloudflare_zero_trust_tunnel_cloudflared.lochis.id
        s = base64sha256(random_password.tunnel_secret_seed.result)
      }))
    }
  })]

  wait    = true
  timeout = 300
}

resource "cloudflare_dns_record" "osutracker" {
  zone_id = var.cloudflare_zone_id_vanderloch
  name    = "osutracker"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1 # 1 = 'automatic' (proxied records are Auto anyway)
  proxied = true
}

resource "cloudflare_dns_record" "spookic" {
  zone_id = var.cloudflare_zone_id_vanderloch
  name    = "spookic"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "paloch" {
  zone_id = var.cloudflare_zone_id_vanderloch
  name    = "paloch"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "abs" {
  zone_id = var.cloudflare_zone_id_vanderloch
  name    = "abs"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

# school (auto-school) — Cutover note: the zone currently has a GREY A record
# for `school` pointing at the WAN IP (direct :2459 DNAT). The CF API rejects
# creating this CNAME while that A record exists — delete the grey A in the
# dashboard FIRST, then `atlantis apply -p terraform-platform`. Rollback =
# delete this record + recreate the grey A (site serves on :2459 again).
# Ordering with the app: the IngressRoute already binds entrypoint `outbound`
# with the authentik forwardauth chain — unchanged by this PR (clerk flip is
# a later, separate change; see auto-school docs/planning/clerk-migration.md §9).
resource "cloudflare_dns_record" "school" {
  zone_id = var.cloudflare_zone_id_vanderloch
  name    = "school"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

# auth (authentik) — k3s revival 2026-11-16: the forward-auth flow redirects
# unauthenticated requests to https://auth.vanderloch.com (no port, all three
# stale :2459 configs fixed in authentik). Served by the authentik IngressRoute
# in ns authentik via traefik websecure (2459), same shape as school.
# The dashboard-created A record for this name must be removed first —
# A + proxied CNAME cannot coexist on the same record name.
resource "cloudflare_dns_record" "auth" {
  zone_id = var.cloudflare_zone_id_vanderloch
  name    = "auth"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

# devschool (auto-school DEV) — the homelab dev environment
# (frontend-dev deployment, authentik auth, homelab PG, dev R2 bucket
# `dev-autoschool-media`). Same 2459 outbound entrypoint as prod; traefik
# routes by Host to the auto-school-dev IngressRoute. No grey-A conflict:
# the subdomain is new, so the CNAME creates cleanly.
resource "cloudflare_dns_record" "devschool" {
  zone_id = var.cloudflare_zone_id_vanderloch
  name    = "devschool"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

# gym (opengym) — new subdomain, no grey-A conflict expected (cf. school note
# above if the CNAME create is rejected: a dashboard A record must be deleted
# before a proxied CNAME can exist on the same name).
resource "cloudflare_dns_record" "opengym" {
  zone_id = var.cloudflare_zone_id_vanderloch
  name    = "gym"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "qt-dev" {
  zone_id = var.cloudflare_zone_id_aerosol
  name    = "qt-dev"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "search-dev-qt" {
  zone_id = var.cloudflare_zone_id_aerosol
  name    = "search-dev-qt"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "quickticket" {
  zone_id = var.cloudflare_zone_id_aerosol
  name    = "quickticket"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

resource "cloudflare_dns_record" "search-qt" {
  zone_id = var.cloudflare_zone_id_aerosol
  name    = "search-qt"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

# cloudreve (file storage) - re-added to the tunnel; PR #205 had made it
# tailscale-only. Clean create: no A/CNAME exists for this name (the
# split-DNS entry in variables.tf is dropped in the same apply).
resource "cloudflare_dns_record" "cloudreve" {
  zone_id = var.cloudflare_zone_id_vanderloch
  name    = "cloudreve"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.lochis.id}.cfargotunnel.com"
  type    = "CNAME"
  ttl     = 1
  proxied = true
}

output "tunnel_token" {
  # v5 provider dropped the `.token` attribute — the token is just base64 JSON
  # {a: account_tag, t: tunnel id, s: secret}; rebuild it from known values.
  value = base64encode(jsonencode({
    a = cloudflare_zero_trust_tunnel_cloudflared.lochis.account_tag
    t = cloudflare_zero_trust_tunnel_cloudflared.lochis.id
    s = base64sha256(random_password.tunnel_secret_seed.result)
  }))
  sensitive = true
}
