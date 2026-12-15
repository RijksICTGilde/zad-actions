# Cleanup ZAD Deployment

Removes a ZAD deployment and optionally cleans up associated GitHub resources (environments, deployments, container images).

## Inputs

| Name | Required | Default | Description |
|------|----------|---------|-------------|
| `api-key` | Yes | - | ZAD API token (`ZAD_API_KEY` secret) |
| `project-id` | Yes | - | ZAD project identifier |
| `deployment-name` | Yes | - | Name of the deployment to delete |
| `delete-github-env` | No | `false` | Delete the GitHub environment (requires `github-admin-token`) |
| `delete-github-deployments` | No | `false` | Delete GitHub deployments for this environment (requires `github-token`) |
| `delete-container` | No | `false` | Delete the container image from GHCR |
| `container-org` | No | `''` | Organization owning the container (for image deletion) |
| `container-name` | No | `''` | Container package name (for image deletion) |
| `container-tag` | No | `''` | Container tag(s) to delete, separated by whitespace; `*` is a wildcard. Empty means every build of the pull request (see [Which Container Versions Are Deleted](#which-container-versions-are-deleted)) |
| `containers` | No | `''` | JSON array of containers to delete: `[{"org": "...", "name": "...", "tag": "..."}]`. Takes precedence over `container-org`/`container-name`/`container-tag`. `tag` is optional and follows the same rules as `container-tag` |
| `pr-number` | No | `github.event.pull_request.number` | Pull request number the default container tags are built from, for events that carry no pull request (`workflow_dispatch`) |
| `github-token` | No | `github.token` | GitHub token for deployments/containers/PR (defaults to automatic token) |
| `github-admin-token` | No | `''` | GitHub token for environment deletion (needs repo admin permission) |
| `api-base-url` | No | `https://operations-manager.rig.prd1.gn2.quattro.rijksapps.nl/api` | ZAD Operations Manager API base URL |
| `delete-pr-comment` | No | `true` | Delete the deploy PR comment (runs on a `pull_request` and on a `pull_request_target` event) |
| `comment-header` | No | `## 🚀 Preview Deployment` | Header of the deploy comment to find and delete |
| `skip-bot-prs` | No | `true` | Skip cleanup for PRs created by bots (dependabot, renovate, pre-commit-ci, etc.) |
| `fail-on-error` | No | `false` | Exit non-zero when the ZAD deployment or a container image could not be deleted, after cleaning up everything that could be cleaned up |
| `max-retries` | No | `3` | Maximum number of retries for transient API errors (0 to disable) |
| `retry-delay` | No | `2` | Initial retry delay in seconds (doubles each retry) |
| `task-timeout` | No | `300` | Maximum time in seconds to wait for async task completion |
| `task-poll-interval` | No | `3` | Seconds between task status polls |

## Outputs

| Name                         | Description                                              |
|------------------------------|----------------------------------------------------------|
| `zad-deleted`                | Whether this run deleted the ZAD deployment (`true`/`false`). `false` when the deployment was already gone — a clean end state, not a failure |
| `zad-delete-reason`          | Why the ZAD deployment was not deleted (`not_found` or `error`); empty when it was deleted. `zad-deleted` `false` with `not_found` is a clean end state, `error` means the delete itself failed |
| `github-env-deleted`         | Whether the GitHub environment was deleted               |
| `github-env-delete-reason`   | Why it was not deleted (`not_found`, `permission_denied`, `zad_delete_failed`, `unknown`); empty when it was deleted or when the delete step did not run |
| `github-deployments-deleted` | Whether GitHub deployments were deleted                  |
| `container-deleted`          | Whether the container image was deleted                  |
| `container-failed`           | Whether a container version was left behind: a listing or a delete failed, or a tag pattern matched the last tagged version of a package |
| `pr-comment-deleted`         | Whether the PR comment was deleted                       |
| `skipped`                    | Whether cleanup was skipped due to bot PR detection      |

## Example Usage

### Basic ZAD Cleanup Only

```yaml
- name: Cleanup ZAD deployment
  uses: RijksICTGilde/zad-actions/cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: regel-k4c
    deployment-name: pr73
```

### Full Cleanup (ZAD + GitHub + Container)

```yaml
- name: Full cleanup
  uses: RijksICTGilde/zad-actions/cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: regel-k4c
    deployment-name: pr${{ github.event.pull_request.number }}
    delete-github-env: true
    delete-github-deployments: true
    delete-container: true
    container-org: minbzk
    container-name: regelrecht-mvp
    # Every build of the PR: the moving pr-<n> and the fixed pr-<n>-<date>-<time>-<sha>
    container-tag: 'pr-${{ github.event.pull_request.number }} pr-${{ github.event.pull_request.number }}-*'
    github-admin-token: ${{ secrets.GITHUB_ADMIN_TOKEN }}
```

### Full Cleanup (Multi-Container)

```yaml
- name: Full cleanup
  uses: RijksICTGilde/zad-actions/cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    deployment-name: pr${{ github.event.pull_request.number }}
    delete-container: true
    # Every build of the PR: the moving pr-<n> and the fixed pr-<n>-<date>-<time>-<sha>
    containers: |
      [
        {"org": "my-org", "name": "frontend", "tag": "pr-${{ github.event.pull_request.number }} pr-${{ github.event.pull_request.number }}-*"},
        {"org": "my-org", "name": "api", "tag": "pr-${{ github.event.pull_request.number }} pr-${{ github.event.pull_request.number }}-*"}
      ]
```

### PR Closed Cleanup Workflow

Put the cleanup in a workflow of its own, on `pull_request_target`, not in the build and deploy workflow:

```yaml
# .github/workflows/cleanup-preview.yml
name: Cleanup Preview

on:
  pull_request_target:
    types: [closed]

permissions: {}

jobs:
  cleanup:
    # Fork PRs never got a preview, and this job runs with secrets.
    if: github.event.pull_request.head.repo.full_name == github.repository
    runs-on: ubuntu-latest
    permissions:
      deployments: write
      packages: write
      pull-requests: write  # For delete-pr-comment
    steps:
      # pull_request_target runs with secrets: never check out or run the PR's code here.
      - name: Cleanup PR preview
        uses: RijksICTGilde/zad-actions/cleanup@v4
        with:
          api-key: ${{ secrets.ZAD_API_KEY }}
          project-id: my-project
          deployment-name: pr${{ github.event.pull_request.number }}
          delete-github-env: true
          delete-github-deployments: true
          delete-container: true
          container-org: ${{ github.repository_owner }}
          container-name: ${{ github.event.repository.name }}
          # Every build of the PR: the moving pr-<n> and the fixed pr-<n>-<date>-<time>-<sha>
          container-tag: 'pr-${{ github.event.pull_request.number }} pr-${{ github.event.pull_request.number }}-*'
          github-admin-token: ${{ secrets.GITHUB_ADMIN_TOKEN }}
          # Bot PRs may have a preview too (a manual run), so clean them up; one without a preview ends as not_found.
          # Only a PR Dependabot closes itself runs without secrets, so skip that one.
          skip-bot-prs: ${{ github.actor == 'dependabot[bot]' }}
          delete-pr-comment: true
```

Why a separate workflow on `pull_request_target`:

- GitHub sends no `pull_request` event when a PR with merge conflicts is closed, so a cleanup on `pull_request` never runs for those PRs. `pull_request_target` does fire.
- The job needs the same permissions and secrets as a cleanup on `pull_request`. The difference is that `pull_request_target` also hands them to PRs from a fork. The `if:` guard skips those: a fork PR never got a preview, because the deploy runs on `pull_request`, where a fork gets no secrets.
- `pull_request_target` runs the workflow file from the base branch, so a change to this workflow only takes effect after it is merged.
- A cleanup that fails (ZAD unreachable, an expired token) is not retried, and a deploy run still busy when the PR closes can create the deployment again after it was removed. Run [scheduled-cleanup](../scheduled-cleanup) with `source: zad` as a safety net; it finds and removes what is left behind.

> [!WARNING]
> Never check out or run the PR's code in this workflow. It runs with secrets and a write token, also for PRs from outside. No `actions/checkout` of `github.event.pull_request.head.sha` or `head.ref`, no build, no scripts from the PR. The cleanup action needs no checkout at all.

### Delete PR Comment

When used with the deploy action's `comment-on-pr` feature, the cleanup action can remove the PR comment when the deployment is cleaned up:

```yaml
- uses: RijksICTGilde/zad-actions/cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    deployment-name: pr${{ github.event.pull_request.number }}
    delete-pr-comment: true
    github-token: ${{ secrets.GITHUB_TOKEN }}
```

The action finds the deploy comment by its header (`## 🚀 Preview Deployment` by default) and deletes it.

## Permissions

### Required Workflow Permissions

```yaml
permissions:
  deployments: write   # For delete-github-deployments
  packages: write      # For delete-container
  pull-requests: write # For delete-pr-comment
```

### Token Requirements

| Operation | Token | Permission Required |
|-----------|-------|---------------------|
| Delete ZAD deployment | ZAD API token | `Developer CI` (not on production; production needs `Ops`) |
| Delete GitHub deployments | `github-token` | `deployments: write` |
| Delete GitHub environment | `github-admin-token` | Repository admin access |
| Delete container image | `github-token` | `packages: write` |
| Delete PR comment | `github-token` | `pull-requests: write` |

**Note:** The default `GITHUB_TOKEN` cannot delete GitHub environments. You need a Personal Access Token (PAT) or GitHub App token with admin permissions for the repository.

### Scheduled Stale Environment Cleanup

For automated periodic cleanup of stale PR environments, use the dedicated [scheduled-cleanup](../scheduled-cleanup) action instead of scripting it manually. It handles environment discovery, PR state checking, and cleanup with retry logic built in.

```yaml
- uses: RijksICTGilde/zad-actions/scheduled-cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    delete-github-env: true
    delete-container: true
    # Every build of each closed PR; {pr} is the number from the deployment name
    container-tag-patterns: 'pr-{pr} pr-{pr}-*'
    container-org: my-org
    container-name: my-app
    github-admin-token: ${{ secrets.GITHUB_ADMIN_TOKEN }}
```

### Conditional Cleanup Based on Outputs

Check cleanup results and take action:

```yaml
- name: Cleanup deployment
  id: cleanup
  uses: RijksICTGilde/zad-actions/cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    deployment-name: pr${{ github.event.pull_request.number }}
    delete-github-env: true
    delete-container: true
    container-org: ${{ github.repository_owner }}
    container-name: my-app
    # Every build of the PR: the moving pr-<n> and the fixed pr-<n>-<date>-<time>-<sha>
    container-tag: 'pr-${{ github.event.pull_request.number }} pr-${{ github.event.pull_request.number }}-*'
    github-admin-token: ${{ secrets.GITHUB_ADMIN_TOKEN }}

- name: Report cleanup results
  run: |
    echo "ZAD deleted: ${{ steps.cleanup.outputs.zad-deleted }} (${{ steps.cleanup.outputs.zad-delete-reason }})"
    echo "Environment deleted: ${{ steps.cleanup.outputs.github-env-deleted }}"
    echo "Container deleted: ${{ steps.cleanup.outputs.container-deleted }}"

- name: Notify on incomplete cleanup
  # The action already fails the step on a real delete error, and logs a notice when the
  # deployment was simply already gone. Branch on the job status, not on zad-deleted:
  # `zad-deleted != 'true'` also covers the already-gone case, where there is nothing to
  # clean up by hand.
  if: failure()
  run: echo "::warning::ZAD cleanup did not complete - may need manual cleanup"
```

## Which Container Versions Are Deleted

Without `container-tag` (or `tag` in `containers`), the versions tagged `pr-<number>` and `pr-<number>-*` are deleted: every build of the PR. Each push leaves the previous build only with its fixed `pr-<number>-<date>-<time>-<sha>` tag, so a moving `pr-<number>` alone leaves every earlier build behind. The number comes from the event or from `pr-number` (for events without a pull request). Without either, the action fails rather than guess a tag.

A tag may hold more than one pattern, separated by whitespace, and `*` stands for any run of characters. Everything else is literal (a `.` is a dot), and a pattern matches a whole tag:

| Pattern | Matches | Does not match |
|---------|---------|----------------|
| `pr-1 pr-1-*` | `pr-1`, `pr-1-20261201-abc` | `pr-10`, `pr-10-20261201-abc`, `xpr-1-abc`, `main` |
| `test-abc-*` | `test-abc-1`, `test-abc-2` | `test-abcd-1`, `test-abc` |
| `v1.2*` | `v1.2`, `v1.2.3` | `v1x2` |

A version with more than one matching tag is deleted once. A failed listing or a failed delete is a warning and sets `container-failed`; with `fail-on-error: true` the action ends red after cleaning up everything it could.

GHCR refuses to delete the last tagged version of a package; the only way to remove that image is to delete the whole package. Deleting a package cannot be undone, so this action only does it when the tag names exactly one tag, never for a tag pattern. Under a pattern the version is left behind with a warning and `container-failed`.

Images without a tag (the per-architecture manifests, and versions that lost every tag) are not touched; a GHCR retention policy is the tool for those.

## How It Works

1. **Delete ZAD Deployment**: Submits a delete task to the ZAD Operations Manager V2 async API and polls until completion
2. **Delete GitHub Deployments** (optional): Marks all deployments for the environment as inactive, then deletes them
3. **Delete GitHub Environment** (optional): Deletes the GitHub environment — skipped when step 1 failed, because the environment is the handle `scheduled-cleanup` uses to find and retry the leftover deployment
4. **Delete Container Image** (optional): Finds and deletes every container version whose tag matches `container-tag` (by default every build of the pull request) — skipped when step 1 failed, because a live deployment may still use the image
5. **Delete PR Comment** (optional): Removes the deploy comment from the PR. Runs on `pull_request` and `pull_request_target` events; GitHub sends no `pull_request` event for PRs with merge conflicts

Each step runs independently and won't fail the action if it fails (cleanup is best-effort). Check the outputs to see what was actually deleted.

### Retry Behavior

Only the ZAD API delete call is retried on transient errors. GitHub API calls (deployments, environments, containers) are not retried — they use best-effort error handling.

When the ZAD delete fails, the GitHub environment and container image are deliberately kept so a later run can retry (`github-env-delete-reason` reports `zad_delete_failed`). The `scheduled-cleanup` action picks such environments up automatically; if you do not run it, re-run this cleanup (or clean up manually) after a failed ZAD delete.

| HTTP Code | Retries? | Reason |
|-----------|----------|--------|
| 000 | Yes | Network error / timeout |
| 429 | Yes | Rate limit |
| 500-504 | Yes | Server errors |
| 401, 403 | No | Authentication / authorization |
| 404 | No | Already deleted |

Backoff is exponential: 2s → 4s → 8s (default). Set `max-retries: '0'` to disable.

## Setting Up GITHUB_ADMIN_TOKEN

To delete GitHub environments, you need a token with admin permissions:

1. Create a Personal Access Token (classic) with `repo` scope, or
2. Use a GitHub App token with repository administration permissions

Store this as `GITHUB_ADMIN_TOKEN` in your repository secrets.
