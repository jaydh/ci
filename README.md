# ci

Shared GitHub Actions pieces for jaydh's repos on the homelab runners: one place
to upgrade and audit them. Public, because public repos (jaydanhoward) can only
use actions and workflows from public repos. Nothing here holds a secret.

Callers pin by full commit SHA with the tag as a comment,
`uses: jaydh/ci/<action>@<sha> # v1.2.0`. Dependabot (github-actions, enabled in
every repo) proposes a bump when a new tag is released here, so a change reaches
a repo only when that repo merges the bump. To publish a change: merge it, then
`gh release create vX.Y.Z --generate-notes` (semver: major for a breaking input
change). Untagged commits on main reach nobody.

| Action | What it does |
|---|---|
| `buildkit-image` | Harbor login, remote-BuildKit builder, `docker buildx build --push` (or `output:`), optional skip when the tag already exists |
| `setup-buildx` | Install docker CLI and buildx if missing; use the cluster's rootless BuildKit |
| `harbor-login` | Write registry credentials to a fresh `DOCKER_CONFIG` |
| `sccache` | Shared compile cache when the runner mounts `/sccache`; a no-op elsewhere |
| `loop-setup` | Tools for the agent loops: gh, jq, python3, a `stable` Rust toolchain, the agent user, Claude Code |
| `loop` | One step of the autonomous loops (`role: agent`, `product` or `ops`), from this pinned copy of `loop/scripts/` |
| `workflow-lint` | House rules: SHA-pinned allow-listed actions, no GitHub-hosted runners, `container:` and `timeout-minutes:` on the homelab runners, cargo parallelism capped, no `docker version` |

Example:

```yaml
- uses: jaydh/ci/buildkit-image@<sha>
  with:
    registry: ${{ vars.HARBOR_HOST }}
    username: ${{ secrets.HARBOR_USER }}
    password: ${{ secrets.HARBOR_TOKEN }}
    image: library/app
    tags: |
      latest
      ${{ github.sha }}
```

## The agent loops

`loop/scripts/` holds the builder, product/review and ops loops that circle
grew and jaydanhoward adopted. A repo using them keeps only what differs:

- `.github/workflows/{agent,product,ops}.yml`: triggers, runner, matrix and
  secrets, calling `loop-setup` and `loop` (templates in `loop/.github/workflows/`);
- `.github/loop/config.sh`: identity, `loop_checks`, prompt wording and an
  optional `loop_measurements` hook (every setting, with circle's values, in
  `loop/.github/loop/config.sh`);
- `.github/protected-paths` and `.github/human-review-paths`: the review gates;
- `CLAUDE.md` and the spec or goals document the prompts point at.

Agents can't change the loop scripts: they live here, and a repo takes a new
version only by merging its Dependabot bump. `loop/` mirrors a caller repo's
layout so the tests (`loop/scripts/test-*.sh`, `loop/tests/scripts/`) run as
they did in circle; CI runs them all, the sandbox test as root.

Rules for changing this repo: it runs in every repo's CI with their secrets, so
keep it small, reviewed by the owner, and never let an agent loop push here.
`tests/` covers the scripts; CI runs them, shellcheck and the lint on this repo.
