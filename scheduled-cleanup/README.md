# Scheduled Cleanup of Stale PR Environments

Automatically finds and cleans up ZAD deployments for closed or merged PRs. Intended to run on a schedule (e.g., weekly) to catch environments that were missed by the normal PR-close cleanup.

It finds those deployments in one of two places, set with `source`: the repository's GitHub environments (the default) or the ZAD project itself. For projects that do not create a GitHub environment per preview, `source: zad` is the recommended choice; the default stays `github-environments` so existing workflows behave as before.

## Inputs

| Name | Required | Default | Description |
|------|----------|---------|-------------|
| `api-key` | Yes | - | ZAD API token (`ZAD_API_KEY` secret) |
| `project-id` | Yes | - | ZAD project identifier |
| `source` | No | `github-environments` | Where to look for PR deployments: `github-environments` or `zad` |
| `environment-pattern` | No | `^pr-?[0-9]+$` | Regex pattern to match PR environments (with `source: zad`, matched against the deployment name) |
| `pr-number-pattern` | No | `s/^pr-\{0,1\}//` | Sed expression to extract PR number from environment name |
| `max-age-days` | No | `0` | Also cleanup environments older than N days regardless of PR state (0 to disable) |
| `dry-run` | No | `false` | List stale environments without deleting |
| `fail-on-error` | No | `false` | Exit non-zero when a PR state could not be read or a cleanup failed, after cleaning up everything that could be cleaned up |
| `delete-github-env` | No | `true` | Delete the GitHub environment |
| `delete-github-deployments` | No | `true` | Delete GitHub deployments for each environment |
| `delete-container` | No | `false` | Delete the PR's container versions from GHCR (see [Which Container Versions Are Deleted](#which-container-versions-are-deleted)) |
| `container-org` | No | `''` | Organization owning the container |
| `container-name` | No | `''` | Container package name |
| `container-names` | No | `''` | Container package names separated by whitespace or newlines, for projects with more than one image; combined with `container-name` |
| `container-tag-patterns` | No | `pr-{pr} pr-{pr}-*` | Tag patterns of the images to delete, separated by whitespace; `{pr}` is the PR number from the deployment name and `*` matches any run of characters |
| `github-token` | No | `github.token` | GitHub token for API operations |
| `github-admin-token` | No | `''` | GitHub token for environment deletion (needs repo admin permission) |
| `api-base-url` | No | `https://operations-manager.rig.prd1.gn2.quattro.rijksapps.nl/api` | ZAD Operations Manager API base URL |
| `max-retries` | No | `3` | Maximum number of retries for transient ZAD API errors (0 to disable) |
| `retry-delay` | No | `2` | Initial retry delay in seconds (doubles each retry) |
| `task-timeout` | No | `300` | Maximum time in seconds to wait for async task completion |
| `task-poll-interval` | No | `3` | Seconds between task status polls |

## Outputs

| Name | Description |
|------|-------------|
| `stale-count` | Number of stale environments found |
| `cleaned-count` | Number of environments successfully cleaned (always `0` when skipped or no stale envs) |
| `stale-environments` | JSON array of stale environment names |
| `failed-count` | Number of stale deployments that were found but not fully cleaned up (always `0` when skipped or no stale envs) |
| `lookup-failed-count` | Number of deployments whose PR state could not be read (a failed lookup is no proof that the PR is closed, so only the age check can still mark them stale) |

## Example Usage

### Weekly Cleanup

```yaml
name: Cleanup Stale Preview Environments
on:
  schedule:
    - cron: '0 2 * * 1'  # Weekly on Monday at 02:00
  workflow_dispatch:

# Prevent concurrent cleanup runs
concurrency:
  group: scheduled-cleanup
  cancel-in-progress: false

jobs:
  cleanup:
    runs-on: ubuntu-latest
    permissions:
      deployments: write
      packages: write
      pull-requests: read
    steps:
      - uses: RijksICTGilde/zad-actions/scheduled-cleanup@v4
        with:
          api-key: ${{ secrets.ZAD_API_KEY }}
          project-id: my-project
          environment-pattern: '^pr-?[0-9]+$'
          delete-container: true
          # Every build of each closed PR; {pr} is the number from the deployment name
          container-tag-patterns: 'pr-{pr} pr-{pr}-*'
          container-org: my-org
          container-name: my-app
          github-admin-token: ${{ secrets.GITHUB_ADMIN_TOKEN }}
```

### Projects Without GitHub Environments

Deployments are found in ZAD itself, so no GitHub environment per preview is needed. Two images per PR, and a failure is reported instead of swallowed:

```yaml
- uses: RijksICTGilde/zad-actions/scheduled-cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    source: zad
    fail-on-error: true
    delete-github-env: false
    delete-container: true
    # Every build of each closed PR; {pr} is the number from the deployment name
    container-tag-patterns: 'pr-{pr} pr-{pr}-*'
    container-org: my-org
    container-names: |
      my-app
      my-app-worker
```

### Dry Run First

Test what would be cleaned up without actually deleting anything:

```yaml
- uses: RijksICTGilde/zad-actions/scheduled-cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    dry-run: true
```

### Age-Based Cleanup

Clean up environments older than 30 days, even if the PR is still open:

```yaml
- uses: RijksICTGilde/zad-actions/scheduled-cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    max-age-days: 30
```

### Custom Environment Naming

If your environments use a different naming convention (e.g., `preview-123`):

```yaml
- uses: RijksICTGilde/zad-actions/scheduled-cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    environment-pattern: '^preview-[0-9]+$'
    pr-number-pattern: 's/^preview-//'
```

## How It Works

1. **Scan**: Lists candidates: GitHub environments or ZAD deployments (per source). A failed listing fails the action instead of reading as "nothing to do"
2. **Filter**: Matches the environment or deployment name against `environment-pattern`
3. **Check**: For each match, extracts the PR number and checks if the PR is still open
4. **Age check**: If `max-age-days` is set, also marks environments older than N days as stale, whatever the PR state was, including a state that could not be read
5. **Cleanup**: For each stale environment (unless `dry-run`):
   - Submits a delete task to the ZAD V2 async API and polls until completion (with retry on transient errors)
   - Deletes GitHub deployments (marks inactive, then deletes)
   - Deletes the GitHub environment (if `github-admin-token` provided) — skipped when the ZAD delete failed
   - Deletes the container versions matching `container-tag-patterns` in every package in `container-name` and `container-names` (if `delete-container` enabled) — skipped when the ZAD delete failed

An environment counts toward `cleaned-count` only when every step for it succeeded, and toward `failed-count` otherwise. A ZAD deployment that was already gone (`not_found`) counts as clean.

## A PR State That Cannot Be Read

A failed PR lookup is no proof the PR is closed, so the deployment is not marked stale by that criterion. The lookup is reported as a warning and counted in `lookup-failed-count`. The age check still fires, so a deployment without a readable PR state is cleaned up when old enough.

With `fail-on-error: true`, the action exits non-zero if `lookup-failed-count` or `failed-count` is above zero (after cleaning up what could be cleaned).

## Which Container Versions Are Deleted

For a PR environment `pr-123`, every version of every package whose tag matches one of the `container-tag-patterns` is deleted. The default `pr-{pr} pr-{pr}-*` takes every build of the PR. Each push leaves the previous build only with its fixed `pr-123-20261209-144056-db31b46` tag, so a moving `pr-123` alone leaves every earlier build behind.

`{pr}` is the PR number `pr-number-pattern` reads off the deployment name. In a pattern `*` stands for any run of characters; everything else is literal (a `.` is a dot), and a pattern matches a whole tag:

| Patterns | Matches | Does not match |
|----------|---------|----------------|
| `pr-1 pr-1-*` | `pr-1`, `pr-1-20261201-abc` | `pr-10`, `pr-10-20261201-abc`, `xpr-1-abc`, `main` |
| `preview-{pr}-*` for `pr-1` | `preview-1-20261201-abc` | `preview-10-20261201-abc`, `pr-1` |
| `v1.2*` | `v1.2`, `v1.2.3` | `v1x2` |

A version with more than one matching tag is deleted once. The listing is paginated, so images are found behind however many other builds the package holds.

A listing or delete that fails is reported as a warning and counts toward `failed-count` (so `fail-on-error: true` fails the run). Once the ZAD deployment is gone, no later run finds the image, so a leftover must be removed by hand.

GHCR refuses to delete the last tagged version of a package, and this action never deletes a whole package to get around that: deleting a package cannot be undone, and here the tags come from patterns, not from a tag someone named. Such a version is left behind with a warning and counts toward `failed-count`.

Images without a tag (the per-architecture manifests, and versions that lost every tag) are not touched; a GHCR retention policy is the tool for those.

## Failed ZAD Deletes

When the ZAD delete fails, the GitHub environment and container image are deliberately kept:

- With `source: github-environments` the environments listing is the only discovery mechanism this action has. Deleting the environment while its ZAD deployment still exists would orphan that deployment permanently — no later run could find it.
- A live deployment may still pull the container image.

Such environments are picked up again on the next scheduled run.

## Retry Behavior

Only the ZAD API delete call is retried on transient errors. GitHub API calls (deployments, environments, containers) are not retried — they use best-effort error handling.

| HTTP Code | Retries? | Reason |
|-----------|----------|--------|
| 000 | Yes | Network error / timeout |
| 429 | Yes | Rate limit |
| 500-504 | Yes | Server errors |
| 401, 403 | No | Authentication / authorization |
| 404 | No | Already deleted |

Backoff is exponential: 2s -> 4s -> 8s (default). Set `max-retries: '0'` to disable.

## Concurrency

Use a `concurrency` group in your workflow to prevent overlapping cleanup runs (e.g., if a manual trigger overlaps with a scheduled run):

```yaml
concurrency:
  group: scheduled-cleanup
  cancel-in-progress: false
```

## Permissions

```yaml
permissions:
  deployments: write    # For deleting GitHub deployments
  packages: write       # For deleting container images
  pull-requests: read   # For checking PR state
```

For environment deletion, a `github-admin-token` with repo admin access is required (the default `GITHUB_TOKEN` cannot delete environments).
