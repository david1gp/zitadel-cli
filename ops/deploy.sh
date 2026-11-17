#!/usr/bin/env bash
# Deployment preflight for @adaptive-ds/zitadel-cli, followed by the CLI rollout.
#
# Order is load-bearing:
#   1. The repository must pass format, type, and test checks.
#   2. The package must build.
#   3. Only then is the CLI built once and installed on every configured
#      target. A CLI failure is never silently skipped.
#
# Configuration lives in .env.deploy-cli (or ZITADEL_CLI_DEPLOY_ENV_FILE):
#   ZITADEL_CLI_DEPLOY_TARGETS, ZITADEL_CLI_REQUIRED_TARGETS.
# Unset or empty required targets mean no requirements; exported variables
# (including empty values) override the file. No account or host names are
# hardcoded here; required-target assertions come from configuration.
set -euo pipefail

echo "Running the local @adaptive-ds/zitadel-cli deployment preflight."
bun run format:check
bun run type-check
bun run test
bun run build

echo "Deploying the zitadel-cli CLI to the configured targets."
bun run deploy:cli
