# shellcheck shell=bash
# KeePass helpers shared by bin/tf and bin/tf-env. Source it after defining
# REPO_ROOT and a die() function; it does nothing on its own.

KP_DB="${TF_KEEPASS_DB:-}"
KP_KEYFILE="${TF_KEEPASS_KEYFILE:-}"
KP_BASE="${TF_KEEPASS_BASE:-Tyler/Tech/terraform-creds}"
KP_BASE="${KP_BASE%/}"
MANIFEST="${REPO_ROOT}/bin/tf-inputs"

# --- KeePass -----------------------------------------------------------------
# The master password is read once and kept in a shell variable (never exported,
# never on a command line); each keepassxc-cli call gets it on stdin.

restic_creds_preset() {
  [[ -n "${RESTIC_PASSWORD:-}${RESTIC_PASSWORD_FILE:-}${RESTIC_PASSWORD_COMMAND:-}" ]]
}

kp_unlock() {
  command -v keepassxc-cli >/dev/null || die "keepassxc-cli not installed"
  [[ -n "${KP_DB}" ]] || die "TF_KEEPASS_DB is not set (path to the .kdbx)"
  [[ -r "${KP_DB}" ]] || die "KeePass database ${KP_DB} not readable"
  if [[ -n "${KP_KEYFILE}" && ! -r "${KP_KEYFILE}" ]]; then
    die "KeePass keyfile ${KP_KEYFILE} not readable"
  fi
  if [[ -z "${TF_KEEPASS_NO_PASSWORD:-}" && -z "${KP_PW+x}" ]]; then
    { : </dev/tty; } 2>/dev/null || die "no terminal to prompt for the KeePass password"
    read -rs -p "KeePass master password: " KP_PW </dev/tty || die "no password given"
    echo >&2
  fi
  # One call that shows keepassxc-cli's own error (wrong password, bad keyfile).
  kp_cli ls "${KP_DB}" "${KP_BASE}" >/dev/null || die "could not open ${KP_DB} at ${KP_BASE}"
}

# kp_cli <subcommand> <args...>: the database and keyfile options are added here.
kp_cli() {
  local sub="$1"; shift
  local -a opts=()
  [[ -n "${KP_KEYFILE}" ]] && opts+=(-k "${KP_KEYFILE}")
  if [[ -n "${TF_KEEPASS_NO_PASSWORD:-}" ]]; then
    opts+=(--no-password)
    keepassxc-cli "${sub}" "${opts[@]}" "$@" </dev/null
  else
    printf '%s\n' "${KP_PW}" | keepassxc-cli "${sub}" "${opts[@]}" "$@"
  fi
}

# kp_password <path under the base>: print the entry's Password field.
kp_password() {
  kp_cli show -s -a Password "${KP_DB}" "${KP_BASE}/$1" 2>/dev/null
}

# Walk the manifest. With "export" set, each value becomes TF_VAR_<name> in this
# shell; otherwise entries are only checked. Every missing entry is reported
# together, so the first run does not turn into one fix per attempt.
kp_inputs() {
  local mode="$1" line optional name val
  local -a missing=()
  [[ -r "${MANIFEST}" ]] || die "${MANIFEST} not found"
  while IFS= read -r line; do
    line="${line%%#*}"
    line="${line//[[:space:]]/}"
    [[ -n "${line}" ]] || continue
    optional=
    if [[ "${line}" == \?* ]]; then optional=1; line="${line#\?}"; fi
    name="${line##*/}"
    if val="$(kp_password "inputs/${line}")"; then
      [[ "${mode}" == export ]] && export "TF_VAR_${name}=${val}"
    elif [[ -z "${optional}" ]]; then
      missing+=("${KP_BASE}/inputs/${line}")
    fi
  done <"${MANIFEST}"
  if ((${#missing[@]})); then
    printf 'tf: missing KeePass entries:\n' >&2
    printf '  %s\n' "${missing[@]}" >&2
    die "${#missing[@]} input(s) not found in ${KP_DB}"
  fi
}

kp_restic_password() {
  RESTIC_PASSWORD="$(kp_password restic/repository-password)" ||
    die "no entry ${KP_BASE}/restic/repository-password in ${KP_DB}"
  export RESTIC_PASSWORD
}


# --- Secrets in memory-backed storage ----------------------------------------
# Anything that must be a file (a PEM for the OCI provider, an attachment to
# import) goes in a private directory on /dev/shm, never on disk, and is shredded
# afterwards. Set a trap on kp_shm_cleanup after calling kp_shm_dir.

kp_shm_dir() {
  [[ -d /dev/shm && -w /dev/shm ]] || die "/dev/shm is not writable; refusing to put secrets on disk"
  SHM_TMP="$(umask 077; mktemp -d /dev/shm/terraform-admin.XXXXXX)"
}

kp_shm_cleanup() {
  if [[ -n "${SHM_TMP:-}" && -d "${SHM_TMP}" ]]; then
    find "${SHM_TMP}" -type f -exec shred -u {} +
    rmdir "${SHM_TMP}"
  fi
  return 0
}

# kp_get_attachment <entry> <attachment>: print an attachment to stdout.
kp_get_attachment() {
  kp_cli attachment-export -q --stdout "${KP_DB}" "${KP_BASE}/$1" "$2" 2>/dev/null
}

# kp_put_attachment <entry> <attachment> <content>: create the entry if needed,
# then replace the attachment. Needs kp_shm_dir first.
kp_put_attachment() {
  local entry="$1" name="$2" content="$3" file
  kp_cli show -q "${KP_DB}" "${KP_BASE}/${entry}" >/dev/null 2>&1 ||
    kp_cli add -q "${KP_DB}" "${KP_BASE}/${entry}" >/dev/null || return 1
  file="${SHM_TMP}/attachment"
  (umask 077; printf '%s\n' "${content}" >"${file}")
  if ! kp_cli attachment-import -q -f "${KP_DB}" "${KP_BASE}/${entry}" "${name}" "${file}" >/dev/null; then
    shred -u "${file}"
    return 1
  fi
  shred -u "${file}"
}
