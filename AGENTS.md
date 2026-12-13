# AGENTS.md

Guidance for AI coding agents working in this repository. It documents the
non-obvious internals; the user-facing overview is in [README.md](README.md),
setup/test/lint commands are in [DEVELOPMENT.md](DEVELOPMENT.md), and how the
handoff to the workload repo works is in
[docs/infra-bootstrap.md](https://github.com/tnoff/terraform-admin/blob/main/docs/infra-bootstrap.md).

## What this stack is

The bootstrap layer for the workload `terraform` repo. It owns the OCI IAM
user, KMS vault and state buckets, plus the credentials and repo settings the
workload repo's CI consumes. State is **local** by design.

## Non-obvious internals

### `.envrc` generation

`local.envrc_lines` is built by `concat()` with explicit `"\n"` separators
rather than a heredoc. A heredoc preserves the source file's line endings, and
on CRLF systems that broke `get_env()` substitution in the workload repo's
`root.hcl`. The current form forces LF regardless.

`local.envrc_lines` excludes the two PEM-path lines (`local.envrc_path_lines`):
the output `local_envrc` that `bin/tf` syncs into KeePass must not carry a path
that only exists for one run. `bin/tf-env` sets `OCI_PRIVATE_KEY_PATH` itself, to a
file in `/dev/shm`. The `generated-output/` files are opt-in (`write_local_files`)
and use `count`, so turning the variable on or off creates or destroys them.

### `OCI_API_KEY_B64` vs `OCI_PRIVATE_KEY_PATH`

The PEM travels as a single-line base64 env var (`OCI_API_KEY_B64`); multi-line
env vars are flaky across shells. In CI the workload repo's
`.github/actions/terragrunt` composite action decodes it to a file and exports
`OCI_PRIVATE_KEY_PATH`. Locally, `bin/tf-env` writes it to `/dev/shm` for one command. Do not use multi-line PEMs as env vars.

### Duplicated `OCI_*` and `TF_VAR_oci_*`

`local.admin_secrets_bundle` and `local.terraform_ci_vars` both emit
`OCI_TENANCY_OCID` *and* `TF_VAR_oci_tenancy_ocid` (same value). Intentional:
the OCI provider reads `OCI_*`, while the workload stacks read the same values
as input variables so their `terraform_remote_state` blocks can authenticate.

### The secret/variable split

`local.terraform_ci_vars` feeds the GitHub Actions secrets/variables on
`terraform`. `terraform_github_public` lists the values that become Actions
*variables* rather than secrets (public IDs, the SSH public key, `OCI_NAMESPACE`,
`*_rotated_at` timestamps), so GitHub does not redact them from logs. The
default is secret.

A new value goes in `terraform_ci_vars`; add it to `terraform_github_public`
only if it is not sensitive.

The GitLab `terraform` mirror (`module.terraform_gitlab`) gets **no** CI
variables: it is kept for Flux rollback, not to run CI.

### Cluster ServiceAccount trust and exchange app

Not here. The `k8s-workloads` trust, its exchange app (`k8s-workload-exchange`) and the hosted key
set bucket are in tnoff/terraform (`trust/` and `oci/`); see
[in-cluster workload federation](https://github.com/tnoff/terraform/blob/main/docs/k8s-workload-federation.md).
The GitHub exchange app (`oidc-exchange.tf`) is different: it is CI's own login, so it stays here.

### Why this stack owns `terraform`'s repo settings and secrets

A stack must not own the repository, or the credentials, that its own CI runs
from, or an apply could delete what the next run needs to authenticate. This
stack is applied locally, outside CI, so it can always repair what CI stands on.
`terraform/infra` therefore releases `terraform` and does not manage this repo
at all (a stack owning its own housing is the bootstrap paradox). Consequences:

- This repo's own `RENOVATE_APP_*` Actions secrets (the repo-scoped Renovate App) are managed by nothing; rotate them by
  hand (see [secret rotation](https://github.com/tnoff/terraform-admin/blob/main/docs/secret-rotation.md#github-app-private-keys)).
- `terraform`'s TechDocs publish needs no stored secret: it signs in through the
  GitHub OIDC trust (the identity is in tnoff/terraform `oci/techdocs-publishers.tf`). Any `TECHDOCS_S3_*` secrets still
  on that repo are leftovers from the old key and can be deleted by hand.

### Two Discord bot tokens, not one

`discord_bot_token` and `discord_management_token` are two separate Discord
applications. `discord_bot_token` is the live bot's identity: it is written to
the runtime secrets vault (`runtime-secrets.tf`) and synced into the
`discord-bot-token` Secret by External Secrets Operator, and is no longer pushed
to CI. `discord_management_token` only lets `terraform/discord`'s provider
manage server structure and never reaches the cluster. Do not point the provider
at the live bot's token. `cloudflare_api_token` is Vault-only now (`terraform/dns` is gone,
tnoff/terraform#377) and serves cert-manager and external-dns in the cluster, so
rotate it with the `tokens/verify` and TXT-record checks in
`docs/secret-rotation.md`. `hathor_url_token` is still dual-use
(`terraform/infra` reads it).

### Runtime secrets go to Vault, not CI

A value that exists only to become a Kubernetes Secret belongs in
`local.runtime_secrets` (`runtime-secrets.tf`), keyed by the secret's name, with
a matching ExternalSecret in tnoff/docker-apps. Do not add it to `ci-vars.tf`
or `admin-secrets-bundle.tf`. The Vault secret name equals the input name unless
the Secret holds a decoded form of a transport-encoded input (then it is stored
decoded and named for that, for example `backstage_app_private_key_pem`);
renaming one is breaking. Pushing to CI is for what a CI job itself needs.

## Module sources

Modules come from `github.com/tnoff/terraform-modules`, pinned by commit SHA.
When bumping, bump every `?ref=` in the `.tf` files together (`grep -rn '?ref=' *.tf`); Renovate treats each
independently.
