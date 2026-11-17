#!/usr/bin/env bash
# Shell tests for the zitadel-cli deployment scripts.
#
# The tests never need root: the system-wide install runs against a temporary
# prefix and binary directory, with ZITADEL_CLI_SYSTEM_ALLOW_NON_ROOT=1 as the
# only escape hatch. The installed artifacts are small Bun scripts so the
# version check exercises a real runtime.
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
DEPLOY_SCRIPT="$ROOT_DIR/ops/deploy-cli.sh"
INSTALL_SCRIPT="$ROOT_DIR/ops/install-cli.sh"
CONFIG_SCRIPT="$ROOT_DIR/ops/deploy-cli-config.sh"

TEST_DIR="$(mktemp -d)"
trap 'rm -rf -- "$TEST_DIR"' EXIT

export HOME="$TEST_DIR/home"
mkdir -p "$HOME"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}
assert_contains() {
  [[ "$1" == *"$2"* ]] || fail "Expected output to contain: $2"
}
assert_not_contains() {
  [[ "$1" != *"$2"* ]] || fail "Expected output not to contain: $2"
}
assert_exists() {
  [[ -e "$1" ]] || fail "Expected path to exist: $1"
}
assert_not_exists() {
  [[ ! -e "$1" ]] || fail "Expected path not to exist: $1"
}

export ZITADEL_CLI_SYSTEM_ALLOW_NON_ROOT=1
export ZITADEL_CLI_SYSTEM_PREFIX="$TEST_DIR/opt"
export ZITADEL_CLI_SYSTEM_BIN_DIR="$TEST_DIR/opt-bin"

mkdir -p "$TEST_DIR/artifacts"
write_bundle() {
  local path="$1" body="$2"
  {
    printf '%s\n' '#!/usr/bin/env bun'
    printf '%s\n' "$body"
  } > "$path"
}

write_bundle "$TEST_DIR/artifacts/zitadel-cli-1.2.3-abc1234.bundle" 'console.log("0.0.0-test")'

# --- System-wide install ----------------------------------------------------

output="$(bash "$INSTALL_SCRIPT" "$TEST_DIR/artifacts/zitadel-cli-1.2.3-abc1234.bundle" --system 2>&1)" ||
  fail "System-wide install failed: $output"
assert_contains "$output" 'Installed zitadel-cli release 1.2.3-abc1234'

release_dir="$ZITADEL_CLI_SYSTEM_PREFIX/zitadel-cli/releases/1.2.3-abc1234"
assert_exists "$release_dir/zitadel-cli.bundle"
assert_exists "$release_dir/zitadel-cli"
assert_exists "$ZITADEL_CLI_SYSTEM_PREFIX/zitadel-cli/current"
assert_exists "$ZITADEL_CLI_SYSTEM_BIN_DIR/zitadel-cli"

[[ "$(readlink "$ZITADEL_CLI_SYSTEM_PREFIX/zitadel-cli/current")" == "releases/1.2.3-abc1234" ]] ||
  fail 'The current symlink does not point at the new release'
[[ -x "$release_dir/zitadel-cli" ]] || fail 'The launcher is not executable'
[[ -x "$release_dir/zitadel-cli.bundle" ]] || fail 'The bundle is not executable'

# System releases must be traversable and executable by every user, not just root.
[[ "$(stat -c %a "$release_dir")" == "755" ]] || fail 'The release directory is not world-readable'

# The system launcher resolves Bun at install time and never from a user home.
launcher_content="$(cat "$release_dir/zitadel-cli")"
assert_not_contains "$launcher_content" '$HOME'
assert_contains "$launcher_content" 'exec'

# The binary link resolves to the launcher of the current release.
binary_target="$(readlink "$ZITADEL_CLI_SYSTEM_BIN_DIR/zitadel-cli")"
assert_contains "$binary_target" 'zitadel-cli/current/zitadel-cli'
[[ -x "$ZITADEL_CLI_SYSTEM_BIN_DIR/zitadel-cli" ]] || fail 'The binary link is not executable'

# Installing the same release again is idempotent.
bash "$INSTALL_SCRIPT" "$TEST_DIR/artifacts/zitadel-cli-1.2.3-abc1234.bundle" --system >/dev/null ||
  fail 'Repeated system-wide install failed'
[[ "$(readlink "$ZITADEL_CLI_SYSTEM_PREFIX/zitadel-cli/current")" == "releases/1.2.3-abc1234" ]] ||
  fail 'Repeated install changed the current release'
assert_not_exists "$ZITADEL_CLI_SYSTEM_PREFIX/zitadel-cli/releases/.staging."

# Only the three most recent releases are kept.
for release in 1.2.4 1.2.5 1.2.6; do
  write_bundle "$TEST_DIR/artifacts/zitadel-cli-$release.bundle" 'console.log("0.0.0-test")'
  bash "$INSTALL_SCRIPT" "$TEST_DIR/artifacts/zitadel-cli-$release.bundle" --system >/dev/null ||
    fail "Install of release $release failed"
  sleep 1
done
kept_releases="$(find "$ZITADEL_CLI_SYSTEM_PREFIX/zitadel-cli/releases" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')"
[[ "$kept_releases" == "3" ]] || fail "Expected 3 kept releases, found $kept_releases"
assert_not_exists "$ZITADEL_CLI_SYSTEM_PREFIX/zitadel-cli/releases/1.2.3-abc1234"

# A failing version check keeps the previous release active.
previous_release="$(readlink "$ZITADEL_CLI_SYSTEM_PREFIX/zitadel-cli/current")"
write_bundle "$TEST_DIR/artifacts/zitadel-cli-9.9.9-broken.bundle" 'process.exit(1)'
if bash "$INSTALL_SCRIPT" "$TEST_DIR/artifacts/zitadel-cli-9.9.9-broken.bundle" --system >"$TEST_DIR/out" 2>"$TEST_DIR/err"; then
  fail 'A failing version check unexpectedly succeeded'
fi
assert_contains "$(cat "$TEST_DIR/err")" 'failed its --version check'
[[ "$(readlink "$ZITADEL_CLI_SYSTEM_PREFIX/zitadel-cli/current")" == "$previous_release" ]] ||
  fail 'A failing version check changed the active release'
assert_not_exists "$ZITADEL_CLI_SYSTEM_PREFIX/zitadel-cli/releases/9.9.9-broken"

# A system-wide install without the escape hatch requires root.
if (unset ZITADEL_CLI_SYSTEM_ALLOW_NON_ROOT; bash "$INSTALL_SCRIPT" "$TEST_DIR/artifacts/zitadel-cli-1.2.3-abc1234.bundle" --system) >"$TEST_DIR/out" 2>"$TEST_DIR/err"; then
  fail 'A system-wide install without root unexpectedly succeeded'
fi
assert_contains "$(cat "$TEST_DIR/err")" 'requires root'

# --- Per-user install -------------------------------------------------------

write_bundle "$TEST_DIR/artifacts/zitadel-cli-2.0.0-user.bundle" 'console.log("0.0.0-test")'
output="$(bash "$INSTALL_SCRIPT" "$TEST_DIR/artifacts/zitadel-cli-2.0.0-user.bundle" 2>&1)" ||
  fail "Per-user install failed: $output"
assert_exists "$HOME/.local/share/zitadel-cli/releases/2.0.0-user/zitadel-cli.bundle"
assert_exists "$HOME/.local/share/zitadel-cli/current"
assert_exists "$HOME/.local/bin/zitadel-cli"
[[ "$(readlink "$HOME/.local/share/zitadel-cli/current")" == "releases/2.0.0-user" ]] ||
  fail 'The per-user current symlink does not point at the new release'
per_user_launcher="$(cat "$HOME/.local/share/zitadel-cli/releases/2.0.0-user/zitadel-cli")"
assert_contains "$per_user_launcher" '$HOME/.local/bin/bun'
assert_contains "$per_user_launcher" '$HOME/.bun/bin/bun'

# --- Configuration parsing --------------------------------------------------

export ZITADEL_CLI_DEPLOY_ENV_FILE="$TEST_DIR/env-file"
cat > "$TEST_DIR/env-file" <<'ENV'
ZITADEL_CLI_DEPLOY_TARGETS="local root@deploy-host:system"
ZITADEL_CLI_REQUIRED_TARGETS="root@deploy-host:system"
ENV
parsed="$(ROOT_DIR="$ROOT_DIR" bash -c "source '$CONFIG_SCRIPT'; load_deploy_cli_config; printf '%s|%s' \"\${ZITADEL_CLI_DEPLOY_TARGETS:-}\" \"\${ZITADEL_CLI_REQUIRED_TARGETS:-}\"")"
[[ "$parsed" == "local root@deploy-host:system|root@deploy-host:system" ]] ||
  fail "Configuration parsing produced: $parsed"

# Exported values override the file, including an empty value.
parsed="$(ZITADEL_CLI_DEPLOY_TARGETS="exported" ROOT_DIR="$ROOT_DIR" bash -c "source '$CONFIG_SCRIPT'; load_deploy_cli_config; printf '%s' \"\${ZITADEL_CLI_DEPLOY_TARGETS:-}\"")"
[[ "$parsed" == "exported" ]] || fail "Exported targets did not override the file: $parsed"
parsed="$(ZITADEL_CLI_DEPLOY_TARGETS="" ROOT_DIR="$ROOT_DIR" bash -c "source '$CONFIG_SCRIPT'; load_deploy_cli_config; printf '%s' \"\${ZITADEL_CLI_DEPLOY_TARGETS:-}\"")"
[[ "$parsed" == "" ]] || fail "An exported empty value did not override the file: $parsed"

# An explicitly configured but missing environment file is an error.
if ZITADEL_CLI_DEPLOY_ENV_FILE="$TEST_DIR/missing" ROOT_DIR="$ROOT_DIR" bash -c "source '$CONFIG_SCRIPT'; load_deploy_cli_config" >/dev/null 2>&1; then
  fail 'A missing environment file unexpectedly succeeded'
fi

# Unsafe assignments are parsed as inert text, never executed.
# shellcheck disable=SC2016
cat > "$TEST_DIR/env-file" <<ENV
ZITADEL_CLI_DEPLOY_TARGETS="local"
ZITADEL_CLI_REQUIRED_TARGETS="\$(touch $TEST_DIR/required-exec)"
ENV
parsed="$(ROOT_DIR="$ROOT_DIR" bash -c "source '$CONFIG_SCRIPT'; load_deploy_cli_config; printf '%s' \"\${ZITADEL_CLI_REQUIRED_TARGETS:-}\"")"
assert_not_exists "$TEST_DIR/required-exec"
[[ "$parsed" == *'$('* ]] || fail "The unsafe value was not kept as inert text: $parsed"

# --- Target resolution and dry runs ----------------------------------------

cat > "$TEST_DIR/env-file" <<'ENV'
ZITADEL_CLI_DEPLOY_TARGETS="local root@deploy-host:system"
ENV

output="$(bash "$DEPLOY_SCRIPT" --dry-run)"
assert_contains "$output" 'local'
assert_contains "$output" 'root@deploy-host:system'
assert_contains "$output" 'Dry run'

# Without configured targets the deployment is a no-op.
printf 'ZITADEL_CLI_DEPLOY_TARGETS=""\n' > "$TEST_DIR/empty-env"
output="$(ZITADEL_CLI_DEPLOY_ENV_FILE="$TEST_DIR/empty-env" bash "$DEPLOY_SCRIPT" 2>&1)" ||
  fail "An empty target list failed: $output"
assert_contains "$output" 'no CLI deploy targets configured'

# An invalid target fails before any build or network access.
printf 'ZITADEL_CLI_DEPLOY_TARGETS="host; touch %s"\n' "$TEST_DIR/unsafe" > "$TEST_DIR/env-file"
if bash "$DEPLOY_SCRIPT" --dry-run >"$TEST_DIR/out" 2>"$TEST_DIR/err"; then
  fail 'An invalid target unexpectedly succeeded'
fi
assert_contains "$(cat "$TEST_DIR/err")" 'Invalid deployment target'
assert_not_exists "$TEST_DIR/unsafe"

# A missing required target fails the run.
printf 'ZITADEL_CLI_DEPLOY_TARGETS="local"\nZITADEL_CLI_REQUIRED_TARGETS="root@deploy-host:system"\n' > "$TEST_DIR/env-file"
if bash "$DEPLOY_SCRIPT" --dry-run >"$TEST_DIR/out" 2>"$TEST_DIR/err"; then
  fail 'A missing required target unexpectedly succeeded'
fi
assert_contains "$(cat "$TEST_DIR/err")" 'Required deployment target missing: root@deploy-host:system'

# An exported required target overrides the configured one.
output="$(ZITADEL_CLI_REQUIRED_TARGETS="local" bash "$DEPLOY_SCRIPT" --dry-run 2>&1)" ||
  fail "An exported required target unexpectedly failed: $output"

# The --require-target flag asserts a target as well.
if bash "$DEPLOY_SCRIPT" --dry-run --require-target root@deploy-host:system >"$TEST_DIR/out" 2>"$TEST_DIR/err"; then
  fail 'A flag-required target unexpectedly succeeded'
fi
assert_contains "$(cat "$TEST_DIR/err")" 'Required deployment target missing: root@deploy-host:system'

printf 'PASS: deployment CLI shell tests\n'
