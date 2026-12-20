#!/usr/bin/env bash
#
# Install the patched github provider (tnoff/terraform-provider-github) into a
# Terraform filesystem mirror and print the CLI config file that points at it.
#
# Why: integrations/github has no resource for the fork-PR contributor approval
# policy yet (integrations/terraform-provider-github#3445, PR #3446), so the
# fleet runs a fork carrying it. The source address stays integrations/github,
# so no .tf file and no state changes; only where the binary comes from does.
# Remove this script, ci/provider-fork.version and every caller once upstream
# releases the resource (the fork's upstream-watch workflow says when).
#
# Usage:
#   ci/install-provider-mirror.sh [--dir DIR] [--stack STACK] [--all-platforms]
#
# Prints one line on stdout: the path of the CLI config. Export it:
#   export TF_CLI_CONFIG_FILE="$(ci/install-provider-mirror.sh)"
#
#   --dir DIR         mirror location (default: ${RUNNER_TEMP:-$HOME/.cache}/terraform-provider-mirror)
#   --stack STACK     do nothing (print nothing, exit 0) unless STACK's lock file
#                     pins integrations/github. Without it, runs unconditionally.
#   --all-platforms   also fetch linux/darwin x amd64/arm64, which
#                     `terraform providers lock` needs to hash every platform
#                     into a lock file (ci/update-lockfiles.sh uses this).
#
# Needs `gh` authenticated (GH_TOKEN in CI). Verifies the zip against the
# release's SHA256SUMS and, unless PROVIDER_MIRROR_NO_ATTESTATION is set, its
# build-provenance attestation. The releases are not GPG-signed.
set -euo pipefail

REPO="tnoff/terraform-provider-github"
root="$(cd "$(dirname "$0")/.." && pwd)"

dir="${RUNNER_TEMP:-${HOME}/.cache}/terraform-provider-mirror"
stack=""
all=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) dir="$2"; shift 2 ;;
    --stack) stack="$2"; shift 2 ;;
    --all-platforms) all=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ -n "${stack}" ]; then
  if ! grep -qs 'integrations/github' "${root}/${stack}/.terraform.lock.hcl"; then
    exit 0
  fi
fi

tag="$(tr -d '[:space:]' < "${root}/ci/provider-fork.version")"
version="${tag#v}"

case "$(uname -s)" in Linux) os=linux ;; Darwin) os=darwin ;; *) echo "unsupported OS" >&2; exit 1 ;; esac
case "$(uname -m)" in x86_64|amd64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; *) echo "unsupported arch" >&2; exit 1 ;; esac

if [ "${all}" = 1 ]; then
  targets=(linux_amd64 linux_arm64 darwin_amd64 darwin_arm64)
else
  targets=("${os}_${arch}")
fi

pkgdir="${dir}/registry.terraform.io/integrations/github"
mkdir -p "${pkgdir}"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

gh release download "${tag}" --repo "${REPO}" --dir "${work}" --pattern '*SHA256SUMS' >&2

for t in "${targets[@]}"; do
  dest="${pkgdir}/terraform-provider-github_${version}_${t}.zip"
  if [ ! -f "${dest}" ]; then
    # GitHub may rewrite characters in an asset name (the '+' in the version),
    # so find the asset by its os_arch suffix and name the mirror file from the
    # tag, which is what Terraform parses the version out of.
    gh release download "${tag}" --repo "${REPO}" --dir "${work}" --pattern "*_${t}.zip" >&2
    got="$(ls "${work}"/*"_${t}.zip")"
    want="$(grep -E "_${t}\.zip\$" "${work}"/*SHA256SUMS | awk '{print $1}')"
    have="$(sha256sum "${got}" | awk '{print $1}')"
    if [ -z "${want}" ] || [ "${want}" != "${have}" ]; then
      echo "checksum mismatch for ${t}: SHA256SUMS says '${want}', zip is '${have}'" >&2
      exit 1
    fi
    if [ -z "${PROVIDER_MIRROR_NO_ATTESTATION:-}" ]; then
      if ! gh attestation --help >/dev/null 2>&1; then
        echo "this gh has no 'attestation' command (needs >= 2.49): upgrade gh, or set" >&2
        echo "PROVIDER_MIRROR_NO_ATTESTATION=1 to check only the release's SHA256SUMS" >&2
        exit 1
      fi
      gh attestation verify "${got}" --repo "${REPO}" >&2
      echo "verified attestation for ${tag} ${t}" >&2
    fi
    echo "verified sha256 for ${tag} ${t}" >&2
    mv "${got}" "${dest}"
  fi
done

cfg="${dir}/terraform.rc"
cat > "${cfg}" <<RC
provider_installation {
  filesystem_mirror {
    path    = "${dir}"
    include = ["registry.terraform.io/integrations/github"]
  }
  direct {
    exclude = ["registry.terraform.io/integrations/github"]
  }
}
RC
echo "${cfg}"
