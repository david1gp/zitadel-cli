#!/usr/bin/env bash
# Installs the zitadel-cli bundle for one user or system-wide.
#
# Usage: ops/install-cli.sh <artifact> [artifact ...] [--system]
#
# The first artifact is the CLI bundle; any further artifacts are installed as
# extra runtime files beside it. The bundle file name carries the release id
# (<version>-<shortsha or timestamp>), which becomes the release directory.
#
# Layout (system mode, root only):
#   ${ZITADEL_CLI_SYSTEM_PREFIX:-/opt}/zitadel-cli/releases/<release-id>/
#   ${ZITADEL_CLI_SYSTEM_PREFIX:-/opt}/zitadel-cli/current -> releases/<release-id>
#   ${ZITADEL_CLI_SYSTEM_BIN_DIR:-/usr/local/bin}/zitadel-cli -> ../.../current/zitadel-cli
#
# Layout (per-user mode):
#   $HOME/.local/share/zitadel-cli/releases/<release-id>/
#   $HOME/.local/share/zitadel-cli/current -> releases/<release-id>
#   $HOME/.local/bin/zitadel-cli -> ../share/zitadel-cli/current/zitadel-cli
#
# The launcher runs Bun: in system mode the runtime is resolved once at
# install time and never comes from a user home; in per-user mode the launcher
# prefers the user's own Bun and falls back to PATH.
#
# The new release is verified with --version before it is activated, the last
# three releases are kept, and no secrets or per-user configuration are
# touched.
set -euo pipefail

umask 022

INSTALL_NAME="zitadel-cli"
BINARY_NAME="zitadel-cli"
BUNDLE_NAME="zitadel-cli.bundle"
LAUNCHER_NAME="zitadel-cli"
KEEP_RELEASES=3

usage() {
  printf 'Usage: ops/install-cli.sh <artifact> [artifact ...] [--system]\n'
}

system_mode=0
artifacts=()
while (($#)); do
  case "${1:-}" in
    --system)
      system_mode=1
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    --)
      shift
      artifacts+=("$@")
      break
      ;;
    *)
      artifacts+=("$1")
      shift
      ;;
  esac
done

if ((${#artifacts[@]} == 0)); then
  usage >&2
  exit 2
fi

for artifact in "${artifacts[@]}"; do
  if [[ ! -f "$artifact" ]]; then
    printf 'Artifact not found: %s\n' "$artifact" >&2
    exit 1
  fi
done

if ! command -v install >/dev/null 2>&1; then
  printf 'Required command not found: install\n' >&2
  exit 1
fi

if ((system_mode)); then
  if [[ "$(id -u)" != "0" && "${ZITADEL_CLI_SYSTEM_ALLOW_NON_ROOT:-}" != "1" ]]; then
    printf 'System-wide installation requires root. Run it as root (for example through sudo) or set ZITADEL_CLI_SYSTEM_ALLOW_NON_ROOT=1 for tests.\n' >&2
    exit 1
  fi
  system_prefix="${ZITADEL_CLI_SYSTEM_PREFIX:-/opt}"
  system_bin_dir="${ZITADEL_CLI_SYSTEM_BIN_DIR:-/usr/local/bin}"
  install_root="$system_prefix/$INSTALL_NAME"
  bin_dir="$system_bin_dir"
else
  if [[ -z "${HOME:-}" ]]; then
    printf 'HOME must be set for a per-user installation.\n' >&2
    exit 1
  fi
  install_root="$HOME/.local/share/$INSTALL_NAME"
  bin_dir="$HOME/.local/bin"
fi

releases_dir="$install_root/releases"

# Resolves the Bun runtime used by the launcher.
# System mode prefers the system toolchain Bun and never falls back to a user
# home, because the launcher runs for every user on the machine.
resolve_bun() {
  local candidate
  if ((system_mode)); then
    if [[ -x /usr/local/bin/bun ]]; then
      printf '/usr/local/bin/bun'
      return 0
    fi
    candidate="$(command -v bun 2>/dev/null || true)"
    if [[ -z "$candidate" ]]; then
      printf 'Bun not found. Install the toolchain Bun at /usr/local/bin/bun.\n' >&2
      return 1
    fi
    # Systemd system units may run without HOME; the home check only applies when it is set.
    if [[ -n "${HOME:-}" && "$candidate" == "$HOME"/* ]]; then
      printf 'Bun for a system-wide installation must not come from a user home (%s). Install the toolchain Bun at /usr/local/bin/bun.\n' "$candidate" >&2
      return 1
    fi
    printf '%s' "$candidate"
    return 0
  fi
  for candidate in "$HOME/.local/bin/bun" "$HOME/.bun/bin/bun"; do
    if [[ -x "$candidate" ]]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  candidate="$(command -v bun 2>/dev/null || true)"
  if [[ -z "$candidate" ]]; then
    printf 'Bun not found for %s (checked ~/.local/bin/bun, ~/.bun/bin/bun, and PATH).\n' "$HOME" >&2
    return 1
  fi
  printf '%s' "$candidate"
}

bun_runtime="$(resolve_bun)" || exit 1

# The release id comes from the artifact file name: zitadel-cli-<release-id>.<ext>
first_artifact="${artifacts[0]}"
artifact_name="$(basename -- "$first_artifact")"
release_id="${artifact_name%.*}"
release_id="${release_id#"$INSTALL_NAME-"}"
release_id="$(printf '%s' "$release_id" | tr -c 'A-Za-z0-9._-' '-')"
release_id="${release_id%-}"
if [[ -z "$release_id" ]]; then
  release_id="$(date -u +%Y%m%d%H%M%S)"
fi

release_dir="$releases_dir/$release_id"
mkdir -p -- "$releases_dir" "$bin_dir"
chmod 0755 -- "$releases_dir" "$install_root"
if ((system_mode)) && [[ "$(id -u)" == "0" ]]; then
  chown root:root "$install_root" "$releases_dir"
fi

# The release is staged first, verified there, and only then moved into place,
# so a failed verification never activates a broken release.
staging_dir="$(mktemp -d "$releases_dir/.staging.XXXXXXXX")"
cleanup() {
  rm -rf -- "$staging_dir"
}
trap cleanup EXIT

install -m 0755 "$first_artifact" "$staging_dir/$BUNDLE_NAME"
for artifact in "${artifacts[@]:1}"; do
  install -m 0644 "$artifact" "$staging_dir/$(basename -- "$artifact")"
done

if ((system_mode)); then
  {
    printf '%s\n' '#!/bin/sh'
    printf '%s\n' '# Generated by ops/install-cli.sh; do not edit.'
    printf 'exec "%s" "%s" "$@"\n' "$bun_runtime" "$release_dir/$BUNDLE_NAME"
  } > "$staging_dir/$LAUNCHER_NAME"
else
  # The per-user launcher resolves Bun and the bundle at run time, so it keeps
  # working when the user's home or Bun installation changes.
  {
    printf '%s\n' '#!/bin/sh'
    printf '%s\n' '# Generated by ops/install-cli.sh; do not edit.'
    printf 'bundle="$HOME/.local/share/%s/releases/%s/%s"\n' "$INSTALL_NAME" "$release_id" "$BUNDLE_NAME"
    printf 'if [ -x "$HOME/.local/bin/bun" ]; then\n'
    printf '  exec "$HOME/.local/bin/bun" "$bundle" "$@"\n'
    printf 'fi\n'
    printf 'if [ -x "$HOME/.bun/bin/bun" ]; then\n'
    printf '  exec "$HOME/.bun/bin/bun" "$bundle" "$@"\n'
    printf 'fi\n'
    printf 'exec "%s" "$bundle" "$@"\n' "$bun_runtime"
  } > "$staging_dir/$LAUNCHER_NAME"
fi
chmod 0755 "$staging_dir/$LAUNCHER_NAME"
# mktemp -d creates the staging directory 0700; every system release must be
# world-readable so all users can traverse and execute it.
if ((system_mode)); then
  chmod 0755 "$staging_dir"
fi

if ((system_mode)) && [[ "$(id -u)" == "0" ]]; then
  chown -R root:root "$staging_dir"
fi

# Move the staged release into place. A previous release with the same id is
# moved aside first, so the active symlink never points at a missing directory.
replaced_release=""
if [[ -d "$release_dir" ]]; then
  replaced_release="$releases_dir/.replaced.$$"
  mv -- "$release_dir" "$replaced_release"
fi
mv -- "$staging_dir" "$release_dir"
trap - EXIT

# Verify the new release before it is activated. A failed check removes the
# new release and restores the previous one.
if ! version_output="$("$release_dir/$LAUNCHER_NAME" --version 2>&1)"; then
  printf 'The new release failed its --version check and was not activated.\n%s\n' "$version_output" >&2
  rm -rf -- "$release_dir"
  if [[ -n "$replaced_release" ]]; then
    mv -- "$replaced_release" "$release_dir"
  fi
  exit 1
fi
if [[ -z "$version_output" ]]; then
  printf 'The new release printed no version and was not activated.\n' >&2
  rm -rf -- "$release_dir"
  if [[ -n "$replaced_release" ]]; then
    mv -- "$replaced_release" "$release_dir"
  fi
  exit 1
fi

if [[ -n "$replaced_release" ]]; then
  rm -rf -- "$replaced_release"
fi


# Replaces a symlink atomically: create a temporary link and rename it over
# the destination, so readers never see a missing link.
atomic_symlink() {
  local target="$1" link_path="$2" temporary
  temporary="$(dirname -- "$link_path")/.$(basename -- "$link_path").tmp.$$"
  rm -f -- "$temporary"
  ln -s -- "$target" "$temporary"
  if mv -fT -- "$temporary" "$link_path" 2>/dev/null; then
    return 0
  fi
  rm -f -- "$link_path"
  mv -f -- "$temporary" "$link_path"
}

# Builds a relative path from a directory to a target path.
relative_path() {
  local from="$1" to="$2"
  local -a from_parts=() to_parts=()
  local IFS='/'
  read -r -a from_parts <<< "${from#/}"
  read -r -a to_parts <<< "${to#/}"
  IFS=$' \t\n'
  local common=0
  while [[ "$common" -lt "${#from_parts[@]}" && "$common" -lt "${#to_parts[@]}" &&
    "${from_parts[$common]}" == "${to_parts[$common]}" ]]; do
    common=$((common + 1))
  done
  local result=""
  local index
  for ((index = common; index < ${#from_parts[@]}; index++)); do
    result="${result}../"
  done
  for ((index = common; index < ${#to_parts[@]}; index++)); do
    if [[ -n "$result" && "$result" != */ ]]; then
      result="${result}/"
    fi
    result="${result}${to_parts[$index]}"
  done
  printf '%s' "$result"
}

atomic_symlink "releases/$release_id" "$install_root/current"

binary_link="$bin_dir/$BINARY_NAME"
atomic_symlink "$(relative_path "$bin_dir" "$install_root/current/$LAUNCHER_NAME")" "$binary_link"

# Keep only the most recent releases.
keep=0
while IFS= read -r existing_release; do
  [[ -n "$existing_release" ]] || continue
  keep=$((keep + 1))
  if [[ "$keep" -gt "$KEEP_RELEASES" ]]; then
    rm -rf -- "$releases_dir/$existing_release"
  fi
done < <(ls -1t "$releases_dir" 2>/dev/null || true)

printf 'Installed %s release %s\n' "$INSTALL_NAME" "$release_id"
