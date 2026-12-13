# ==============================================================================
# Required Variables
# ==============================================================================

variable "oci_tenancy_ocid" {
  description = "OCID of the tenancy (all resources created in root compartment)"
  type        = string
}

# ==============================================================================
# Optional Variables - Provider Configuration
# ==============================================================================

variable "oci_region" {
  description = "OCI region"
  type        = string
  default     = "us-ashburn-1"
}

variable "config_file_profile" {
  description = "Profile name in ~/.oci/config file"
  type        = string
  default     = "DEFAULT"
}

# ==============================================================================
# Optional Variables - Storage Configuration
# ==============================================================================

variable "state_bucket_prefix" {
  description = "Prefix for state bucket names"
  type        = string
  default     = "terraform-state"
}

variable "workspaces" {
  description = "List of workspace names to create state buckets for (admin state stays local)"
  type        = list(string)
  # Order mirrors the apply layering (oci/infra foundation -> bootstrap). `bootstrap` is the cluster-foundation stack (terraform/bootstrap),
  # applied from CI on `main` behind the bootstrap Environments (and locally for
  # a first bring-up) — its backend is terraform-state-bootstrap, and
  # this list also drives the objectstorage KMS-use policy below.
  #
  # `oci-alarms` removed 2026-09-20: the workspace it backed was retired
  # (no oci-alarms/ directory in tnoff/terraform, no alarm/notification-topic
  # resource anywhere in that repo). Removing it here on the next apply
  # destroys the terraform_state_buckets/oci_identity_policy resources for
  # it -- the bucket itself must be emptied first (OCI object storage has no
  # force_destroy; a non-empty bucket fails to delete).
  #
  # `dns` removed 2026-12-04: terraform/dns was deleted (tnoff/terraform#377; external-dns owns
  # the Cloudflare records). Applying this destroys terraform-state-dns, which keeps every
  # object version (versioning is on), so empty it first or the bucket delete fails.
  #
  # `apps` removed 2026-12-05: terraform/apps was deleted (tnoff/terraform#377; External Secrets
  # Operator renders the Secrets, and bootstrap/ owns ESO's reader key). Applying this destroys
  # terraform-state-apps, which keeps every object version (versioning is on), so empty it first
  # or the bucket delete fails. Its state holds no resources.
  #
  # `trust` (2026-11-24) holds the identity-propagation trusts (GitHub and the in-cluster
  # ServiceAccount one) and the in-cluster token-exchange app. It is its own stack because the
  # PR plan identity cannot read a trust (see tnoff/terraform oci/federation-stacks.tf), so its
  # PR plans run without a refresh; keeping that to one small state keeps the cost small.
  default = ["discord", "infra", "oci", "bootstrap", "trust"]
}

variable "runtime_secrets_vault_name" {
  description = "Name prefix for the runtime secrets vault and its key (tnoff/terraform#341)"
  type        = string
  default     = "runtime-secrets"
}

variable "vault_name" {
  description = "Name prefix for the vault and KMS key"
  type        = string
  default     = "terraform-state"
}

# ==============================================================================
# Optional Variables - Terraform Admin User
# ==============================================================================

variable "terraform_admin_user_name" {
  description = "Name of the Terraform admin user for infrastructure management"
  type        = string
  default     = "terraform-admin"
}

variable "terraform_admin_group_name" {
  description = "Name of the Terraform admin group"
  type        = string
  default     = "terraform-administrators"
}

variable "terraform_admin_private_key_path" {
  description = "Path where the Terraform admin private key will be saved"
  type        = string
  default     = "generated-output/terraform_admin_private_key.pem"
}

# ==============================================================================
# Optional Variables - MCP Readonly User
# ==============================================================================

variable "mcp_readonly_user_name" {
  description = "Name of the tenancy-wide read-only user backing the local OCI MCP server"
  type        = string
  default     = "mcp-readonly-bot"
}

variable "mcp_readonly_group_name" {
  description = "Name of the tenancy-wide read-only group backing the local OCI MCP server"
  type        = string
  default     = "mcp-readonly-bot"
}

variable "mcp_readonly_private_key_path" {
  description = "Path where the MCP read-only user's API key PEM will be written (only when write_local_files is set)"
  type        = string
  default     = "generated-output/mcp_readonly_api_key.pem"
}

variable "write_local_files" {
  description = "Also write the admin and MCP read-only PEMs, the MCP profile and .envrc to generated-output/ as plaintext. Off by default: the same content is exposed as sensitive outputs, `bin/tf` copies it into KeePass after every apply, and `bin/tf-env` reads it back for a single run."
  type        = bool
  default     = false
}

# ==============================================================================
# External Secrets — admin/ holds these and pushes them to `terraform`'s
# GitHub Actions secrets and GitLab CI/CD variables (see terraform_ci_vars in
# ci-vars.tf). Manually rotated by editing this stack's tfvars (or env vars) and
# re-applying.
#
# Exception: discord_bot_token is NOT pushed anywhere from here -- see its
# description. It's still an external secret admin/ holds and tracks rotation
# for, just not one `terraform` consumes.
# ==============================================================================

variable "cloudflare_api_token" {
  description = "Cloudflare API token (Zone:DNS:Edit + Zone:Zone:Read on tyler-north.com and eastbaymassageandlymph.com). Written to the runtime secrets vault only (runtime-secrets.tf), where External Secrets Operator syncs it for both consumers: cert-manager's DNS01 solver (Secret cloudflare-api-key) and external-dns (Secret external-dns-cloudflare, kube-system). It is no longer pushed to terraform's CI: terraform/dns is gone (tnoff/terraform#377). A bad rotation breaks certificate renewal and DNS record updates together, so verify it with the tokens/verify call and a TXT write before relying on it."
  type        = string
  sensitive   = true
}

variable "cloudflare_account_id" {
  description = "Cloudflare account identifier (not secret)"
  type        = string
}

variable "discord_bot_token" {
  description = "The application bot's own Discord token -- the credential that runs as the live bot in docker-apps (role vidya-game-machine). Pushed to terraform's CI and consumed for real by apps/'s module.discord_bot_token, which creates the discord-bot-token Secret docker-apps' bot and dispatcher deployments read directly -- rotation no longer needs a manual re-seal of a docker-apps SealedSecret. (It briefly did NOT flow to CI, between the discord_management_token split and this incident: docker-apps/apps/discord/secrets-conf.yaml still hand-sealed DISCORD_TOKEN during that window, went stale on the next rotation, and crash-looped the bot. See AGENTS.md.) Written to the runtime secrets vault (runtime-secrets.tf) and synced into discord-bot-token by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341). Rotating it is a new Vault secret version and Reloader rolls the gateway and dispatcher."
  type        = string
  sensitive   = true
}

variable "discord_management_token" {
  description = "Token for a SEPARATE Discord bot application, used only by terraform/discord's `discord` provider to manage server structure (roles, channels, webhooks). Distinct from discord_bot_token on purpose: that one is the live application bot's own identity, and reusing it for Terraform's provider auth was the thing this variable split away from. Needs its own bot application created in the Discord Developer Portal, invited to the server with the permissions terraform/discord's resources require (at minimum Manage Roles, Manage Channels, Manage Webhooks) -- there is no API to mint a second token for an existing bot."
  type        = string
  sensitive   = true
}

variable "openweather_api_key" {
  description = "Free-tier OpenWeather API key, shared by all three MagicMirror sites. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the mirror-openweather-key Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341). See bart_api_key below for the other mirror-api-keys entry."
  type        = string
  sensitive   = true
}

variable "bart_api_key" {
  description = "Free-tier 511.org transit token for mirror-concord (MMM-BartTimes apiKey). Written to the runtime secrets vault (runtime-secrets.tf) and synced into the mirror-bart-key Secret by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "five11_api_key" {
  description = "Free-tier 511.org transit token for mirror-dublin and mirror-sanjose (MMM-BartTimes apiKey). Written to the runtime secrets vault (runtime-secrets.tf) and synced into the mirror-511-key Secret by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

# ==============================================================================
# discord's Spotify/YouTube search providers + VPN tunnel key, and eastbay's
# website secrets -- the project's scope widened 2026-09-21 from "match an
# existing terraform-admin variable" to "get every hand-sealed SealedSecret
# out of discord/eastbay," full stop. These nine were previously left sealed
# because none had a terraform-admin variable *yet* and none fanned out
# across multiple namespaces -- both true, but no longer the bar. Pushed to
# terraform's CI and consumed by apps/'s module.discord_search_creds,
# module.discord_vpn_key, and module.eastbay_website_creds,
# which create discord-search-creds/discord-vpn-key/eastbay-website-creds
# directly -- discord-conf-secrets, vpn-secrets, and eastbaymassage's
# website-secrets (docker-apps) are removed entirely, not left half-sealed.
# See docs/projects/sealed-secrets-terraform-admin-migration.md.
# ==============================================================================

variable "discord_spotify_client_id" {
  description = "Spotify application client ID, used by discord's search tier (and the bot/broker/downloader, which mirror its secret set) to resolve Spotify track/playlist URLs. Register an app at developer.spotify.com/dashboard. Consumed by apps/'s module.discord_search_creds. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the discord Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "discord_spotify_client_secret" {
  description = "Spotify application client secret, paired with discord_spotify_client_id. Consumed by apps/'s module.discord_search_creds. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the discord Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "discord_youtube_api_key" {
  description = "YouTube Data API key, used by discord's search tier (and the bot/broker/downloader) to resolve YouTube URLs and run searches. From console.cloud.google.com (YouTube Data API v3, API key credential). Consumed by apps/'s module.discord_search_creds. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the discord Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "discord_vpn_addresses" {
  description = "WireGuard Address (CIDR, e.g. 10.x.x.x/32) Mullvad assigned to the discord downloader device, from the same registration as discord_vpn_private_key. It is tied to that device, so rotating the key means replacing this too. An identifier rather than a secret, kept sensitive with the rest of the VPN inputs. Consumed by apps/'s module.discord_vpn_key as WIREGUARD_ADDRESSES, which the gluetun sidecar reads through envFrom. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the discord Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "discord_vpn_private_key" {
  description = "WireGuard private key for the Mullvad VPN tunnel the downloader's gluetun sidecar runs its per-download SOCKS5 exits through (docs corpus project_discord_vpn_exit_attribution). Self-generated, not vendor-issued -- Mullvad only ever receives the public half when the device is registered. Consumed by apps/'s module.discord_vpn_key. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the discord Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "eastbay_contact_email" {
  description = "Contact email shown on the EastbayMassageAndLymph website (public-facing, not secret). Enter it plain. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the eastbay-website-creds Secret by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "eastbay_contact_number" {
  description = "Contact phone number shown on the EastbayMassageAndLymph website (public-facing, not secret). Enter it plain. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the eastbay-website-creds Secret by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "eastbay_email_host_user" {
  description = "SMTP username the EastbayMassageAndLymph website authenticates with. Enter it plain. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the eastbay-website-creds Secret by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "eastbay_email_host_password" {
  description = "SMTP password paired with eastbay_email_host_user. Enter it plain. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the eastbay-website-creds Secret by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "eastbay_flask_secret_key" {
  description = "Flask session-signing secret for the EastbayMassageAndLymph website. Enter it plain. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the eastbay-website-creds Secret by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

# Grafana's own bootstrap admin credential -- the last SealedSecret in the
# fleet as of 2026-09-21 (monitoring/grafana/secrets.yaml, docker-apps).
# IMPORTANT: unlike every other secret in this file, Grafana only ever reads
# GF_SECURITY_ADMIN_USER/GF_SECURITY_ADMIN_PASSWORD when it initializes its
# internal user DB for the very first time. Once that admin account exists
# (it already does, on the live instance), changing this value and letting
# Reloader restart the pod does NOT change the running account -- Grafana
# silently ignores the env var on every boot after the first. Rotating the
# actual live password still requires the Grafana UI/API/grafana-cli, same as
# before this migration; moving the source of truth to terraform only fixes
# where the value is declared, not how a real rotation takes effect. See
# docs/projects/sealed-secrets-terraform-admin-migration.md.

variable "grafana_admin_user" {
  description = "Grafana's bootstrap admin username, base64-encoded (GitLab's masked-variable check requires >= 8 chars; the conventional 'admin' is only 5). Consumed by apps/'s kubernetes_secret_v1.grafana_admin, which base64decode()s it -- previously hand-sealed as grafana-admin's admin-user (docker-apps). Also read by monitoring/grafana-sa-bootstrap's Job to authenticate to Grafana's own REST API when minting service-account tokens -- see the Deployment/Job comments for why a rotation here doesn't propagate on its own. Written to the runtime secrets vault (runtime-secrets.tf) and synced into grafana-admin-creds by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341). Enter it plain."
  type        = string
  sensitive   = true
}

variable "grafana_admin_password" {
  description = "Grafana's bootstrap admin password, base64-encoded (defensive -- GitLab's masked-variable check has already rejected two other values in this project for containing characters outside its charset; encoding sidesteps the question for whatever the operator picks). Consumed by apps/'s kubernetes_secret_v1.grafana_admin, which base64decode()s it -- previously hand-sealed as grafana-admin's admin-password (docker-apps). Also read by monitoring/grafana-sa-bootstrap's Job. Changing this value does NOT change Grafana's actual live admin password -- see the variable block comment above. Written to the runtime secrets vault (runtime-secrets.tf) and synced into grafana-admin-creds by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341). Enter it plain."
  type        = string
  sensitive   = true
}

variable "hathor_vpn_private_key" {
  description = "WireGuard private key for the Mullvad tunnel hathor's sync CronJob runs through its gluetun sidecar. Mint a NEW Mullvad device for it (mullvad.net/en/account/wireguard-config) and never reuse discord_vpn_private_key: two peers sharing one key knock each other offline. Self-generated, not vendor-issued -- Mullvad only ever receives the public half. Consumed by apps/'s module.hathor_vpn_key. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the hathor Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "hathor_vpn_addresses" {
  description = "WireGuard Address (CIDR, e.g. 10.x.x.x/32) Mullvad assigned to the hathor device, from the same downloaded config as hathor_vpn_private_key. It is tied to that device, so rotating the key means replacing this too. An identifier rather than a secret, kept sensitive with the rest of the VPN inputs. Consumed by apps/'s module.hathor_vpn_key as WIREGUARD_ADDRESSES. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the hathor Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "hathor_vpn_server_hostnames" {
  description = "Comma-separated Mullvad WireGuard server hostnames gluetun picks ONE from for the life of the hathor sync pod (gluetun's SERVER_HOSTNAMES). Names must exist in the gluetun image's server list: Mullvad renumbers servers and gluetun only logs a warning for names it does not know, silently shrinking the pool. Kept out of the manifest in docker-apps. Consumed by apps/'s module.hathor_vpn_key as SERVER_HOSTNAMES, so it rides on hathor_vpn_private_key's rotation stamp. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the hathor Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "hathor_url_token" {
  description = "Long random URL-path token the hathor nginx server requires in /hathor/<token>/..., which is the only authentication on that public endpoint. Generate one with `openssl rand -hex 32`. It appears in ingress and nginx access logs, so treat a leak as rotating this one value. Consumed by apps/'s module.hathor_url_token. Written to the runtime secrets vault (runtime-secrets.tf) and synced into hathor-url-token by External Secrets Operator. Still pushed to terraform's CI because infra reads it (the HATHOR_TOKEN repo secret)."
  type        = string
  sensitive   = true
}

variable "hathor_google_api_key" {
  description = "Google API key hathor uses for the YouTube Data API v3 (console.cloud.google.com, API key credential). Consumed by apps/'s module.hathor_api_keys as GOOGLE_API_KEY. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the hathor Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "hathor_twitch_client_id" {
  description = "Twitch application client ID hathor uses for the Helix API (dev.twitch.tv/console). A public identifier, paired with hathor_twitch_client_secret. Consumed by apps/'s module.hathor_api_keys as TWITCH_CLIENT_ID. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the hathor Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "hathor_twitch_client_secret" {
  description = "Twitch application client secret, paired with hathor_twitch_client_id. Consumed by apps/'s module.hathor_api_keys as TWITCH_CLIENT_SECRET. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the hathor Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

variable "hathor_youtube_cookies_b64" {
  description = "Base64, as ONE line (`base64 -w0 cookies.txt`), of the Netscape-format YouTube cookies.txt yt-dlp reads. A cookies file is multi-line and multi-line env vars are flaky across shells, so it travels base64-encoded and apps/'s module.hathor_youtube_cookies base64decode()s it back; the hathor pod mounts it as a FILE. Cookies expire, so expect to replace this one regularly. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the hathor Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
  type        = string
  sensitive   = true
}

# ==============================================================================
# tnoff-flux GitHub App -- Flux's read credential for docker-apps.
#
# Separate from tnoff-ci on purpose. Flux needs Contents:read on ONE repo and
# holds its credential in-cluster forever; tnoff-ci carries Contents AND
# Workflows WRITE across the whole fleet, so reusing it would turn an
# in-cluster Secret compromise into fleet-wide write access.
#
# Flux authenticates as the App natively (FluxInstance sync.provider = "github",
# supported since Flux 2.5 and verified against the installed 2.9.1 CRD enum).
# source-controller mints and refreshes its own hourly installation tokens from
# the App private key, so unlike a fine-grained PAT there is nothing that
# expires and stops reconciliation silently.
#
# All three are consumed by the bootstrap stack. Locally they reach it through the
# .envrc; in CI they are ENVIRONMENT secrets/variables on the bootstrap-plan and
# bootstrap-apply Environments only (bootstrap-environments.tf), deliberately NOT in
# terraform_ci_vars: a repo-level secret is readable by every workflow job, an
# Environment's only by jobs that pass its branch policy (and, for apply, a reviewer).
# ==============================================================================
# tnoff-terraform GitHub App -- the identity terraform/infra manages GitHub with.
#
# Replaces github_token, which is the human admin PAT. That token carries the
# whole account: every org membership, every repo the human can see, and it
# authenticates AS the human in audit logs. The App is scoped to the repos it
# is installed on, mints 1-hour tokens, is revocable in one click, and appears
# as itself.
#
# Separate from tnoff-ci and tnoff-flux on purpose, and it is the most
# privileged of the three -- Administration:write is what creates repositories
# and manages rulesets. tnoff-ci pushes commits and would not survive being
# given repo-admin; tnoff-flux reads one repo. Three Apps, three blast radii.
#
# Repository permissions the App needs: Administration (read and write) for repositories,
# rulesets and Environments, and Actions (read) because GitHub requires it to GET an Environment
# (without it the apply 403s with "Resource not accessible by integration"). A permission change
# is not live until the installation request is accepted at
# https://github.com/settings/installations/<id>.
#
# Known limitation, unresolved at the time of writing: it is not documented
# whether an installation token can create a repository on a PERSONAL account
# (POST /user/repos). All 23 repos already exist, so this only matters when
# adding a new one -- and it fails loudly with an obvious workaround (create by
# hand, adopt with `import`) rather than silently.
variable "terraform_app_id" {
  type        = number
  description = "App ID of the tnoff-terraform GitHub App. Not a secret. From https://github.com/settings/apps/tnoff-terraform."
}

variable "terraform_app_installation_id" {
  type        = number
  description = "Installation ID of the tnoff-terraform App on this account -- the trailing number in https://github.com/settings/installations/<id>. Not a secret."
}

variable "terraform_app_private_key_b64" {
  type        = string
  sensitive   = true
  description = "Base64 of the tnoff-terraform App private key PEM, single line. Produce with `base64 -w0 tnoff-terraform.*.private-key.pem`. Set in admin/terraform.tfvars (gitignored); terraform/infra base64decodes it for the provider's app_auth block."
}

variable "flux_app_id" {
  type        = number
  description = "App ID of the tnoff-flux GitHub App. Not a secret. From https://github.com/settings/apps/tnoff-flux."
}

variable "flux_app_installation_id" {
  type        = number
  description = "Installation ID of the tnoff-flux App on tnoff/docker-apps -- the trailing number in https://github.com/settings/installations/<id>. Not a secret. Flux accepts githubAppInstallationOwner instead, but the ID has been supported since 2.5 and the owner form is newer, so the ID is the safer pin."
}

variable "flux_app_private_key_b64" {
  type        = string
  sensitive   = true
  description = "Base64 of the tnoff-flux App private key PEM, single line. Base64 for the same reason ci_app_private_key_b64 is: a multi-line PEM does not survive a shell round-trip cleanly. Produce with `base64 -w0 tnoff-flux.*.private-key.pem`. Set in admin/terraform.tfvars (gitignored); bootstrap base64decodes it into the Secret."
}

variable "backstage_app_id" {
  type        = number
  description = "App ID of the tnoff-backstage GitHub App. Not a secret. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the backstage Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
}

variable "backstage_app_client_id" {
  type        = string
  description = "Client ID of the tnoff-backstage GitHub App. Not a secret. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the backstage Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
}

variable "backstage_app_private_key_b64" {
  type        = string
  sensitive   = true
  description = "Base64 of the tnoff-backstage App private key PEM, single line. Stored in Vault as the decoded PEM (backstage_app_private_key_pem). Written to the runtime secrets vault (runtime-secrets.tf) and synced into the backstage Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
}

variable "public_probe_dispatcher_app_id" {
  type        = number
  description = "App ID of the GitHub App the in-cluster public-probe dispatcher uses (Actions: write only, installed on hathor, personal-website, eastbay, magic-mirror-docker and github-workflows). Not a secret. Written to the runtime secrets vault (runtime-secrets.tf) and synced into Secret public-probe-dispatcher by External Secrets Operator (tnoff/docker-apps#1773)."
}

variable "public_probe_dispatcher_app_private_key_b64" {
  type        = string
  sensitive   = true
  description = "Base64 of the dispatcher App private key PEM, single line. Produce with `base64 -w0 <app>.*.private-key.pem`. Stored in Vault as the decoded PEM (public_probe_dispatcher_app_private_key_pem). Written to the runtime secrets vault (runtime-secrets.tf) and synced into Secret public-probe-dispatcher by External Secrets Operator (tnoff/docker-apps#1773)."
}

variable "backstage_mcp_token" {
  type        = string
  sensitive   = true
  description = "Static externalAccess token for Backstage's backend.auth, used by the local backstage-mcp-server client. Written to the runtime secrets vault (runtime-secrets.tf) and synced into the backstage Secrets by External Secrets Operator; no longer pushed to terraform's CI (tnoff/terraform#341)."
}

variable "ci_app_id" {
  type        = number
  description = "App ID of the tnoff-ci GitHub App. Exported so terraform/infra can name it as a ruleset bypass actor (actor_type Integration) and mint installation tokens in CI, replacing the human admin PAT that assemble-changelog needs to push to a protected default branch. Not a secret."
}

variable "ci_app_client_id" {
  type        = string
  description = "Client ID of the tnoff-ci GitHub App (Iv23li... form). Distinct from ci_app_id: actions/create-github-app-token deprecated its `app-id` input in favour of `client-id`, while the ruleset bypass actor still keys on the numeric App ID. Both are needed. Not a secret."
}

variable "ci_app_private_key_b64" {
  type        = string
  description = "Base64 of the tnoff-ci GitHub App private key PEM, single line. Base64 rather than the raw PEM for the same reason OCI_API_KEY_B64 is: GitLab can only mask a single-line value, so a multi-line PEM would have to travel through CI unmasked. Produce with `base64 -w0 tnoff-ci.private-key.pem`; terraform/infra base64decodes it when writing the Actions secret."
  sensitive   = true
}

variable "changelog_app_id" {
  type        = number
  description = "App ID of the changelog GitHub App (contents write only, no workflows). It is the only ruleset bypass actor, because assemble-changelog is the only workflow that pushes straight to a protected `main`; tnoff-ci keeps everything else (renovate, bump-version, tag, trigger-bump-dispatch) without a bypass. Exported so terraform/infra can name it as the bypass actor (actor_type Integration). Not a secret."
}

variable "changelog_app_client_id" {
  type        = string
  description = "Client ID of the changelog GitHub App (Iv23li... form), for actions/create-github-app-token's `client-id` input. Distinct from changelog_app_id, which the ruleset bypass actor keys on. Not a secret."
}

variable "changelog_app_private_key_b64" {
  type        = string
  description = "Base64 of the changelog GitHub App private key PEM, single line, for the same reason as ci_app_private_key_b64. Produce with `base64 -w0 <app>.private-key.pem`; terraform/infra base64decodes it when writing the CHANGELOG_APP_PRIVATE_KEY Actions secret, on the repos that run assemble-changelog only."
  sensitive   = true
}

variable "renovate_app_client_id" {
  type        = string
  description = "Client ID of the Renovate GitHub App (Iv23li... form), the repo-scoped App installed on terraform and terraform-admin only. Written to terraform as the RENOVATE_APP_CLIENT_ID Actions secret, which its scheduled Renovate job passes to the reusable renovate workflow. No numeric App ID is needed: this App is not a ruleset bypass actor. terraform-admin's own copy is hand-set, because a stack cannot own its own repo's secrets."
}

variable "renovate_app_private_key_b64" {
  type        = string
  description = "Base64 of the Renovate GitHub App private key PEM, single line, for the same reason as ci_app_private_key_b64. Produce with `base64 -w0 <app>.private-key.pem`; terraform_repo decodes it so the RENOVATE_APP_PRIVATE_KEY Actions secret holds the PEM itself."
  sensitive   = true
}

variable "gitlab_api_key" {
  description = "GitLab personal access token for admin user"
  type        = string
  sensitive   = true
}

variable "gitlab_ci_service_account_id" {
  description = "Numeric service_account_id (as a string) of the tnoff-ci GitLab group service account, created manually via the GitLab UI. Not a secret."
  type        = string
}

variable "ssh_public_key" {
  description = "SSH public key for OKE worker nodes"
  type        = string
}
