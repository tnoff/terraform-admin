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
    backstage_mcp_token = {
      value       = var.backstage_mcp_token
      description = "Backstage externalAccess static token (Secret backstage-mcp-token, key MCP_TOKEN)."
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
