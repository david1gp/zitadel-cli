#!/usr/bin/env bash
# Deploys the zitadel-cli CLI to every configured target.
#
# Usage: bun run deploy:cli [--dry-run] [--require-target <target> ...]
#
# Configuration comes from .env.deploy-cli (or $ZITADEL_CLI_DEPLOY_ENV_FILE),
# parsed as text and never sourced. Exported variables override the file.
#   ZITADEL_CLI_DEPLOY_TARGETS   space separated list of targets
#   ZITADEL_CLI_REQUIRED_TARGETS targets whose failure fails the run
#
# Target grammar:
#   local             install for the current user
#   system            install system-wide on this machine (requires root)
#   user@host         install for that user on a remote machine over ssh
#   user@host:system  install system-wide on a remote machine over ssh
#
# The CLI is built once and the same artifact is installed on every target.
# No host or account names are hardcoded here; targets come from configuration.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"
# shellcheck source=deploy-cli-config.sh
source "$SCRIPT_DIR/deploy-cli-config.sh"

INSTALL_NAME="zitadel-cli"
BINARY_NAME="zitadel-cli"

usage() {
  printf 'Usage: bun run deploy:cli [--dry-run] [--require-target <target> ...]\n'
}

DRY_RUN=0
REQUIRE_FLAGS=()
while (($#)); do
  case "${1:-}" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --require-target)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        usage >&2
        exit 2
      fi
      REQUIRE_FLAGS+=("$2")
      shift 2
      ;;
    --require-target=*)
      if [[ -z "${1#--require-target=}" ]]; then
        usage >&2
        exit 2
      fi
      REQUIRE_FLAGS+=("${1#--require-target=}")
      shift
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

load_deploy_cli_config || exit 1
ENV_FILE="$DEPLOY_CLI_ENV_FILE"

TARGETS_TEXT="${ZITADEL_CLI_DEPLOY_TARGETS:-}"
TARGETS_TEXT="${TARGETS_TEXT//$'\n'/ }"
read -r -a TARGETS <<< "$TARGETS_TEXT" || true
if [[ "${#TARGETS[@]}" -eq 0 || -z "${TARGETS[0]:-}" ]]; then
  # A generic repository without configured targets is a no-op, not a failure.
  printf 'no CLI deploy targets configured\n'
  if [[ -n "${ZITADEL_CLI_REQUIRED_TARGETS:-}" ]]; then
    printf 'Required deployment target missing: %s (resolved targets: none).\n' "$ZITADEL_CLI_REQUIRED_TARGETS" >&2
    exit 1
  fi
  exit 0
fi

REQUIRED_TARGETS=()
if [[ -n "${ZITADEL_CLI_REQUIRED_TARGETS:-}" ]]; then
  REQUIRED_TEXT="${ZITADEL_CLI_REQUIRED_TARGETS//$'\n'/ }"
  read -r -a REQUIRED_TARGETS <<< "$REQUIRED_TEXT" || true
fi
if ((${#REQUIRE_FLAGS[@]})); then
  REQUIRED_TARGETS+=("${REQUIRE_FLAGS[@]}")
fi

target_is_valid() {
  local target="$1"
  case "$target" in
    local | system) return 0 ;;
  esac
  if [[ "$target" =~ ^[A-Za-z0-9._-]+@[A-Za-z0-9][A-Za-z0-9.-]*(:system)?$ ]]; then
    return 0
  fi
  return 1
}

for target in "${TARGETS[@]}"; do
  if ! target_is_valid "$target"; then
    printf 'Invalid deployment target: %s (use local, system, or an SSH destination such as user@host or user@host:system).\n' "$target" >&2
    exit 1
  fi
done

printf 'CLI deployment targets:\n'
printf '  %s\n' "${TARGETS[@]}"

for required in ${REQUIRED_TARGETS[@]+"${REQUIRED_TARGETS[@]}"}; do
  [[ -n "$required" ]] || continue
  required_present=0
  for target in "${TARGETS[@]}"; do
    if [[ "$target" == "$required" ]]; then
      required_present=1
      break
    fi
  done
  if [[ "$required_present" == 0 ]]; then
    printf 'Required deployment target missing: %s (resolved targets: %s).\n' "$required" "${TARGETS[*]}" >&2
    exit 1
  fi
done

if [[ "$DRY_RUN" == 1 ]]; then
  printf 'Dry run: no build, network access, or filesystem writes.\n'
  exit 0
fi

for command_name in bun install ln rm mv mkdir mktemp; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    printf 'Required command not found: %s\n' "$command_name" >&2
    exit 1
  fi
done

if [[ ! -d "$ROOT_DIR/node_modules" ]]; then
  printf 'Dependencies are not installed. Run "bun install" in %s first.\n' "$ROOT_DIR" >&2
  exit 1
fi

package_version="$(sed -n 's/^[[:space:]]*"version":[[:space:]]*"\([^"]*\)".*/\1/p' "$ROOT_DIR/package.json" | head -n 1)"
if [[ -z "$package_version" ]]; then
  printf 'Could not read the package version from %s/package.json.\n' "$ROOT_DIR" >&2
  exit 1
fi
short_sha="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || true)"
if [[ -z "$short_sha" ]]; then
  short_sha="$(date -u +%Y%m%d%H%M%S)"
fi
release_id="${package_version}-${short_sha}"

TEMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf -- "$TEMP_DIR"
}
trap cleanup EXIT
ARTIFACT="$TEMP_DIR/$INSTALL_NAME-$release_id.bundle"

# The CLI ships as a single Bun bundle: the multi-file tsc output and its
# runtime dependencies are inlined, so a release needs no node_modules.
bun build "$ROOT_DIR/src/cli.ts" --target=bun --outfile "$ARTIFACT"
chmod 0755 "$ARTIFACT"

if ! version_output="$(bun "$ARTIFACT" --version 2>&1)"; then
  printf 'The built bundle failed its --version check.\n%s\n' "$version_output" >&2
  exit 1
fi
if [[ -z "$version_output" ]]; then
  printf 'The built bundle printed no version.\n' >&2
  exit 1
fi
printf 'Built %s release %s (%s)\n' "$INSTALL_NAME" "$release_id" "$version_output"

# Installs on one target. Returns non-zero when the installation fails.
install_target() {
  local target="$1"
  local remote_spec remote_user remote_host remote_system=0

  case "$target" in
    local)
      bash "$SCRIPT_DIR/install-cli.sh" "$ARTIFACT"
      printf 'Installed local CLI at %s\n' "$HOME/.local/bin/$BINARY_NAME"
      return 0
      ;;
    system)
      bash "$SCRIPT_DIR/install-cli.sh" "$ARTIFACT" --system
      printf 'Installed system-wide CLI\n'
      return 0
      ;;
  esac

  remote_spec="$target"
  if [[ "$remote_spec" == *":system" ]]; then
    remote_system=1
    remote_spec="${remote_spec%:system}"
  fi
  remote_user="${remote_spec%%@*}"
  remote_host="${remote_spec#*@}"

  for command_name in ssh scp; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
      printf 'Required command not found: %s\n' "$command_name" >&2
      return 1
    fi
  done

  local remote_tmp remote_artifact remote_arguments remote_environment=""
  remote_tmp="$(ssh -- "$remote_user@$remote_host" 'mktemp -d' 2>/dev/null)" || {
    printf 'Could not create a temporary directory on %s.\n' "$remote_host" >&2
    return 1
  }
  remote_tmp="${remote_tmp%%[[:space:]]*}"
  remote_artifact="$remote_tmp/$(basename -- "$ARTIFACT")"
  remote_arguments="$(printf '%q' "$remote_artifact")"
  if [[ "$remote_system" == 1 ]]; then
    remote_arguments="--system $remote_arguments"
    # The system-wide layout is configured on the target machine; forward the
    # settings so both sides install into the same locations.
    if [[ -n "${ZITADEL_CLI_SYSTEM_PREFIX:-}" ]]; then
      remote_environment+=" ZITADEL_CLI_SYSTEM_PREFIX=$(printf '%q' "$ZITADEL_CLI_SYSTEM_PREFIX")"
    fi
    if [[ -n "${ZITADEL_CLI_SYSTEM_BIN_DIR:-}" ]]; then
      remote_environment+=" ZITADEL_CLI_SYSTEM_BIN_DIR=$(printf '%q' "$ZITADEL_CLI_SYSTEM_BIN_DIR")"
    fi
  fi

  if ! scp -- "$ARTIFACT" "$remote_user@$remote_host:$remote_artifact"; then
    ssh -- "$remote_user@$remote_host" "rm -rf -- $(printf '%q' "$remote_tmp")" >/dev/null 2>&1 || true
    printf 'Could not copy the CLI artifact to %s.\n' "$remote_host" >&2
    return 1
  fi

  if ! ssh -- "$remote_user@$remote_host" "env${remote_environment} bash -s -- $remote_arguments" < "$SCRIPT_DIR/install-cli.sh"; then
    ssh -- "$remote_user@$remote_host" "rm -rf -- $(printf '%q' "$remote_tmp")" >/dev/null 2>&1 || true
    printf 'Could not install the CLI on %s.\n' "$remote_host" >&2
    return 1
  fi

  ssh -- "$remote_user@$remote_host" "rm -rf -- $(printf '%q' "$remote_tmp")" >/dev/null 2>&1 || true
  printf 'Installed CLI on %s\n' "$remote_user@$remote_host"
  return 0
}

target_is_required() {
  local target="$1"
  local required
  for required in ${REQUIRED_TARGETS[@]+"${REQUIRED_TARGETS[@]}"}; do
    if [[ "$required" == "$target" ]]; then
      return 0
    fi
  done
  return 1
}

failed_targets=()
for target in "${TARGETS[@]}"; do
  if install_target "$target"; then
    continue
  fi
  if target_is_required "$target"; then
    printf 'Required deployment target failed: %s\n' "$target" >&2
    exit 1
  fi
  printf 'Warning: deployment target failed and was skipped: %s\n' "$target" >&2
  failed_targets+=("$target")
done

if [[ "${#failed_targets[@]}" -gt 0 ]]; then
  printf 'Warning: %d deployment target(s) failed: %s\n' "${#failed_targets[@]}" "${failed_targets[*]}" >&2
fi
