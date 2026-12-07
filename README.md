# t3-agent: agent sandbox image

**Why this repo exists:** it builds the container image that runs in the homelab's agent sandboxes
(k3s + gVisor, managed from [`cicdamen-infra/homelab-k3s`](https://github.com/cicdamen-infra/homelab-k3s)). Each
sandbox runs a T3 Code server that the T3 app on phone and Mac connects to, with Claude Code and a dev toolchain
next to it.

T3 Code itself comes from upstream ([`pingdotgg/t3code`](https://github.com/pingdotgg/t3code)) as the ready-built
Linux runtime published with each release. We don't fork or build T3: we take released versions, which also
match the released phone and desktop apps. (This replaced a fork that built T3 from source: slower builds, a
2.6 GB image, and fork maintenance.)

It lives in the `cicdamen-infra` org, out of reach of the GitHub token inside the sandboxes, so an agent cannot
change its own image.

## What is in it

| File | What it does |
|---|---|
| `Dockerfile` | Slim Node base image, the T3 server runtime, and the tools an agent needs. |
| `.github/workflows/build.yml` | Builds and pushes `ghcr.io/cicdamen-infra/t3-agent:<t3 version>-<sha12>` on every push to `main`, and moves the tag `main` to it. On PRs it only builds (no push): that is the check automerge waits for. |
| `renovate.json` | Opens PRs for every pinned version in the Dockerfile and the workflow's actions, and merges them itself once the PR build passes (node majors need approval on the Dependency Dashboard). |

Tools in the image, and why:
- **T3 Code server** (`t3`): what the T3 apps connect to. Runs as `t3 serve` on loopback; the Tailscale sidecar in
  the pod proxies to it.
- **Claude Code**: the agent. Auto-updater disabled; the version is pinned here and bumped through Renovate.
- **Node + pnpm**: Node projects (T3 itself brings its own runtime).
- **git, gh**: clone/push over HTTPS with the sandbox's `GH_TOKEN` (no SSH: egress is port 443 only).
- **python3 + uv**: Python projects.
- **mise**: per-project tool versions from a repo's `.mise.toml`, installed into `$HOME` on the workspace disk, so
  project-specific tools don't need an image rebuild.
- **ripgrep, fd, jq, build-essential**: search and native module builds that agents use constantly.

The image runs as non-root user `agent` (uid 1000) and contains no secrets; the GHCR package is public.

## Versions

Every version is pinned: base images by digest, tools by version. Downloads (T3 runtime, gh, mise) are checked
against the checksum file of their release, so Renovate only bumps the version. Waiting periods: 1 day for T3
releases, 3 days for everything else.

## From a merged PR to running sandboxes

1. Renovate opens a PR here; CI builds the image as a check. If it builds, Renovate merges the PR itself, CI builds
   again on `main` and moves `:main`. Automerge is safe here because nothing reaches the cluster yet.
2. Renovate in `homelab-k3s` sees `:main` move and opens a digest PR there.
3. Merge that by hand, when no agent session is running: Argo syncs, and its `roll-sandboxes` hook recreates the sandbox
   pods, which ends running sessions.

Manual fallback in `homelab-k3s`: `scripts/bump-image.sh [tag]`.

## Known gap

`t3 serve` prints a one-time admin pairing token to stdout at startup, which is the pod log. It expires 5 minutes
after the pod starts, and only the cluster admin can read the logs. The fork had a patch for this
(`T3_HEADLESS_PAIRING=off`); it is not in upstream. Devices pair with `scripts/pair.sh` in `homelab-k3s`.
