# syntax=docker/dockerfile:1
# ─────────────────────────────────────────────────────────────────────────────
# DeepSeek Harness (dsh) — remotely accessible Web UI in a container, with a
# password gate (dsh-web-auth login page) in front of the GUI.
#
#   Build:   docker build -t dsh-remote .
#   Run:     docker run -d --name dsh \
#              -p 8080:3080 \
#              -e DSH_WEB_PASSWORD='change-me' \
#              -e DSH_TRUSTED_HOSTS="192.168.1.5 dsh.example.com" \
#              -v dsh-home:/dsh \
#              -v dsh-workspace:/workspace \
#              dsh-remote
#   Open:    http://<host-ip>:8080   →  login page →  dsh GUI
#
# Authentication: the third-party `dsh-web-auth` plugin swaps the official
# webserver for a request-gated fork (webServer.registerGate). It serves a
# `/login` page, mints an HMAC-signed HttpOnly session cookie, answers `/api`
# and WebSocket upgrades with 401 until logged in, and redirects plain
# navigations to the login page. It stays idle when DSH_WEB_PASSWORD is unset
# (the UI is then open to anyone who can reach the port — not recommended for
# remote access). https://github.com/ZhoufangErqiangu/dsh-web-auth
#
# Why 0.0.0.0 comes from config: the CLI deliberately refuses `--host 0.0.0.0`
# ("would expose remote code execution to the network"), so the all-interfaces
# bind is set in cordis.patch.yml (the web profile's user patch layer, copied
# in below). The /api browser-trust fence still guards every non-loopback
# request: any host/domain browsers use to reach this instance must be listed
# in DSH_TRUSTED_HOSTS (space- or comma-separated `host` or `host:port`
# authorities). `localhost` and 127.0.0.1 always pass without configuration.
# ─────────────────────────────────────────────────────────────────────────────

# dsh supports Node ^22.19 || >=24.
ARG NODE_VERSION=24

FROM node:${NODE_VERSION}-slim

# dsh release to install — pin for reproducible images.
ARG DSH_VERSION=0.1.1-rc.2
# Password-gate plugin, from the maintained fork's GitHub release (prebuilt
# tarball; contains the renderIndex fix that the npm 0.1.0 release lacks).
ARG DSH_WEB_AUTH_REPO=ZhoufangErqiangu/dsh-web-auth
ARG DSH_WEB_AUTH_VERSION=0.1.1

# Small toolset the agent's bash tool commonly needs. Extend this list to suit
# your workloads (e.g. build-essential, openssh-client, ripgrep).
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      git \
      jq \
      unzip \
      procps \
      python3 \
 && rm -rf /var/lib/apt/lists/*

# Install the dsh CLI globally plus pnpm (which manages out-of-tree plugins in
# a profile). The version check fails the build early on a broken install.
RUN npm install --location=global @deepseek-ai/dsh@${DSH_VERSION} pnpm@11 \
 && dsh --version

# Harness home: profiles, sessions, settings, storages. Mount a volume here to
# keep state across container restarts.
ENV DSH_HOME=/dsh
# Working directory of the booted session. Mount a volume here for your work.
ENV DSH_WORKSPACE=/workspace
WORKDIR ${DSH_WORKSPACE}

# Initialize the web profile.
RUN dsh web --dump-config >/dev/null

# Install the password-gate plugin into the profile from the fork's GitHub
# release tarball (prebuilt lib/, npm-pack layout). Release assets are only
# served through the API endpoint (the /releases/download redirect is often
# blocked), so resolve the asset id first.
RUN ASSET_ID="$(curl -fsSL "https://api.github.com/repos/${DSH_WEB_AUTH_REPO}/releases/tags/v${DSH_WEB_AUTH_VERSION}" | jq -r '.assets[0].id')" \
 && curl -fsSL -H "Accept: application/octet-stream" "https://api.github.com/repos/${DSH_WEB_AUTH_REPO}/releases/assets/${ASSET_ID}" -o /tmp/dsh-web-auth.tgz \
 && mkdir -p "${DSH_HOME}/profiles/web/node_modules/dsh-web-auth" \
 && tar xzf /tmp/dsh-web-auth.tgz -C "${DSH_HOME}/profiles/web/node_modules/dsh-web-auth" --strip-components=1 \
 && rm -f /tmp/dsh-web-auth.tgz

# The profile's user patch layer: gated webserver bound to all interfaces plus
# the login gate armed from $DSH_WEB_PASSWORD (see cordis.patch.yml).
COPY cordis.patch.yml "${DSH_HOME}/profiles/web/cordis.patch.yml"

COPY entrypoint.sh /usr/local/bin/dsh-entrypoint
RUN chmod +x /usr/local/bin/dsh-entrypoint

# The web UI port inside the container. Map it with -p (e.g. -p 8080:3080).
EXPOSE 3080

# Healthy once the surface answers. `/` works in both modes: with the gate
# armed it redirects to /login (a 3xx, still a live answer) and without it the
# SPA serves 200.
HEALTHCHECK --interval=15s --timeout=3s --start-period=30s --retries=5 \
  CMD curl -fsS "http://127.0.0.1:${DSH_PORT:-3080}/" >/dev/null || exit 1

VOLUME ["/dsh", "/workspace"]

ENTRYPOINT ["/usr/local/bin/dsh-entrypoint"]
