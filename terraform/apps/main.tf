module "audiobookshelf" {
  source           = "./modules/audiobookshelf"
  namespace        = kubernetes_namespace_v1.audiobookshelf.metadata[0].name
  nfs_media_server = var.nfs_media_server
}

module "searxng" {
  source             = "./modules/searxng"
  namespace          = kubernetes_namespace_v1.searxng.metadata[0].name
  searxng_secret     = var.searxng_secret
  webshare_proxy_url = var.webshare_proxy_url
}

module "dealchis" {
  source    = "./modules/dealchis"
  namespace = kubernetes_namespace_v1.dealchis.metadata[0].name
}

module "osu_tracker" {
  source             = "./modules/osu-tracker"
  namespace          = kubernetes_namespace_v1.osu_tracker.metadata[0].name
  osu_mongodb_uri    = var.osu_mongodb_uri
  osu_client_secret  = var.osu_client_secret
  osu_session_secret = var.osu_session_secret
}

module "homeassistant" {
  source    = "./modules/homeassistant"
  namespace = kubernetes_namespace_v1.homeassistant.metadata[0].name
}

module "cloudreve" {
  source           = "./modules/cloudreve"
  namespace        = kubernetes_namespace_v1.cloudreve.metadata[0].name
  nfs_media_server = var.nfs_media_server
}

module "firecrawl" {
  source    = "./modules/firecrawl"
  namespace = kubernetes_namespace_v1.firecrawl.metadata[0].name
}

module "n8n" {
  source    = "./modules/n8n"
  namespace = kubernetes_namespace_v1.n8n.metadata[0].name
}

module "paloch" {
  source    = "./modules/paloch"
  namespace = kubernetes_namespace_v1.paloch.metadata[0].name
}

# Adopted in place from portainer stack 192 (import ceremony — see PR body).
# Stays in ns default: consumer is osu-tracker (svc DNS).
module "mongo" {
  source        = "./modules/mongo"
  namespace     = "default"
  root_password = var.mongo_root_password
}

# Recreated in ns vocard (was default, portainer stack 363) — cutover runbook
# in the PR: delete old default-ns lavalink BEFORE apply (alias name clash).
module "lavalink" {
  source                 = "./modules/lavalink"
  namespace              = kubernetes_namespace_v1.vocard.metadata[0].name
  password               = var.lavalink_server_password
  spotify_client_id      = var.lavalink_spotify_client_id
  spotify_client_secret  = var.lavalink_spotify_client_secret
  yt_oauth_refresh_token = var.lavalink_yt_oauth_refresh_token
}

module "vocard" {
  source    = "./modules/vocard"
  namespace = kubernetes_namespace_v1.vocard.metadata[0].name
}

module "headscale" {
  source    = "./modules/headscale"
  namespace = kubernetes_namespace_v1.headscale.metadata[0].name
}

# Prod Postgres stack intentionally not managed yet (stuck Terminating PVC) —
# see module header + PR body.
module "quickticket" {
  source    = "./modules/quickticket"
  namespace = kubernetes_namespace_v1.quickticket.metadata[0].name
}

# Replaces pterodactyl (ns pterodactyl stays live until the wings cutover).
module "pelican" {
  source    = "./modules/pelican"
  namespace = kubernetes_namespace_v1.pelican.metadata[0].name
}

# openGym — passkey workout tracker, no secrets required (RP_ID/ORIGIN are
# public config). Tunnel route + DNS live in terraform/platform.
module "opengym" {
  source    = "./modules/opengym"
  namespace = kubernetes_namespace_v1.opengym.metadata[0].name
}

# Roam: Pi Roam on the happy-agent-01 VM. Static Endpoints + IngressRoute on
# websecure (modules/roam), tailnet/LAN-only: no Cloudflare tunnel entry. The
# name resolves through the Pi-hole and headscale split-DNS records.
module "roam" {
  source    = "./modules/roam"
  namespace = kubernetes_namespace_v1.roam.metadata[0].name
}

# ntfy — tailnet-only push notifications (see modules/ntfy/main.tf header)
module "ntfy" {
  source    = "./modules/ntfy"
  namespace = kubernetes_namespace_v1.ntfy.metadata[0].name
}

# mattermost — tailnet-only automation HQ / chat (see modules/mattermost/main.tf header)
module "mattermost" {
  source    = "./modules/mattermost"
  namespace = kubernetes_namespace_v1.mattermost.metadata[0].name
}
