# Terraform Admin

Bootstrap Terraform for the OCI tenancy that hosts everything else: the
[`terraform`](https://github.com/tnoff/terraform) workload repo's stacks
(`oci/`, `apps/`, `discord/`, `infra/`, plus
`bootstrap/`). It runs locally, on local state, and rarely.

## What this creates

- The OCI `terraform-admin` IAM user, group, policy and API key every other
  stack authenticates with, and a tenancy-wide read-only user for the local OCI
  MCP server
- A KMS vault and key that encrypt state at rest
- A second, separate OCI Vault (`runtime-secrets`) holding the application runtime
  secrets, one `oci_vault_secret` per value (`runtime-secrets.tf`); External Secrets
  Operator syncs them into the cluster, so CI never sees them
- One Object Storage bucket per entry in `var.workspaces`
  ([variables.tf](https://github.com/tnoff/terraform-admin/blob/main/variables.tf)
  is the source of truth), `terraform-state-<workspace>`, used as the remote
  state backend by the workload stacks
- The `terraform` GitHub repo and every CI credential its workflows use, as
  GitHub Actions secrets and variables (plus a frozen GitLab mirror project with
  the same values as CI variables, kept only as a rollback path). Runtime secrets
  that only exist to become Kubernetes Secrets are not among them; they go to the
  runtime secrets vault instead
- The GitHub token-exchange app (CI's own login). The trusts, the in-cluster token-exchange app, the hosted key set
  bucket and the per-stack plan/apply identities are in tnoff/terraform (`trust/` and `oci/`;
  [in-cluster workload federation](https://github.com/tnoff/terraform/blob/main/docs/k8s-workload-federation.md)).
  The overview of everything that signs in to OCI is
  [how things sign in to OCI](https://github.com/tnoff/terraform/blob/main/docs/oci-authentication.md).
- Rotation timestamps for each operator-rotated input
  (`rotation-tracking.tf`)
- Sensitive outputs holding the admin API key PEM, the MCP profile, and an
  `.envrc` with every environment variable the workload stacks need. After each
  apply, `bin/tf` copies them into KeePass; `bin/tf-env` reads them back. Nothing
  is written to `generated-output/` unless `write_local_files` is set

Each credential this stack holds is catalogued as a Backstage `Resource` in
[`catalog-info.yaml`](https://github.com/tnoff/terraform-admin/blob/main/catalog-info.yaml).

## Bootstrap pattern

This repo uses **local state** because it creates the remote state backend
everything else uses. The state file lives outside the repo tree (see
[provider.tf](https://github.com/tnoff/terraform-admin/blob/main/provider.tf)
for the path) so it cannot be committed or wiped by `git clean`. Back it up
yourself; losing it means losing clean management of the IAM user, KMS key and
state buckets. See [Security notes](#security-notes).

How the three repos fit together, and how values reach the workload repo, is in
[infra-bootstrap.md](https://github.com/tnoff/terraform-admin/blob/main/docs/infra-bootstrap.md). In short: CI gets GitHub Actions
secrets and variables pushed by this stack; local runs go through
`bin/tf-env`, which loads the generated `.envrc` from KeePass and puts the admin
PEM in `/dev/shm` for the duration of the command:

```sh
cd <terraform checkout>
<terraform-admin checkout>/bin/tf-env terragrunt run --all plan
```

## Prerequisites

- Terraform `~> 1.9` and Docker (for the pre-commit hooks)
- `keepassxc-cli` and a KeePass database holding the inputs and restic password
  (layout in [DEVELOPMENT.md](DEVELOPMENT.md#keepass-layout))
- OCI CLI configured at `~/.oci/config` with a profile that can create IAM
  users, KMS vaults and Object Storage buckets in the tenancy
- A GitLab personal access token with `api` scope (`gitlab_api_key`)
- Four GitHub Apps already created (`tnoff-terraform`, `tnoff-ci`, `tnoff-flux`,
  `tnoff-backstage`) with their IDs and keys on hand; see
  [variables.tf](https://github.com/tnoff/terraform-admin/blob/main/variables.tf)
  for what each is for and why they are separate

## Usage

Inputs are `TF_VAR_*` environment variables (no checked-in tfvars) that
`bin/tf` loads from KeePass; see [DEVELOPMENT.md](DEVELOPMENT.md#inputs).
`variables.tf` is the complete, current list of inputs.

```bash
bin/tf init
bin/tf plan
bin/tf apply
```

After a successful apply, `bin/tf` copies the generated `.envrc`, the admin and
MCP read-only PEMs and the MCP profile into KeePass (`generated/` under the base
group). If that step fails the state is fine; rerun `bin/tf --sync-keepass`.

To rotate a credential, see [secret-rotation.md](https://github.com/tnoff/terraform-admin/blob/main/docs/secret-rotation.md).

## Security notes

- The state file holds the **unencrypted** admin private key and every
  sensitive `TF_VAR_*` value pushed to GitHub Actions, and the values written to
  the runtime secrets vault. Treat any backup or sync
  target for it as you would those credentials: prefer an encrypted target
  (git-crypt, restic, an encrypted volume) over a general-purpose sync. Relaxing
  this is acceptable only for a personal, single-user tenancy.
- Local layout: the state lives in a real `0700` directory
  outside the repo (path in `provider.tf`), never in a synced folder. The `TF_VAR_*`
  inputs and the restic password are kept in KeePass and loaded into the
  environment by `bin/tf` (one master-password prompt per run), so the plaintext
  never touches disk. The `.kdbx` is now the one thing that cannot be lost: back
  it up together with its keyfile, and keep a break-glass copy elsewhere. The
  off-box state copy is a [restic](https://restic.net) repository (client-side
  encryption), so a sync provider only ever holds ciphertext. No gpg file or
  plaintext restic password file is used any more.
- The generated `.envrc` and PEMs are not written to disk by default. `bin/tf`
  stores them in KeePass; `bin/tf-env` writes the admin PEM to `/dev/shm` for one
  command and shreds it afterwards. The MCP read-only key is the exception: the
  OCI MCP server reads it from a file in `~/.oci/`, which is acceptable for a
  read-only user. Setting `write_local_files` brings back the plaintext files in
  `generated-output/` (gitignored), where full-disk encryption is the control.
- State buckets have versioning enabled; old versions archive after 30 days and
  are deleted after 90.
- Every state bucket is KMS-encrypted via the `terraform-state` vault; Object
  Storage is granted use of the key by `admin-kms-object-storage-policy`.

## Auto-generated reference

[terraform.md](terraform.md) is generated by
[terraform-docs](https://terraform-docs.io/) and lists every input, output,
resource and module. Do not edit it by hand; see
[DEVELOPMENT.md](DEVELOPMENT.md) for how to regenerate.
