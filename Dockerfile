# syntax=docker/dockerfile:1.29
# Agent sandbox image: T3 Code server (upstream release) + Claude Code + dev toolchain.
# Build:  docker build -t t3-agent .
# Every version is pinned (base images by digest, tools by version). Downloads are checked against the checksum
# file of their release, so Renovate only has to bump the version.

# renovate: datasource=docker
ARG NODE_SLIM_IMAGE=node:26.15.0-trixie-slim@sha256:d1bc497dd8ceb2b022365a924f667bca16d1cfe64079911ede70f426a8346818
# renovate: datasource=docker
ARG UV_IMAGE=ghcr.io/astral-sh/uv:0.13.13

FROM ${UV_IMAGE} AS uv
FROM ${NODE_SLIM_IMAGE}
# renovate: datasource=github-releases depName=pingdotgg/t3code
ARG T3_VERSION=0.1.17
# renovate: datasource=npm depName=pnpm
ARG PNPM_VERSION=12.30.0
# renovate: datasource=npm depName=@anthropic-ai/claude-code
ARG CLAUDE_CODE_VERSION=2.1.351
# renovate: datasource=github-releases depName=cli/cli
ARG GH_VERSION=2.108.0
# renovate: datasource=github-releases depName=jdx/mise
ARG MISE_VERSION=2026.12.10

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git git-lfs openssh-client gnupg \
      ripgrep fd-find jq less procps tini unzip xz-utils zip \
      build-essential pkg-config \
      python3 python3-venv python3-dev \
 && ln -s /usr/bin/fdfind /usr/local/bin/fd \
 && rm -rf /var/lib/apt/lists/*

# T3 Code server: the self-contained Linux runtime that upstream publishes with each release (what `npm i -g t3`
# downloads too). Checked against the release's SHA256SUMS.
RUN cd /tmp \
 && curl -fsSLO "https://github.com/pingdotgg/t3code/releases/download/v${T3_VERSION}/t3-${T3_VERSION}-linux-x64.tar.gz" \
 && curl -fsSL "https://github.com/pingdotgg/t3code/releases/download/v${T3_VERSION}/SHA256SUMS" \
      | grep -E "^[0-9a-f]{64} +\*?t3-${T3_VERSION}-linux-x64\.tar\.gz$" | sha256sum -c - \
 && mkdir -p /opt/t3 \
 && tar -xzf "t3-${T3_VERSION}-linux-x64.tar.gz" -C /opt/t3 --strip-components=1 \
 && rm "t3-${T3_VERSION}-linux-x64.tar.gz" \
 && printf '#!/bin/sh\nexec /opt/t3/t3 "$@"\n' > /usr/local/bin/t3 && chmod 0755 /usr/local/bin/t3 \
 && HOME=/tmp/t3home t3 --version && rm -rf /tmp/t3home

# GitHub CLI
RUN cd /tmp \
 && curl -fsSLO "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_amd64.tar.gz" \
 && curl -fsSL "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_checksums.txt" \
      | grep " gh_${GH_VERSION}_linux_amd64.tar.gz$" | sha256sum -c - \
 && tar -xzf "gh_${GH_VERSION}_linux_amd64.tar.gz" -C /tmp \
 && install -m 0755 "/tmp/gh_${GH_VERSION}_linux_amd64/bin/gh" /usr/local/bin/gh \
 && rm -rf /tmp/gh_*

# mise: per-project tool versions (.mise.toml); installs into $HOME on the workspace PVC
RUN cd /tmp \
 && curl -fsSLO "https://github.com/jdx/mise/releases/download/v${MISE_VERSION}/mise-v${MISE_VERSION}-linux-x64.tar.gz" \
 && curl -fsSL "https://github.com/jdx/mise/releases/download/v${MISE_VERSION}/SHASUMS256.txt" \
      | grep " ./mise-v${MISE_VERSION}-linux-x64.tar.gz$" | sed 's| ./| |' | sha256sum -c - \
 && tar -xzf "mise-v${MISE_VERSION}-linux-x64.tar.gz" -C /tmp \
 && install -m 0755 /tmp/mise/bin/mise /usr/local/bin/mise \
 && rm -rf /tmp/mise /tmp/mise-v*.tar.gz

# uv / uvx for Python projects
COPY --from=uv /uv /uvx /usr/local/bin/

# pnpm (Node projects) and Claude Code
RUN npm install -g pnpm@${PNPM_VERSION} @anthropic-ai/claude-code@${CLAUDE_CODE_VERSION} \
 && npm cache clean --force

# Non-root user: reuse the base image's uid/gid 1000 as "agent".
RUN groupmod -n agent node \
 && usermod -l agent -d /home/agent -m -s /bin/bash node \
 && mkdir -p /workspace && chown agent:agent /workspace

USER agent
ENV HOME=/home/agent \
    T3_BASE_DIR=/workspace/.t3 \
    T3_PORT=3773 \
    NPM_CONFIG_PREFIX=/home/agent/.npm-global \
    PATH=/home/agent/.npm-global/bin:/home/agent/.local/bin:$PATH \
    UV_CACHE_DIR=/home/agent/.cache/uv \
    DISABLE_AUTOUPDATER=1
WORKDIR /workspace
EXPOSE 3773
ENTRYPOINT ["/usr/bin/tini", "--"]
# Bind to loopback: only the Tailscale sidecar (same pod network namespace) proxies to it.
CMD ["sh", "-c", "exec t3 serve --host 127.0.0.1 --port \"$T3_PORT\" --base-dir \"$T3_BASE_DIR\" --no-browser"]
