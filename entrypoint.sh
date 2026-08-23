#!/usr/bin/env bash
# Entrypoint for the dsh-remote container: assembles the `dsh web` invocation
# from the environment and boots it. All profile/plugin setup happens at image
# build time (see Dockerfile).
set -euo pipefail

if [[ -z "${DSH_WEB_PASSWORD:-}" ]]; then
  echo "dsh-remote: WARNING — DSH_WEB_PASSWORD is unset; the Web UI has NO login gate and is open to anyone who can reach it." >&2
fi

args=(web "--no-open" "--port" "${DSH_PORT:-3080}")

# Trusted authorities for the /api browser-trust fence. Loopback (localhost,
# 127.0.0.1) always passes; every OTHER host/domain browsers use to reach this
# instance must be declared here — typically the docker host's IP or a public
# DNS name. Space- or comma-separated; values are `host` (matches any port) or
# `host:port`.
if [[ -n "${DSH_TRUSTED_HOSTS:-}" ]]; then
  IFS=', ' read -r -a trusted_hosts <<< "${DSH_TRUSTED_HOSTS}"
  for authority in "${trusted_hosts[@]}"; do
    [[ -n "${authority}" ]] && args+=(--trusted-host "${authority}")
  done
fi

# Extra arguments passed to `docker run ... image <args>` are appended, so
# callers can add further --trusted-host values or other dsh web flags.
exec dsh "${args[@]}" "$@"
