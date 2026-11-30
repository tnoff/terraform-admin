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
