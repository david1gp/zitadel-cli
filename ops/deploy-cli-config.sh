#!/usr/bin/env bash
# Shared safe configuration loader for ops/deploy-cli.sh and ops/deploy.sh.
#
# Reads only these keys from the deployment environment file:
#   ZITADEL_CLI_DEPLOY_TARGETS, ZITADEL_CLI_REQUIRED_TARGETS,
#   ZITADEL_CLI_SYSTEM_PREFIX, ZITADEL_CLI_SYSTEM_BIN_DIR
# The file is parsed as text and never sourced, so command substitutions,
# eval payloads, and unrelated assignments cannot execute. Precedence per key:
# an explicitly exported variable (including an empty value) overrides the
# file. Unset or empty required targets mean no requirements.
#
# The environment file defaults to $ROOT_DIR/.env.deploy-cli and can be
# pointed elsewhere with ZITADEL_CLI_DEPLOY_ENV_FILE.
#
# Callers must set ROOT_DIR before sourcing. After load_deploy_cli_config,
# DEPLOY_CLI_ENV_FILE holds the resolved file path.
set -euo pipefail

DEPLOY_CLI_ENV_FILE=""

deploy_cli_config_unquote() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  if ((${#value} >= 2)); then
    local first="${value:0:1}"
    local last="${value: -1}"
    if [[ "$first" == '"' && "$last" == '"' ]]; then
      value="${value:1:${#value}-2}"
    elif [[ "$first" == "'" && "$last" == "'" ]]; then
      value="${value:1:${#value}-2}"
    fi
  fi
  printf '%s' "$value"
}

load_deploy_cli_config() {
  DEPLOY_CLI_ENV_FILE="${ZITADEL_CLI_DEPLOY_ENV_FILE:-$ROOT_DIR/.env.deploy-cli}"

  local targets_exported=0 required_exported=0 prefix_exported=0 bin_dir_exported=0
  local exported_targets="" exported_required="" exported_prefix="" exported_bin_dir=""
  if [[ "${ZITADEL_CLI_DEPLOY_TARGETS+x}" == x ]]; then
    targets_exported=1
    exported_targets="$ZITADEL_CLI_DEPLOY_TARGETS"
  fi
  if [[ "${ZITADEL_CLI_REQUIRED_TARGETS+x}" == x ]]; then
    required_exported=1
    exported_required="$ZITADEL_CLI_REQUIRED_TARGETS"
  fi
  if [[ "${ZITADEL_CLI_SYSTEM_PREFIX+x}" == x ]]; then
    prefix_exported=1
    exported_prefix="$ZITADEL_CLI_SYSTEM_PREFIX"
  fi
  if [[ "${ZITADEL_CLI_SYSTEM_BIN_DIR+x}" == x ]]; then
    bin_dir_exported=1
    exported_bin_dir="$ZITADEL_CLI_SYSTEM_BIN_DIR"
  fi

  local file_targets_set=0 file_required_set=0 file_prefix_set=0 file_bin_dir_set=0
  local file_targets="" file_required="" file_prefix="" file_bin_dir=""
  if [[ -f "$DEPLOY_CLI_ENV_FILE" ]]; then
    local line key value
    while IFS= read -r line || [[ -n "$line" ]]; do
      for key in ZITADEL_CLI_DEPLOY_TARGETS ZITADEL_CLI_REQUIRED_TARGETS ZITADEL_CLI_SYSTEM_PREFIX ZITADEL_CLI_SYSTEM_BIN_DIR; do
        # shellcheck disable=SC2076
        if [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?${key}[[:space:]]*= ]]; then
          value="$(deploy_cli_config_unquote "${line#*=}")"
          case "$key" in
            ZITADEL_CLI_DEPLOY_TARGETS)
              file_targets="$value"
              file_targets_set=1
              ;;
            ZITADEL_CLI_REQUIRED_TARGETS)
              file_required="$value"
              file_required_set=1
              ;;
            ZITADEL_CLI_SYSTEM_PREFIX)
              file_prefix="$value"
              file_prefix_set=1
              ;;
            ZITADEL_CLI_SYSTEM_BIN_DIR)
              file_bin_dir="$value"
              file_bin_dir_set=1
              ;;
          esac
        fi
      done
    done < "$DEPLOY_CLI_ENV_FILE"
  elif [[ "${ZITADEL_CLI_DEPLOY_ENV_FILE+x}" == x ]]; then
    printf 'Deployment environment file not found: %s\n' "$DEPLOY_CLI_ENV_FILE" >&2
    return 1
  fi

  if [[ "$targets_exported" == 1 ]]; then
    ZITADEL_CLI_DEPLOY_TARGETS="$exported_targets"
  elif [[ "$file_targets_set" == 1 ]]; then
    ZITADEL_CLI_DEPLOY_TARGETS="$file_targets"
  else
    unset ZITADEL_CLI_DEPLOY_TARGETS || true
  fi
  if [[ "$required_exported" == 1 ]]; then
    ZITADEL_CLI_REQUIRED_TARGETS="$exported_required"
  elif [[ "$file_required_set" == 1 ]]; then
    ZITADEL_CLI_REQUIRED_TARGETS="$file_required"
  else
    unset ZITADEL_CLI_REQUIRED_TARGETS || true
  fi
  if [[ "$prefix_exported" == 1 ]]; then
    ZITADEL_CLI_SYSTEM_PREFIX="$exported_prefix"
  elif [[ "$file_prefix_set" == 1 ]]; then
    ZITADEL_CLI_SYSTEM_PREFIX="$file_prefix"
  else
    unset ZITADEL_CLI_SYSTEM_PREFIX || true
  fi
  if [[ "$bin_dir_exported" == 1 ]]; then
    ZITADEL_CLI_SYSTEM_BIN_DIR="$exported_bin_dir"
  elif [[ "$file_bin_dir_set" == 1 ]]; then
    ZITADEL_CLI_SYSTEM_BIN_DIR="$file_bin_dir"
  else
    unset ZITADEL_CLI_SYSTEM_BIN_DIR || true
  fi
}
