# ==============================================================================
# Runtime secrets (tnoff/terraform#341)
# ==============================================================================
# The values that exist only to become Kubernetes Secrets. Written here (applied
# locally, with admin credentials); read in-cluster by External Secrets Operator as the
# scoped eso-reader user. A change to a value creates a new secret VERSION, which the
# ExternalSecret picks up on its refresh interval and the secret-age tracker reads as
# the rotation time -- no CI run, no apply of terraform/apps.
#
# One entry per secret, keyed by its Vault secret name. The name is what ExternalSecrets
# reference (remoteRef.key), so renaming one is a breaking change: keep them the same as
# the TF_VAR they replace.
#
# A secret leaves GitHub in two steps, in order: it is written here, then (once its
# ExternalSecret has taken over) the matching TF_VAR is dropped from ci-vars.tf and
# terraform/apps. Until then it exists in both places with the same value.

locals {
  runtime_secrets = {
    openweather_api_key = {
      value       = var.openweather_api_key
      description = "OpenWeather API key, read by the three MagicMirror sites (Secret mirror-openweather-key)."
    }
    bart_api_key = {
      value       = var.bart_api_key
      description = "511.org transit token for mirror-concord (Secret mirror-bart-key, key BART_API_KEY)."
    }
    five11_api_key = {
      value       = var.five11_api_key
      description = "511.org transit token for mirror-dublin and mirror-sanjose (Secret mirror-511-key, key FIVE11_API_KEY)."
    }
    eastbay_contact_email = {
      value       = var.eastbay_contact_email
      description = "Eastbay website setting CONTACT_EMAIL (Secret eastbay-website-creds)."
    }
    eastbay_contact_number = {
      value       = var.eastbay_contact_number
      description = "Eastbay website setting CONTACT_NUMBER (Secret eastbay-website-creds)."
    }
    eastbay_email_host_user = {
      value       = var.eastbay_email_host_user
      description = "Eastbay website setting EMAIL_HOST_USER (Secret eastbay-website-creds)."
    }
    eastbay_email_host_password = {
      value       = var.eastbay_email_host_password
      description = "Eastbay website setting EMAIL_HOST_PASSWORD (Secret eastbay-website-creds)."
    }
    eastbay_flask_secret_key = {
      value       = var.eastbay_flask_secret_key
      description = "Eastbay website setting FLASK_SECRET_KEY (Secret eastbay-website-creds)."
    }
    backstage_app_id = {
      value       = tostring(var.backstage_app_id)
      description = "Backstage GitHub App id (Secret backstage-github-app-credentials, key GITHUB_APP_ID)."
    }
    backstage_app_client_id = {
      value       = var.backstage_app_client_id
      description = "Backstage GitHub App client id (Secret backstage-github-app-credentials, key GITHUB_APP_CLIENT_ID)."
    }
    # Named _pem, not after the TF_VAR: the variable is base64 for CI transport only,
    # and the Secret (and so this value) holds the decoded PEM.
    backstage_app_private_key_pem = {
      value       = base64decode(var.backstage_app_private_key_b64)
      description = "Backstage GitHub App private key, PEM (Secret backstage-github-app-credentials, key private-key.pem)."
    }
    public_probe_dispatcher_app_id = {
      value       = tostring(var.public_probe_dispatcher_app_id)
      description = "GitHub App id of the public-probe dispatcher (Secret public-probe-dispatcher in monitoring, key APP_ID)."
    }
    # Named _pem, not after the TF_VAR: the variable is base64 for shell transport only,
    # and the Secret (and so this value) holds the decoded PEM.
    public_probe_dispatcher_app_private_key_pem = {
      value       = base64decode(var.public_probe_dispatcher_app_private_key_b64)
      description = "Public-probe dispatcher GitHub App private key, PEM (Secret public-probe-dispatcher in monitoring, key PRIVATE_KEY, mounted as a file)."
    }
    backstage_mcp_token = {
      value       = var.backstage_mcp_token
      description = "Backstage externalAccess static token (Secret backstage-mcp-token, key MCP_TOKEN)."
    }
    hathor_vpn_private_key = {
      value       = var.hathor_vpn_private_key
      description = "hathor Mullvad WireGuard private key (Secret hathor-vpn-key, key WIREGUARD_PRIVATE_KEY)."
    }
    hathor_vpn_addresses = {
      value       = var.hathor_vpn_addresses
      description = "Address Mullvad assigned to the hathor device (Secret hathor-vpn-key, key WIREGUARD_ADDRESSES)."
    }
    hathor_vpn_server_hostnames = {
      value       = var.hathor_vpn_server_hostnames
      description = "Mullvad server pool gluetun picks from (Secret hathor-vpn-key, key SERVER_HOSTNAMES)."
    }
    hathor_url_token = {
      value       = var.hathor_url_token
      description = "hathor URL token (Secret hathor-url-token, key TOKEN). Dual-use: infra reads the same input, so it also stays pushed to GitHub."
    }
    hathor_google_api_key = {
      value       = var.hathor_google_api_key
      description = "hathor Google API key (Secret hathor-api-keys, key GOOGLE_API_KEY)."
    }
    hathor_twitch_client_id = {
      value       = var.hathor_twitch_client_id
      description = "hathor Twitch client id (Secret hathor-api-keys, key TWITCH_CLIENT_ID)."
    }
    hathor_twitch_client_secret = {
      value       = var.hathor_twitch_client_secret
      description = "hathor Twitch client secret (Secret hathor-api-keys, key TWITCH_CLIENT_SECRET)."
    }
    # Named _txt, not after the TF_VAR: the variable is base64 for CI transport only, and the
    # Secret (and so this value) holds the decoded cookies file.
    hathor_youtube_cookies_txt = {
      value       = base64decode(var.hathor_youtube_cookies_b64)
      description = "yt-dlp YouTube cookies, Netscape format (Secret hathor-youtube-cookies, key youtube-cookies.txt)."
    }
    discord_spotify_client_id = {
      value       = var.discord_spotify_client_id
      description = "Spotify client id for the discord bot search provider (Secret discord-search-creds, key SPOTIFY_CLIENT_ID)."
    }
    discord_spotify_client_secret = {
      value       = var.discord_spotify_client_secret
      description = "Spotify client secret (Secret discord-search-creds, key SPOTIFY_CLIENT_SECRET)."
    }
    discord_youtube_api_key = {
      value       = var.discord_youtube_api_key
      description = "YouTube Data API key for the discord bot (Secret discord-search-creds, key YOUTUBE_API_KEY)."
    }
    discord_vpn_private_key = {
      value       = var.discord_vpn_private_key
      description = "Mullvad WireGuard private key for the discord downloader gluetun sidecar (Secret discord-vpn-key, key WIREGUARD_PRIVATE_KEY)."
    }
    discord_vpn_addresses = {
      value       = var.discord_vpn_addresses
      description = "Address Mullvad assigned to the discord downloader device (Secret discord-vpn-key, key WIREGUARD_ADDRESSES)."
    }
    # Plain values: the TF_VARs pushed to CI are base64 for transport only, and the Secret
    # holds the decoded values (the live admin-user is 5 bytes).
    grafana_admin_user = {
      value       = var.grafana_admin_user
      description = "Grafana bootstrap admin username (Secret grafana-admin-creds, key admin-user). Only read on Grafana's first boot."
    }
    grafana_admin_password = {
      value       = var.grafana_admin_password
      description = "Grafana bootstrap admin password (Secret grafana-admin-creds, key admin-password). Only read on Grafana's first boot."
    }
    # Vault-only: terraform/dns is gone (tnoff/terraform#377), so nothing in CI needs it. Read by
    # cert-manager and external-dns (docker-apps), each through its own ExternalSecret.
    cloudflare_api_token = {
      value       = var.cloudflare_api_token
      description = "Cloudflare API token for cert-manager DNS01 (Secret cloudflare-api-key, key api-key) and external-dns (Secret external-dns-cloudflare, key api-token)."
    }
    discord_bot_token = {
      value       = var.discord_bot_token
      description = "Discord bot token (Secret discord-bot-token, key DISCORD_TOKEN), read by the gateway and dispatcher."
    }

    # Rotation stamps for the admin-only credentials (tnoff/terraform#377). These never reach
    # the cluster, so there is no Secret to age; the value is the time_static stamp from
    # rotation-tracking.tf, written ONLY so that a new secret version is created when the
    # credential rotates. The secret-age tracker's Vault reader ages every runtime secret by
    # its current version's creation time, which replaces the layer-1-rotation-ledger
    # ConfigMap (and with it terraform/apps' reads of the *_rotated_at CI variables). The
    # stamp is not a secret. No ExternalSecret reads these.
    rotation_discord_management_token = {
      value       = time_static.discord_management_token_rotated_at.rfc3339
      description = "Rotation stamp for Management-only Discord bot token (terraform/discord); its version time is the credential's age (secret-age tracker). No consumer."
    }
    rotation_gitlab_api_key = {
      value       = time_static.gitlab_api_key_rotated_at.rfc3339
      description = "Rotation stamp for GitLab admin PAT (terraform-admin's gitlab provider); its version time is the credential's age (secret-age tracker). No consumer."
    }
    rotation_ssh_public_key = {
      value       = time_static.ssh_public_key_rotated_at.rfc3339
      description = "Rotation stamp for OKE worker-node SSH public key; its version time is the credential's age (secret-age tracker). No consumer."
    }
    rotation_ci_app_private_key = {
      value       = time_static.ci_app_private_key_rotated_at.rfc3339
      description = "Rotation stamp for tnoff-ci GitHub App private key; its version time is the credential's age (secret-age tracker). No consumer."
    }
    rotation_changelog_app_private_key = {
      value       = time_static.changelog_app_private_key_rotated_at.rfc3339
      description = "Rotation stamp for Changelog GitHub App private key; its version time is the credential's age (secret-age tracker). No consumer."
    }
    rotation_terraform_app_private_key = {
      value       = time_static.terraform_app_private_key_rotated_at.rfc3339
      description = "Rotation stamp for tnoff-terraform GitHub App private key; its version time is the credential's age (secret-age tracker). No consumer."
    }
    rotation_oidc_exchange_client_secret = {
      value       = time_static.oidc_exchange_client_secret_rotated_at.rfc3339
      description = "Rotation stamp for GitHub OIDC token-exchange app client secret; its version time is the credential's age (secret-age tracker). No consumer."
    }
  }
}

resource "oci_vault_secret" "runtime" {
  for_each = nonsensitive(toset(keys(local.runtime_secrets)))

  compartment_id = var.oci_tenancy_ocid
  vault_id       = module.runtime_secrets_vault.vault.id
  key_id         = module.runtime_secrets_vault.kms_key.id
  secret_name    = each.key
  description    = local.runtime_secrets[each.key].description

  secret_content {
    content_type = "BASE64"
    content      = base64encode(local.runtime_secrets[each.key].value)
  }

  freeform_tags = {
    "Purpose"   = "runtime-secrets"
    "ManagedBy" = "terraform"
  }
}
