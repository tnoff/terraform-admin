# Infrastructure bootstrap and handoff

How `terraform-admin` bootstraps the OCI tenancy and hands credentials to the
`terraform` workload repo. For the list of what this stack creates see the
[README](README.md); for rotating what it holds see
[secret-rotation.md](secret-rotation.md).

## The three repos

- **`terraform-modules`** is a library of reusable Terraform modules (oci,
  kubernetes, cloudflare, discord, github, gitlab). It creates nothing on its
  own. Both other repos consume it through `git::` sources pinned to a commit
  SHA (`?ref=<sha>`), bumped by Renovate.
- **`terraform-admin`** (this repo) is a single Terraform root on **local
  state**, applied by hand and rarely. It creates what everything else needs
  before it can run: the OCI admin user and key, the KMS vault, one state
  bucket per workspace, and the credentials and settings the workload repo's CI
  authenticates with.
- **`terraform`** is the workload: Terragrunt stacks (`oci/`, `discord/`,
  `infra/`, `bootstrap/`, `apps/`, `trust/`) with remote state in the buckets
  created here. `oci/` owns the per-stack CI identities and `trust/` the identity-propagation
  trusts and the in-cluster token-exchange app; this repo keeps only the GitHub token-exchange
  app, because that is what CI logs in with. Its CI plans on pull requests and applies on merge to `main`.
  `bootstrap/` is the exception: it has no PR plan, and plans and applies only from `main`
  behind the `bootstrap-plan` and `bootstrap-apply` GitHub Environments (the apply runs only on a manual dispatch; a required reviewer waits on tnoff/terraform going public, tnoff/terraform#114).

## What this stack provisions

All in the tenancy root compartment (`state-backend.tf`, `admin-user.tf`, `mcp-readonly.tf`):

- A KMS vault and AES key that encrypt state at rest, with an IAM policy that
  lets Object Storage use the key.
- One versioned, KMS-encrypted bucket per entry in `var.workspaces`, named
  `terraform-state-<workspace>`. The list is the source of truth for which
  stacks have a state backend.
- IAM user `terraform-admin`, group `terraform-administrators`, a tenancy-wide
  manage policy, and a 4096-bit RSA API key for it (private half exposed as a
  sensitive output and stored in KeePass by `bin/tf`).
- A tenancy-wide read-only user and key (`mcp-readonly-bot`) for the local OCI
  MCP server.
- The `terraform` repo itself on GitHub (`module.terraform_repo`) and the
  GitHub Actions secrets and variables its CI uses, plus the repo's frozen
  GitLab mirror project and its CI variables (a rollback path only).
- Sensitive outputs for the PEMs, the `.envrc` and the MCP profile, copied into
  KeePass by `bin/tf` after each apply. With `write_local_files` they are also
  written to `generated-output/` (gitignored).

The admin stack has **no outputs and no remote state**. Nothing reads its
state; the handoff is only through pushed secrets and written files.

## State backend

This stack's backend is **local** (`backend "local"` in `provider.tf`, at a path
outside the repo tree). That is deliberate: it creates the buckets every other
backend uses. Losing the file means losing clean management of the admin user,
KMS key and state buckets, and it holds every secret in plaintext, so back it
up only to an encrypted target such as a restic repository (see the
[README](README.md#security-notes)). It authenticates with your own
`~/.oci/config` profile, not the admin key it creates.

The workload stacks use the OCI backend: `root.hcl` in `terraform` generates
`terraform-state-<stack>` buckets from each directory name in namespace `tnoff`,
region `us-ashburn-1`. State buckets are referenced by name only, so a new
`terraform` stack needs its name added to `var.workspaces` here and an apply
before its backend can initialise.

## Handoff to `terraform`

Two channels carry the same values:

**CI.** `ci-vars.tf` builds one map, `local.terraform_ci_vars` (OCI auth, every
`TF_VAR_*` input a CI job needs, and the `*_rotated_at` timestamps), and writes
it to the `terraform` repo as `github_actions_secret.terraform` and
`github_actions_variable.terraform`. Anything in `local.terraform_github_public`
(public IDs, the SSH public key, the rotation timestamps) becomes an Actions
*variable* so GitHub does not redact it from logs; everything else is a
*secret*. The same map still feeds GitLab pipeline variables on the mirror
project as a rollback path.

In `terraform`'s workflows the `.github/actions/terragrunt` composite action
exports `TF_VAR_*` and `OCI_*` secrets and variables as environment variables.
It lowercases the `TF_VAR_` suffix (GitHub upper-cases secret names and
terraform's lookup is case-sensitive), base64-decodes `OCI_API_KEY_B64` to a
file, and exports `OCI_PRIVATE_KEY_PATH`. The apply workflows pass each stack
only the secrets it needs (`ci/stack-secrets.json` in `terraform`), so a new
`TF_VAR_` pushed here also needs a line there; the plan matrix still passes the
whole context.

**Vault.** Application runtime secrets (the ones that become Kubernetes Secrets)
are not in that map. `runtime-secrets.tf` writes each one to the runtime secrets
vault (`module.runtime_secrets_vault`, separate from the state-encryption vault)
as an `oci_vault_secret`, and External Secrets Operator syncs it into the
cluster. The vault OCID reaches `terraform` as the
`TF_VAR_runtime_secrets_vault_ocid` Actions variable, and the key that encrypts it as
`TF_VAR_runtime_secrets_key_ocid`, for stacks that write their own values into the vault
(tnoff/terraform#377). A value that a stack and the cluster both
need (the hathor URL token for `infra/`) is
written to both places from the same input.

**Local.** After the apply, `bin/tf` stores an `.envrc` with export lines for the
same values in KeePass (`generated/envrc`), plus the admin PEM (`generated/admin-key`).
Run workload commands through `bin/tf-env`, which loads that `.envrc`, writes the PEM
to `/dev/shm` and points `OCI_PRIVATE_KEY_PATH` at it for the duration of the command:

```bash
cd <terraform checkout>
<terraform-admin checkout>/bin/tf-env terragrunt run --all plan
```

There is no direnv symlink any more. Set `write_local_files` if you want the old
`generated-output/.envrc` back.

Never edit the CI secrets or variables for `tnoff/terraform` by hand; the next
apply here overwrites them. The exception is this repo's own `RENOVATE_APP_*` secrets,
which this stack does not manage. (`terraform`'s TechDocs publish uses the OIDC
trust, so any `TECHDOCS_S3_*` secrets left on it are unused.)

## Bring-up

1. Configure `~/.oci/config` with a profile that can create IAM users, vaults
   and buckets, and create the KeePass entries (see [DEVELOPMENT.md](DEVELOPMENT.md)).
2. In this repo: `bin/tf init && bin/tf apply`. The generated values are synced
   into KeePass.
3. Run `terraform` commands through `bin/tf-env` as above.
4. In `terraform`, apply the stacks in order (`terragrunt run --all apply`).
   `apps/` and `bootstrap/` need a live bastion tunnel and the
   `oci-kms` kubeconfig context. On a fresh tenancy CI cannot sign in until the identities
   (`oci/`) and the trusts (`trust/`) exist, so apply those two locally first with the admin
   key; `trust/` also applies through the trust it manages, and that local apply is its
   recovery path.

Day to day, workload changes are pull requests to `terraform`, module changes
are pull requests to `terraform-modules` followed by a ref bump, and admin-tier
changes (a new workspace bucket, a new CI secret, a rotated credential) are
edits here applied locally.
