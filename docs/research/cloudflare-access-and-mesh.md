# Cloudflare Access and Cloudflare Mesh for a homelab: decision document

Retrieved 2026-12-22 from primary sources unless labelled (secondary). Citations are bracketed keys that resolve to section 9.
Names: WARP is now Cloudflare One Client, WARP Connector is now Cloudflare Mesh (docs nav labels it beta), Zero Trust dashboard is Cloudflare One [S1][S4].
Anything not confirmed against a primary source is marked (unverified). This is research, not legal advice.

## 1. TL;DR

- Access does per-app, per-person access over the internet with no VPN and no client install: one Access application per public hostname behind the existing Tunnel, an Allow policy listing emails or an Access group, login through authentik (OIDC) or One-Time PIN [S14][S15][S16][S22][S24].
- Native apps (Cloudreve WebDAV, Audiobookshelf, Home Assistant) cannot complete the browser redirect. Options: service token headers where the client can send them (rclone WebDAV can [R1], Cloudreve's own clients: see 3.6), or the Cloudflare One Client with "Authenticate with Cloudflare One Client" (beta) [S19][S20][S26].
- Fix the zone-wide managed challenge first. WAF and bot phases run before the Access check, so non-browser clients get the 403 before Access is consulted. Bot Fight Mode cannot be skipped per hostname, custom rules, Managed Rules and Security Level can [S40][S42][S43][S45].
- Do not replace Headscale with Mesh now. Mesh is beta [S1], every packet relays through Cloudflare [S2][S3], Cloudflare says the One Client and Tailscale on one device cause unpredictable behavior and tells you to disable one of them [S9], and split DNS (Gateway resolver policies) is Enterprise-only [S34].
- Recommended: hybrid. Keep Headscale as the tailnet for admin and family devices, put Access in front of select public hostnames for sharing, add a Mesh node only for a concrete need (for example a work laptop that may only run the One Client).
- Free tier is sufficient: 50 Zero Trust users [S13], 50 Mesh nodes per account [S12], 500 Access applications, 50 identity providers [S12].
- Legal: the CDN Service-Specific Terms still allow Cloudflare to limit the CDN when it is used without paid products to serve video or a disproportionate share of large files [S50]. Keep audiobook streaming and bulk Cloudreve transfers off the proxy.
- Proxied requests are capped at 100 MB on Free and Pro [S48]. Cloudreve needs chunked upload per storage policy [C1].

## 2. Today vs target

| Area | Today | Target |
| --- | --- | --- |
| Edge | Traefik `websecure` + two DNAT'd high ports, one Tunnel with 2 cloudflared replicas, Terraform provider v5 [repo] | Unchanged. Access sits in front of selected tunnel hostnames [S16] |
| Remote access | Headscale tailnet, MagicDNS with hand-maintained `extra_records`, split DNS to Pi-hole [repo] | Unchanged for admin and family devices |
| Sharing | None. Apps are public or tailnet-only | Selected apps reachable from the internet after an Access login |
| Zone problem | vanderloch.com answers a managed challenge on every proxied hostname [repo] | Cause identified in Security Events, then removed or skipped per hostname [S45] |
| IaC | Tunnel, ingress, DNS CNAMEs in `terraform/platform` | Add Access apps, policies, IdPs, service tokens, WAF ruleset |

## 3. Cloudflare Access

### 3.1 Core model

- Access is an identity-aware proxy in front of the origin. Public hostname apps need an active zone in the account (full or partial CNAME setup) [S14][S16].
- Policy building blocks: one action per policy (Allow, Block, Bypass, Service Auth), rule types Include (OR, at least one required), Require (AND), Exclude (NOT) [S15].
- Selectors include Emails, Emails ending in, Access rule groups (reusable sets of identities), Login methods, Country, IP ranges, Everyone, Identity provider groups (only shown for Entra ID, GitHub, Google, Okta or SCIM), OIDC claim (generic OIDC), Service Token, Device posture, Warp, Gateway, Valid certificate, Common Name [S15][S33].
- Order of evaluation: Service Auth and Bypass first, then Block and Allow top to bottom, evaluation stops at the first Allow or Block match [S15].
- Deny by default: a user must match an Allow policy [S16]. Bypass disables enforcement and is not logged [S15].
- Session: IdP login produces a global JWT cookie on `<team>.cloudflareaccess.com` and an application JWT cookie (`CF_Authorization`) on the app domain. Every request is checked for a valid application token [S17][S16].
- Durations: global 15 minutes to 1 month (default 24 hours), application immediate to 1 month (default 24 hours), per-policy override, checked most specific first [S19].
- App Launcher: disabled by default, enabled with a policy, lives at `<team>.cloudflareaccess.com`, shows tiles for apps the user may open [S27]. Bookmarks show non-Access links in the same launcher, bookmark policies only control visibility [S28].

### 3.2 Identity providers

- Multiple IdPs can be configured at once. New Zero Trust organizations get the Cloudflare IdP by default, One-Time PIN must be added [S22][S23].
- authentik has a dedicated guide: provider type OAuth2/OIDC, scopes `openid email profile`, endpoints under `/application/o/authorize/`, `/application/o/token/`, `/application/o/<slug>/jwks/` [S24]. The token and certificate endpoints must not be behind interactive challenges [S24].
- With a generic or authentik OIDC IdP, group matching uses the OIDC claim selector [S15]. Headscale cannot use OIDC groups in ACLs [H1], so group logic would live in Access, not the tailnet policy.
- One-Time PIN: single use, expires 10 minutes after request, email is only sent if a policy allows the address, mail scanners can consume the code, sender `noreply@notify.cloudflare.com` [S23].
- OTP gotchas: "Include + Login Methods = One-time PIN" lets anyone with an email in, so list addresses explicitly [S15]. If a user last logged in with OTP, IdP group memberships are not evaluated [S19][S23].
- IdP limit is 50 per account, raisable on Enterprise [S12].

### 3.3 Free plan limits and seat counting

| Item | Limit | Source |
| --- | --- | --- |
| Zero Trust Free users | 50. Pay-as-you-go has no limit at $7 per user per month | [S13] |
| Included on Free | ZTNA, Secure Web Gateway, DEX, connector software, device client | [S13] |
| Log retention on Free | up to 24 hours | [S13] |
| Access applications | 500 (bookmarks are created as Access applications, no separate limit is listed) | [S12][S28] |
| Reusable policies / rules per app / domains per app | 500 / 1,000 / 50 | [S12] |
| Identity providers / service tokens / rule groups | 50 / 1,000 / 300 | [S12] |
| WAF custom rules on Free | 5 rules | [S41] |

- Seats are consumed per identity on an authentication event (any Access login, or a device connecting to Gateway). One seat per user regardless of how many apps or logins [S21][S39].
- A removed user frees the seat but can log in again if policy allows [S21]. Seat expiration is off by default, can be set from 1 month to 1 year [S21].
- Service tokens allow access without consuming seats [S21].

### 3.4 Recipe: select people, select apps

Per shared app (all of it expressible in Terraform, see section 7):

1. Keep or add the tunnel ingress rule and proxied CNAME [repo][S16].
2. Create one `self_hosted` Access application for the hostname. Pin `allowed_idps` (for example authentik + OTP). Set a session duration [S16].
3. Create a reusable Allow policy: Include = the email addresses, or an Access group such as `family`. Do not use Everyone or "Login methods = OTP" as the Include [S15].
4. Optional Service Auth policy with a specific service token for machines [S15][S26].
5. Optional: enable Protect with Access so cloudflared validates the JWT at origin, which rejects requests that bypass Access [S16].
6. Optional: show the tile in the App Launcher [S27].

Two doors by design: a hostname with a Pi-hole or Headscale split-DNS entry resolves to Traefik directly on the LAN and tailnet and never meets Access, so only internet-path traffic gets the login [repo]. A hostname without a split entry takes the tunnel from everywhere, the LAN included. Cloudreve has been in that state since 2026-12-22, so an Access policy on it would also prompt at home unless a split entry is added back. Keep Pi Roam tailnet-only.

### 3.5 WAF and bot challenge interplay

- Phase order: custom rules, rate limiting, Managed Rules, Super Bot Fight Mode, then the Access application check in an internal phase. A terminating action (Block, Managed Challenge) stops the request before Access runs [S40][S45].
- So a zone-wide challenge returns 403 to curl, WebDAV and mobile apps before Access can act, and a skip is required per hostname for Access and native clients to work.
- Bot Fight Mode (Free) runs outside the Ruleset Engine, protects the whole domain, cannot be customized or skipped by custom rules, and "may challenge API or mobile app traffic" [S43][S44]. Only remedies: turn it off, or an IP Access rule allow match (it will not trigger if an IP Access rule matches first) [S43].
- Skippable by a custom rule with action `skip`: remaining custom rules (`ruleset` or `phase: current`), phases `http_ratelimit`, `http_request_firewall_managed`, `http_request_sbfm`, and products Zone Lockdown, User Agent Blocking, Browser Integrity Check, Hotlink Protection, Security Level [S42].
- Diagnosis without ruleset read access: Security > Analytics > Events, the Service column names the product that acted [S45]. Grant the token Zone WAF Read and Zone Settings Read to read it by API (permission names per [S52]).
- Trade-off: a skip rule removes WAF inspection for that hostname. Access then becomes the only gate before origin [S40].

Terraform shape for the zone entry-point ruleset (attribute names per the registry doc [S53], phase and product values per [S42]. The existing zone ruleset must be imported before apply or Terraform replaces it [S47]):

```hcl
resource "cloudflare_ruleset" "zone_custom_firewall" {
  zone_id = var.cloudflare_zone_id
  name    = "Zone entry point ruleset for custom rules"
  kind    = "zone"
  phase   = "http_request_firewall_custom"

  rules = [{
    action      = "skip"
    description = "Skip WAF for Access-protected hosts and the IdP"
    expression  = "(http.host in {\"app.example.com\" \"auth.example.com\"})"
    logging     = { enabled = true }
    action_parameters = {
      ruleset  = "current"
      phases   = ["http_ratelimit", "http_request_firewall_managed"]
      products = ["securityLevel", "bic", "uaBlock", "zoneLockdown", "hot"]
    }
  }]
}
```

- Required token permission: Zone WAF Write [S47]. Free plan allows 5 custom rules [S41].
- The authentik host must be in the skip set, otherwise the IdP token and JWKS endpoints can be challenged and logins fail [S24].

### 3.6 Non-browser clients

- Service tokens send `CF-Access-Client-Id` and `CF-Access-Client-Secret`. Duration defaults to 8760h, `forever` is allowed. Secrets are shown once. Rotation supports a 1 hour to 30 day grace period [S26].
- The app can be configured to accept the token in a single named header, for clients that can only set one (for example `Authorization`) [S26].
- Organizations created on or after 2026-10-05 have strict service token auth on and cannot turn it off: failures return 401 or 403 instead of a 302 to the login page, and only Service Auth policies authorize token requests [S26].
- Cloudreve clients: the desktop sync client is Windows 10 1903+ only and requires a Cloudreve Pro server [C3]. Cloudreve's docs do not document custom header support on any of its clients (unverified for the mobile apps) [C1][C3][C4].
- WebDAV: Cloudreve WebDAV uploads are a single stream with no chunking, and relay through the Cloudreve server [C3]. rclone's WebDAV backend can send the two headers with `--webdav-headers`, and drops them on cross-host redirects [R1]. rclone chunked upload on WebDAV is Nextcloud/ownCloud specific, so the 100 MB cap still applies [R1].
- Cloudflare One Client alternative: enable "Authenticate with Cloudflare One Client" (beta) on the account, session up to 90 days, users authenticate once with the client instead of per app in a browser. Silent re-authentication exists only with Entra ID on Windows and macOS [S20]. Pair with the Gateway or Warp posture selector, which requires Traffic and DNS mode or Traffic only mode [S29][S30]. A "Return 401 response for non-browser traffic" setting exists for API clients [S19].
- Trade-off: each enrolled user consumes a seat, and Cloudflare says the client cannot share a device with Tailscale [S9][S21].
- TCP apps: publish a hostname through the Tunnel and run `cloudflared access tcp` (or `cf access tcp`) on the client, which opens a browser for SSO. Cloudflare recommends a Service Auth policy or Warp to Tunnel routing for automation because the WebSocket may close [S32].

### 3.7 Private-network apps and CORS, briefly

- A self-hosted Access app can target a private IP or hostname, but the client must reach it over the Cloudflare One Client, Cloudflare WAN, or Browser Isolation [S31]. Clientless access uses Clientless Web Isolation (Browser Isolation) [S14][S31], which is not offered on Free [S13].
- The docs read do not use the term "Quick Access". Treat the private-network app type as its current form [S31].
- CORS: simple cross-origin requests need the `CF_Authorization` cookie (log in first, `credentials: include`). Preflight OPTIONS requests get 403 because browsers send no cookies on OPTIONS. Fixes: bypass OPTIONS, have Cloudflare answer the preflight, or a Worker when both origins are behind Access [S18].

## 4. Cloudflare Mesh

### 4.1 What it is

- Renamed from WARP Connector in April 2026. Existing deployments keep working [S1][S3].
- Every participant (server, laptop, phone) runs the Cloudflare One Client and gets a Mesh IP from `100.96.0.0/12`. Any participant can initiate to any other, including client to client without a node [S2].
- Mesh nodes are the client in headless mode on Linux, or the `cloudflare/mesh` container [S2][S7]. Supported OS list: RHEL 9/10, Debian 12/13, Fedora 43/44, Ubuntu 22.04/24.04/26.04 [S4].
- Protocols: TCP, UDP, ICMP (ICMP needs the optional Gateway proxy). IPv6 CIDR routes, hostname routes and HA require MASQUE [S2][S5][S6].
- Topology: hub and spoke. All traffic passes through Cloudflare, "unlike peer-to-peer products" [S2]. The launch post presents this as the fix for NAT traversal and relays [S3].
- Routes: CIDR routes (private or public IPv4/IPv6) and hostname routes (suffix or exact). Within a virtual network a CIDR belongs to one node or tunnel. A public hostname route egresses through the node's own public IP [S5].
- HA: replicas register with one node token in active-passive mode, failover is automatic, HA is on by default in the dashboard. HA protects routed prefixes, not a replica's own Mesh IP [S6].
- Policies: Gateway network policies, device posture and Access apply to Mesh traffic [S2][S3]. Mesh node traffic carries the shared identity `warp_connector@<team>.cloudflareaccess.com` [S8].
- Containers: `cloudflare/mesh` image, needs `NET_ADMIN`, `NET_RAW`, `/dev/net/tun`, `SRCNAT_ENABLED` defaults to true so LAN devices need no return routes [S7][S10].
- No bandwidth or latency figures are published in the docs read (unverified). Best practices note double encapsulation and recommend MTU 1280 on source devices [S9].

### 4.2 Parity vs Tailscale / Headscale

| Capability | Tailscale / Headscale | Cloudflare Mesh | Source |
| --- | --- | --- | --- |
| Access control | ACLs and Grants with tags and groups. Headscale: no policy file means allow all | Gateway network policies + device posture + Access. Nodes share one identity | [T7][H1][H3][S2][S8] |
| Subnet routes | Subnet routers, SNAT on by default | CIDR routes, source NAT in the container image | [T4][S5][S7] |
| Exit node (home as exit) | Yes, all plans. Headscale: yes | Per-route egress only (public hostname or CIDR through a node). Default-route exit node not documented (unverified) | [T3][H1][H4][S5] |
| Exit (Cloudflare as exit) | n/a | Everything not excluded by Split Tunnels goes through Gateway | [S36] |
| MagicDNS | Automatic per-device names. Headscale: yes | Not in docs read. Announced for 2026 in the launch post (unverified if shipped) | [T6][H1][S3] |
| Split DNS | Restricted nameservers. Headscale: yes, plus `extra_records` | Gateway resolver policies: Enterprise only. On Free: Local Domain Fallback or hostname routes | [T5][H1][H2][S34][S35][S5] |
| Taildrop / Taildrive | Yes. Headscale: yes | None documented | [T8][H1] |
| Tailscale SSH | Yes. Headscale: yes | SSH over Tunnel with cloudflared or Access for Infrastructure | [T9][H1][S32] |
| Funnel (publish to internet) | Beta. Headscale: not supported | Cloudflare Tunnel (already in use) | [T10][H1] |
| NAT traversal | Direct P2P with WireGuard, DERP or peer relay fallback. Headscale: embedded DERP | Always through Cloudflare edge, MASQUE, no direct paths | [T11][T12][H1][S2][S9] |
| Control plane | Headscale: self-hosted, open source | Cloudflare account and Zero Trust organization required | [H1][S4] |
| Linux admin | `tailscale up --login-server` | `warp-cli connector new <token>` then `warp-cli connect`. Arch not in the supported list (unverified) | [H4][S4] |
| Site-to-site | Subnet routers at each site | Guide exists, needs return routes and split tunnel edits on both sides | [T4][S11] |
| Multiple CIDRs | `--advertise-routes` with a list | Multiple routes, 50,000 per account shared with Tunnel | [T4][S5][S12] |
| HA | Subnet router failover | Active-passive replicas | [T4][S6] |
| Both clients on one device | Not covered by the sources read | Cloudflare: "unpredictable behavior", disable the other client | [S9] |
| Address range | `100.64.0.0/10` | `100.96.0.0/12`, which sits inside that same CGNAT block | [T2][S2][S36] |

- Range overlap: Cloudflare's default Exclude-mode profiles exclude `100.64.0.0/10`, "which contains the default device IP range (100.96.0.0/12)" [S36]. A Mesh client in Include mode routes that /12 to Cloudflare, so Tailscale peers with addresses inside it would be unreachable on that device. Cloudflare allows a custom device IP range [S2]. Checked 2026-12-22: this cluster's Headscale allocates sequentially from the start of 100.64.0.0/10 (`allocation: sequential` in `configmaps.tf`), so current tailnet addresses sit in 100.64.0.x and do not overlap [repo].

### 4.3 Free plan fit

- Free for 50 users (Zero Trust Free) and 50 Mesh nodes per account [S13][S12]. The launch post states "50 nodes and 50 users free" [S3].
- Included on Free: ZTNA, Secure Web Gateway, DEX, connector software, device client [S13].
- Not on Free: Remote Browser Isolation (add-on), Network Services for SASE (Contract add-on) [S13]. Gateway resolver policies: Enterprise only [S34].
- Split tunnel caveat: the Mesh wizard puts nodes in Include mode so only the Mesh range routes through Cloudflare. Every advertised CIDR must be added to the node profile and to the client device profiles [S4][S5]. The 2025 blog post (secondary) was updated to say its Exclude-mode edits are the old approach and that the `cloudflare/mesh` image replaced its hand-built NAT [B1]. The caveat still applies: each new subnet is a change on two profile sets.
- Other constraints from the docs: Mesh nodes run in Traffic and DNS mode, which conflicts with any DNS service on the same host (Pi-hole is named as an example), and the node's DNS interface binds port 53 [S9][S5]. Mesh and cloudflared can share a host only through Split Tunnel exclusions for the tunnel endpoints [S9]. Windows Firewall blocks inbound from the Mesh range by default [S4].

## 5. Recommended architecture: hybrid

```
                     Internet
        |-------------------------|--------------------------|
        |                         |                          |
  Browser user (family)    Native client / machine     Owner devices
        |                         |                          |
  Cloudflare edge           Cloudflare edge            Headscale tailnet
  WAF (skip rule)           Access (Service Auth)      (Tailscale clients)
  Access (Allow: email)         |                          |
        |                         |                          |
        +-----------+-------------+            +-------------+------+
                    |                          |                    |
             Cloudflare Tunnel            LAN (Pi-hole split DNS)  LAN IP
                    |                          |                    |
                Traefik websecure <-----------+--------------------+
                    |
        +-----------+-----------+------------+
        |           |           |            |
   Shared apps  Cloudreve   Audiobookshelf  ntfy / Mattermost / HA / Pelican
   (Access)     (Access +    (web UI behind   (tailnet-only unless shared)
                 rclone      Access, streams
                 token)      over tailnet)
```

- Keep Headscale: admin SSH, Proxmox, kubectl, Pi Roam, Home Assistant, Audiobookshelf streaming, Cloudreve bulk sync. It works during a Cloudflare outage and needs no vendor account [H1].
- Add Access: the web UIs of ntfy, Mattermost and Pelican, plus the Cloudreve web UI and WebDAV (service token), for a small named set of people. Native mobile apps that poll in the background (for example the ntfy phone app, which subscribes over Headscale today [repo]) cannot do a browser login, so they stay on the tailnet or need the One Client path from 3.6.
- Do not put media streaming or large file transfer on proxied hostnames (terms in section 8, 100 MB cap in 3.6).
- Add a Mesh node only when a device cannot run Tailscale. It can run as a second connector in the cluster next to cloudflared with the Split Tunnel exclusions [S9], advertising only the CIDRs that device needs.
- Never run both clients on one device [S9]. Pick per device.

Baseline to compare against: no Cloudflare changes, restrict access with a Headscale policy file instead. Tailscale ACLs are network-layer, a source list and a destination of host and port [T7], so a `family` group can be limited to an address and port, not to a hostname. Every app here is reachable through one Traefik address and port, so a rule allowing it opens every web app on it (admin planes and node addresses can still be denied), and per-app isolation would need its own address or port per shared app [repo]. Each person must install Tailscale and register the device (pre-authorized key or OIDC login), and Headscale policies list users by name with no OIDC group matching [H1][H3]. Upside: no Cloudflare in the path, so no upload cap and no CDN terms exposure, and it keeps working during a Cloudflare outage. Access is the better fit when the split must be per hostname or the other person should not have to install anything.

Decision framework:

| Situation | Use |
| --- | --- |
| Admin access, shell, cluster, storage | Headscale |
| Share one web app with a named list of people | Access + Tunnel |
| Machine-to-machine HTTP | Access Service Auth + service token |
| Phones with native apps for family | Access with One Client (beta), or keep on the tailnet |
| Work-managed laptop that may only run the One Client | Mesh node with narrow CIDR routes |
| Full replacement | Only if every device can drop Tailscale, split DNS is not needed (or Enterprise), and Cloudflare relaying all traffic is acceptable |

## 6. Phased rollout (small, reversible steps)

1. Confirm the plans: zone plan and Zero Trust plan in the dashboard [S13]. Reversible: read-only.
2. Find the challenge source in Security Events (Service column) [S45]. Add Zone WAF Read and Zone Settings Read to the token. Read-only.
3. If it is Bot Fight Mode: turn it off for the zone (zone-wide effect) or add an IP Access rule allow for your own IPs [S43]. If it is a custom rule, Security Level or Managed Rules: import the zone ruleset into Terraform with `cf-terraforming`, then add the skip rule for the IdP host and the first app host [S47]. Rollback: remove the rule.
4. Create the Zero Trust organization settings in Terraform, add authentik (OIDC) and One-Time PIN as IdPs, create Access groups `family` and `friends` [S22][S24]. No user impact yet.
5. Pilot: one low-risk app (for example ntfy web UI) with an Allow policy for one address, OTP login. Rollback: detach the policy or the app.
6. Add a service token and an rclone WebDAV mount for the owner, verify chunks below 100 MB on Cloudreve [S26][R1][C1].
7. Optional: enable "Authenticate with Cloudflare One Client" and test one family phone that does not run Tailscale [S20].
8. Re-evaluate Mesh only for a concrete device need. Pilot with one container node and one CIDR, no changes to Headscale [S7].

## 7. Terraform resources and token permissions

Provider 5.30.0 released 2026-12-04 [S53]. Registry docs: `https://registry.terraform.io/providers/cloudflare/cloudflare/latest/docs/resources/<name>`.

| Area | Resource | Accepted permissions (from the registry doc) |
| --- | --- | --- |
| Access application | `zero_trust_access_application` | Access: Apps and Policies Read/Write |
| Access policy | `zero_trust_access_policy` | Access: Apps and Policies Read/Write, or Access: Policies Read/Write, or Zero Trust Read/Write |
| Access group | `zero_trust_access_group` | Access: Groups Read/Write, or Access: Organizations, Identity Providers, and Groups Read/Write |
| Identity provider | `zero_trust_access_identity_provider` | Access: Identity Providers Read/Write, or Access: Organizations, Identity Providers, and Groups Read/Write |
| Service token | `zero_trust_access_service_token` | Access: Service Tokens Read/Write |
| Gateway: split tunnels, MASQUE, service mode | `zero_trust_device_default_profile`, `zero_trust_device_custom_profile` | Zero Trust Write |
| Gateway: Local Domain Fallback | `zero_trust_device_default_profile_local_domain_fallback`, `zero_trust_device_custom_profile_local_domain_fallback` | Zero Trust Write |
| Gateway: proxy and unique device IPs | `zero_trust_device_settings`, `zero_trust_connectivity_settings` | Zero Trust Write |
| Gateway: network, HTTP, DNS and resolver policies | `zero_trust_gateway_policy`, `zero_trust_gateway_settings` | Zero Trust Read/Write. Resolver policies are Enterprise-only [S34] |
| Mesh node | `zero_trust_tunnel_warp_connector`, `zero_trust_tunnel_warp_connector_config` | Cloudflare One Connector: WARP Read/Write, or Cloudflare One Connectors Read/Write |
| Routes and virtual networks | `zero_trust_tunnel_cloudflared_route`, `zero_trust_tunnel_cloudflared_virtual_network` | Cloudflare One Networks Write, or Cloudflare Tunnel Write [S54] |
| Tunnel (existing) | `zero_trust_tunnel_cloudflared`, `zero_trust_tunnel_cloudflared_config` | Cloudflare One Connector: cloudflared Read/Write, or Cloudflare Tunnel Read/Write |
| WAF custom rules | `ruleset` (kind `zone`, phase `http_request_firewall_custom`) | Zone WAF Write [S47] |
| DNS | `dns_record` | DNS Read/Write |

- Permission names differ between dashboard (Edit) and API (Write) [S52]. Scope the token to the two zones.
- Current token (Tunnel, DNS, Zone read) cannot manage any of the Access rows above. Add: Access: Apps and Policies Write, Access: Organizations, Identity Providers, and Groups Write, Access: Service Tokens Write, Zone WAF Write. Add Zero Trust Write only if device profiles or Mesh are adopted.
- Access, policy, IdP and service token docs name their permissions in the page's Terraform tab as well [S16][S22][S23][S26].
- The dashboard can be set read-only so all changes flow through Terraform [S38].

Tailscale's comparison page (secondary, vendor marketing) [T1], read critically:

| Claim | Assessment |
| --- | --- |
| All Mesh traffic is routed through Cloudflare data centers, no direct connections | Fact, matches [S2][S3] |
| Routing features come only from Linux nodes | Fact, matches [S2][S7] |
| No self-hosted option, not open source (client) | Fact for control plane [H1]. cloudflared and the `cf` CLI are separate open-source projects (unverified) |
| "Free for 50 users with 50 nodes/devices per user" | Inaccurate. 50 nodes per account, 50 users total [S12][S13] |
| "Cloudflare's network terminates TLS connections and can inspect traffic" | Misleading. Mesh tunnels do terminate at Cloudflare, so it sees carried traffic [S2]. HTTPS inspection additionally needs the Cloudflare root certificate on the device and the Gateway proxy [S37]. The privacy conclusion holds for non-E2E traffic, the wording conflates tunnel termination with TLS interception |
| End-to-end encryption: Tailscale yes, Mesh no | Consistent with WireGuard E2E for Tailscale [T11] and Cloudflare's relay model [S2] |
| Identity providers include Apple for Cloudflare | Not in Cloudflare's documented IdP list [S22] |
| Latency claims "according to third-party testing", "the exception is when clients are far apart" | Opinion and unsourced here. Marketing |
| Mesh is beta | Matches Cloudflare's own nav label [S1] |

## 8. Risks and open questions

Terms and legal:

- Self-Serve Subscription Agreement (current text, an updated version takes effect 2027-01-15): no clause restricts non-HTML content any more [S49]. Relevant clauses: 2.2.1(c) no circumventing usage limits or quotas, 2.2.1(j) no using the Services "to provide a virtual private network or other similar proxy services", 2.6 Free Services can be terminated at Cloudflare's discretion, 8 suspension or termination at any time with or without notice [S49].
- The restriction moved to the Service-Specific Terms: for the CDN on Free, Pro or Business, "you must use" paid products (Developer Platform, Images, Stream) "in order to serve video and other large files via the CDN", and Cloudflare may disable or limit the CDN if you use or are suspected of using it without those to serve video or a disproportionate percentage of pictures, audio files or other large files [S50].
- Practical reading: occasional audiobook streaming to family is small scale, but it is exactly the described pattern. Large Cloudreve uploads and downloads through the proxy are the same pattern. Use the tailnet for both, or serve them from an unproxied hostname [S50][S48].
- The VPN clause (2.2.1(j)) is aimed at providing VPN or proxy services to others. Whether giving friends tailnet or Mesh reach into a home network counts is not stated (unverified, not legal advice) [S49].
- Zero Trust Service-Specific Terms (last updated 2026-12-14): seat licensing, no resale, Gateway DNS capped at 150,000 queries per seat per month, and a duty to tell end users their traffic may be monitored [S51].

Uploads and streaming:

- Proxied upload cap: 100 MB Free, 100 MB Pro, 200 MB Business. Cloudflare's advice: smaller requests, DNS-only, or upgrade [S48].
- Cloudreve: enable chunk upload on the storage policy with a chunk size below 100 MB. The default chunk size is not stated in the docs, check Dashboard > Storage Policies (unverified) [C1]. Set Cache Level to Standard [C1]. Local, Remote node, OSS, COS, Qiniu, OBS, OneDrive, S3 and KS3 support chunked upload (Upyun does not), parallel chunks are opt-in [C2].
- Cloudreve FAQ also blames "external WAF" blocking for uploads stuck at Uploading, which matches the managed-challenge symptom [C1].
- Latency: no published figures for Mesh or for proxied streaming (unverified). Proxied media adds edge hops, Mesh adds double encapsulation [S9].

Privacy:

- Access is a reverse proxy: Cloudflare terminates TLS from the client and originates a new connection to the origin, and issues the session cookies [S14][S17]. Terms grant Cloudflare a license to handle Customer Content to provide the Services, and allow it to inject challenges, cookies and scripts [S49].
- Mesh: traffic is encrypted to Cloudflare and terminated there. Content inspection needs Gateway HTTP inspection (root certificate plus proxy) [S37].

Blast radius and operations:

- Access and Mesh both depend on Cloudflare's edge and on one account. Headscale depends only on the home connection [H1]. Hybrid keeps a second, independent path.
- authentik is reached through the same tunnel in the challenged zone, so a zone misconfiguration can break both login and apps at once. OTP is the fallback IdP [S23][S24].
- Seats accumulate until removed, seat expiration is off by default [S21].
- A Terraform `cloudflare_ruleset` for a phase replaces unmanaged rules, import first [S47].
- Mesh cannot coexist with Tailscale on one device [S9], cannot share a host with a DNS server [S9], and its IP range overlaps Tailscale's [S36].

To verify (owner):

1. Zone plan and Zero Trust plan in the dashboard [S13].
2. Which product issues the challenge (Security Events Service column) [S45].
3. Cloudreve storage policy chunk size and whether the mobile apps can send custom headers (unverified) [C1].
4. Whether the Arch desktop can run the One Client (not in the supported list) [S4].
5. Whether "Mesh DNS" shipped after the launch post (unverified) [S3].

## 9. Sources (retrieved 2026-12-22)

Cloudflare:

- [S1] https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-mesh/ : overview, rename, use cases, beta label.
- [S2] https://developers.cloudflare.com/mesh/concepts/ : Mesh IPs, routes, HA, MASQUE, relay through Cloudflare, concept mapping.
- [S3] https://blog.cloudflare.com/mesh/ : launch post, 50 nodes and 50 users, roadmap (Mesh DNS, identity-aware routing, containers).
- [S4] https://developers.cloudflare.com/mesh/get-started/ : requirements, distros, required account settings, Terraform resources, Include-mode profile, permissions.
- [S5] https://developers.cloudflare.com/mesh/features/routes/ : CIDR and hostname routes, split tunnel edits, return routes, site-to-site, public hostname egress, token IP range.
- [S6] https://developers.cloudflare.com/mesh/features/high-availability/ : active-passive replicas.
- [S7] https://developers.cloudflare.com/mesh/guides/run-mesh-in-containers/ : `cloudflare/mesh`, capabilities, source NAT, Kubernetes.
- [S8] https://developers.cloudflare.com/mesh/guides/connect-client-devices/ : enrollment, service-token devices, node identity in logs.
- [S9] https://developers.cloudflare.com/mesh/best-practices/ : Tailscale coexistence, DNS server conflict, cloudflared alongside Mesh, MTU, source IP range.
- [S10] https://developers.cloudflare.com/mesh/troubleshooting/ : container source NAT instead of return routes.
- [S11] https://developers.cloudflare.com/mesh/guides/connect-sites/ : site-to-site.
- [S12] https://developers.cloudflare.com/cloudflare-one/account-limits/ : Access, Gateway, Tunnel, Mesh limits.
- [S13] https://www.cloudflare.com/plans/zero-trust-services/ (text read from https://www.cloudflare.com/plans/sase-zero-trust.md ) : Free 50 users, $7 per user per month, feature matrix.
- [S14] https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/ : Access as identity-aware proxy, app types.
- [S15] https://developers.cloudflare.com/cloudflare-one/access-controls/policies/ : actions, rules, selectors, order, misconfigurations.
- [S16] https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/self-hosted-public-app/ : app setup, IdP pinning, One Client auth, Protect with Access, public path overrides.
- [S17] https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/authorization-cookie/ : `CF_Authorization`, JWTs, cookies.
- [S18] https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/authorization-cookie/cors/ : CORS behavior.
- [S19] https://developers.cloudflare.com/cloudflare-one/access-controls/access-settings/session-management/ : durations, precedence, 401 for non-browser traffic.
- [S20] https://developers.cloudflare.com/cloudflare-one/team-and-resources/devices/cloudflare-one-client/configure/client-sessions/ : "Authenticate with Cloudflare One Client" beta, 90 days, silent re-auth.
- [S21] https://developers.cloudflare.com/cloudflare-one/team-and-resources/users/seat-management/ : seat counting, expiration.
- [S22] https://developers.cloudflare.com/cloudflare-one/integrations/identity-providers/ : IdP list, default IdP, Terraform.
- [S23] https://developers.cloudflare.com/cloudflare-one/integrations/identity-providers/one-time-pin/ : OTP behavior and limits.
- [S24] https://developers.cloudflare.com/cloudflare-one/integrations/identity-providers/authentik-oidc/ : authentik endpoints, challenge warning.
- [S26] https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/ : headers, duration, strict mode, rotation, Terraform.
- [S27] https://developers.cloudflare.com/cloudflare-one/access-controls/access-settings/app-launcher/ : App Launcher.
- [S28] https://developers.cloudflare.com/cloudflare-one/access-controls/applications/bookmarks/ : bookmarks.
- [S29] https://developers.cloudflare.com/cloudflare-one/reusable-components/posture-checks/client-checks/require-warp/ : WARP posture per client mode.
- [S30] https://developers.cloudflare.com/cloudflare-one/reusable-components/posture-checks/client-checks/require-gateway/ : Gateway posture per client mode.
- [S31] https://developers.cloudflare.com/cloudflare-one/access-controls/applications/non-http/self-hosted-private-app/ : private IP or hostname apps, clientless access.
- [S32] https://developers.cloudflare.com/cloudflare-one/access-controls/applications/non-http/cloudflared-authentication/ and `.../arbitrary-tcp/` : `cloudflared access tcp`, WebSocket caveat.
- [S33] https://developers.cloudflare.com/cloudflare-one/team-and-resources/devices/cloudflare-one-client/deployment/device-enrollment/ : device enrollment policies, Access rule groups.
- [S34] https://developers.cloudflare.com/cloudflare-one/traffic-controls/resolver-policies/ : Enterprise only, vs Local Domain Fallback.
- [S35] https://developers.cloudflare.com/cloudflare-one/team-and-resources/devices/cloudflare-one-client/configure/route-traffic/local-domains/ : limits, client only, Terraform resources.
- [S36] https://developers.cloudflare.com/cloudflare-one/team-and-resources/devices/cloudflare-one-client/configure/route-traffic/split-tunnels/ : modes, `100.64.0.0/10` contains `100.96.0.0/12`, DNS caveat.
- [S37] https://developers.cloudflare.com/cloudflare-one/traffic-controls/get-started/http/ : HTTPS inspection needs root certificate and proxy.
- [S38] https://developers.cloudflare.com/cloudflare-one/api-terraform/ : read-only dashboard, scoped tokens.
- [S39] https://developers.cloudflare.com/cloudflare-one/faq/getting-started-faq/ : team domain, how seats are measured.
- [S40] https://developers.cloudflare.com/ruleset-engine/reference/phases-list/ : phase order, Access check after SBFM.
- [S41] https://developers.cloudflare.com/waf/custom-rules/ : skip action, 5 rules on Free.
- [S42] https://developers.cloudflare.com/waf/custom-rules/skip/options/ : what a skip rule can skip.
- [S43] https://developers.cloudflare.com/bots/get-started/bot-fight-mode/ : cannot be skipped, IP Access rule exception, may challenge API and mobile.
- [S44] https://developers.cloudflare.com/bots/plans/free/ : Bot Fight Mode on Free.
- [S45] https://developers.cloudflare.com/waf/feature-interoperability/ : execution order, Security Events Service column.
- [S47] https://developers.cloudflare.com/terraform/examples-by-product/security/waf-custom-rules/ : `cloudflare_ruleset`, Zone WAF Write, import existing.
- [S48] https://developers.cloudflare.com/support/troubleshooting/http-status-codes/4xx-client-error/error-413/ : 100 MB cap on Free and Pro.
- [S49] https://www.cloudflare.com/terms/ : Self-Serve Subscription Agreement (2.2.1, 2.5, 2.6, 8, 15).
- [S50] https://www.cloudflare.com/service-specific-terms-application-services/ : CDN video and large files clause.
- [S51] https://www.cloudflare.com/service-specific-terms-zero-trust-services/ : seats, DNS query cap, end-user notice.
- [S52] https://developers.cloudflare.com/fundamentals/api/reference/permissions/ : permission names.
- [S53] https://registry.terraform.io/providers/cloudflare/cloudflare/latest/docs : resource docs and accepted permissions. Source read at github.com/cloudflare/terraform-provider-cloudflare (CHANGELOG 5.30.0, 2026-12-04).
- [S54] https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/private-net/cloudflared/tunnel-virtual-networks/ : route and virtual network resource names.

Tailscale and Headscale:

- [T1] (secondary, vendor marketing) https://tailscale.com/compare/cloudflare-mesh : comparison page.
- [T2] https://tailscale.com/kb/1015/100.x-addresses : CGNAT range.
- [T3] https://tailscale.com/kb/1103/exit-nodes : exit nodes, all plans.
- [T4] https://tailscale.com/kb/1019/subnets : subnet routers, SNAT default, platforms.
- [T5] https://tailscale.com/kb/1054/dns : restricted nameservers, split DNS.
- [T6] https://tailscale.com/kb/1081/magicdns : MagicDNS.
- [T7] https://tailscale.com/kb/1018/acls : ACLs and Grants.
- [T8] https://tailscale.com/kb/1106/taildrop : Taildrop.
- [T9] https://tailscale.com/kb/1193/tailscale-ssh : Tailscale SSH.
- [T10] https://tailscale.com/kb/1223/funnel : Funnel, beta.
- [T11] https://tailscale.com/kb/1257/connection-types : direct, DERP, peer relay, WireGuard E2E.
- [T12] https://tailscale.com/kb/1232/derp-servers : DERP.
- [H1] https://headscale.net/stable/about/features/ (source: github.com/juanfont/headscale docs/about/features.md) : supported and unsupported features.
- [H2] https://headscale.net/stable/ref/dns/ : `extra_records`.
- [H3] https://headscale.net/stable/ref/policy/ : default allow all without a policy file.
- [H4] https://headscale.net/stable/ref/routes/ : subnet routers, exit nodes.

Cloudreve, rclone, other:

- [C1] https://docs.cloudreve.org/en/usage/storage/local : Cloudflare 100 MB note, chunk upload, Cache Level, WAF FAQ.
- [C2] https://docs.cloudreve.org/en/usage/storage : storage policy comparison, chunked upload support.
- [C3] https://docs.cloudreve.org/en/usage/desktop-client : Windows only, Pro server, WebDAV comparison.
- [C4] https://docs.cloudreve.org/en/api/upload : chunk size comes from the upload session.
- [R1] https://rclone.org/webdav/ : `--webdav-headers`, Nextcloud-only chunking.
- [B1] (secondary) https://andrewdoering.org/blog/2025/cloudflare-warp-connector-tailscale-alternative/ : Include vs Exclude mode, `cloudflare/mesh` image.
- [repo] public `terraform/platform/cloudflare.tf` and `variables.tf`, and `terraform/apps/modules/headscale/configmaps.tf`, in this repository.
