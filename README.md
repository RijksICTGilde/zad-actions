# ZAD Actions

[![CI](https://github.com/RijksICTGilde/zad-actions/actions/workflows/ci.yml/badge.svg)](https://github.com/RijksICTGilde/zad-actions/actions/workflows/ci.yml)
[![License: EUPL-1.2](https://img.shields.io/badge/License-EUPL--1.2-blue.svg)](https://opensource.org/licenses/EUPL-1.2)
[![GitHub release](https://img.shields.io/github/v/release/RijksICTGilde/zad-actions)](https://github.com/RijksICTGilde/zad-actions/releases)
[![Claude Code plugin](https://img.shields.io/badge/Claude_Code-plugin-blueviolet.svg)](https://github.com/MinBZK/overheid-claude-plugins)

Reusable GitHub Actions for deploying to [ZAD](https://github.com/RijksICTGilde/RIG-Cluster) (Zelfservice voor Applicatie Deployment).

## Available Actions

| Action | Description |
|--------|-------------|
| [deploy](./deploy) | Deploy a container image to ZAD |
| [cleanup](./cleanup) | Remove a ZAD deployment and optionally clean up GitHub resources |
| [scheduled-cleanup](./scheduled-cleanup) | Periodically find and clean up stale PR environments |

## Quick Start

### Deploy

```yaml
- name: Deploy to ZAD
  uses: RijksICTGilde/zad-actions/deploy@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    deployment-name: my-deployment
    component: web
    image: ghcr.io/org/app:latest
```

### Deploy (Multi-Component)

```yaml
- name: Deploy to ZAD
  uses: RijksICTGilde/zad-actions/deploy@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    deployment-name: my-deployment
    components: |
      [
        {"name": "web", "image": "ghcr.io/org/web:latest"},
        {"name": "api", "image": "ghcr.io/org/api:latest"}
      ]
```

### Cleanup

```yaml
- name: Cleanup ZAD deployment
  uses: RijksICTGilde/zad-actions/cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    deployment-name: my-deployment
    delete-github-env: true
    delete-github-deployments: true
    delete-container: true
    container-org: my-org
    container-name: my-app
    # Every build of the PR: the moving pr-<n> and the fixed pr-<n>-<date>-<time>-<sha>
    container-tag: 'pr-${{ github.event.pull_request.number }} pr-${{ github.event.pull_request.number }}-*'
    github-token: ${{ secrets.GITHUB_TOKEN }}
    github-admin-token: ${{ secrets.GITHUB_ADMIN_TOKEN }}
```

### Cleanup (Multi-Container)

```yaml
- name: Cleanup ZAD deployment
  uses: RijksICTGilde/zad-actions/cleanup@v4
  with:
    api-key: ${{ secrets.ZAD_API_KEY }}
    project-id: my-project
    deployment-name: my-deployment
    delete-container: true
    # Every build of the PR: the moving pr-<n> and the fixed pr-<n>-<date>-<time>-<sha>
    containers: |
      [
        {"org": "my-org", "name": "frontend", "tag": "pr-${{ github.event.pull_request.number }} pr-${{ github.event.pull_request.number }}-*"},
        {"org": "my-org", "name": "api", "tag": "pr-${{ github.event.pull_request.number }} pr-${{ github.event.pull_request.number }}-*"}
      ]
```

### Scheduled Cleanup

```yaml
name: Cleanup Stale Environments
on:
  schedule:
    - cron: '0 2 * * 1'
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
          source: zad
          fail-on-error: true
          delete-container: true
          # Every build of each closed PR; {pr} is the number from the deployment name
          container-tag-patterns: 'pr-{pr} pr-{pr}-*'
          container-org: my-org
          container-name: my-app
          github-admin-token: ${{ secrets.GITHUB_ADMIN_TOKEN }}
```

`source: zad` finds the PR deployments in the ZAD project itself; the default, `github-environments`, only finds those that still have a GitHub environment. `github-admin-token` is only needed to delete GitHub environments; without environments, leave it out and set `delete-github-env: false`. See [scheduled-cleanup](./scheduled-cleanup) for every input.

## Authentication

### ZAD API token

The `api-key` input takes an API token from the Operations Manager, stored as the `ZAD_API_KEY` repository secret. Tokens live on a project's **Team** tab, under **Leden en tokens**. A token belongs to a member of the project, a person or a service account, and may do what that member's roles allow. Changing the roles or removing the member applies to all of its tokens at once.

For a pipeline that deploys and cleans up PR environments:

1. Add a service account to the project and give it the role `Developer CI`.
2. Make a token for that service account and store it as `ZAD_API_KEY` in your repository secrets. Only an `Admin` of the project can make a token for a service account.

`Developer CI` may create, update and delete deployments that are not on production, and it reads as `Viewer`. That read access is what the actions need after every change: they wait on the task they started, read the deployment's URLs and check for changes that are not rolled out yet.

A redeploy of an existing deployment with `domain-format`, `subdomain` or `base-domain` only asks for `Ops` when a value differs from what is set: changing the host name of an existing deployment is reserved for `Ops`. Passing the same values again is allowed for `Developer CI`.

To deploy to production with `deploy`, use a separate service account and keep its token in a GitHub environment secret of the production environment. A redeploy that only replaces the image works with `Ops CI`; creating a deployment on production, or changing anything besides the image, needs `Ops`. A deployment on production cannot be deleted from a pipeline, because that needs the 2-factor confirmation of a person.

Do not use a token of a human member: it carries every role that person has, `Admin` included. Every token has an expiry date, 30 days by default. A token for a service account can be valid for 365 days at most, a personal token for 90. A 401 from a workflow that used to work usually means the token expired.

An API key from before tokens existed was turned into a token of the service account `project-api`, with the roles `Admin` and `Ops`. It keeps working, but it may do everything in the project; replace it with a service account as above.

### GitHub Tokens

For cleanup operations, different tokens are needed depending on what you want to clean up:

| Operation | Required Token | Permissions |
|-----------|---------------|-------------|
| Delete GitHub deployments | `github-token` | `deployments: write` |
| Delete GitHub environment | `github-admin-token` | Repository admin access |
| Delete container image | `github-token` | `packages: write` |

The `github-admin-token` requires a personal access token (PAT) or GitHub App token with admin permissions on the repository. The default `GITHUB_TOKEN` does not have sufficient permissions to delete environments.

## Complete Workflow Example

Here's a complete example of a PR preview deployment workflow:

```yaml
name: Deploy

on:
  pull_request:
  push:
    branches: [main]

env:
  REGISTRY: ghcr.io
  IMAGE_NAME: ${{ github.repository }}

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: write
    outputs:
      image-tag: ${{ steps.meta.outputs.tags }}
    steps:
      - uses: actions/checkout@v4

      - name: Log in to GHCR
        uses: docker/login-action@v3
        with:
          registry: ${{ env.REGISTRY }}
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}

      - name: Build and push
        uses: docker/build-push-action@v6
        with:
          context: .
          push: true
          tags: ${{ env.REGISTRY }}/${{ env.IMAGE_NAME }}:pr-${{ github.event.number }}

  deploy-preview:
    if: github.event_name == 'pull_request'
    runs-on: ubuntu-latest
    needs: build
    environment:
      name: pr${{ github.event.pull_request.number }}
      url: ${{ steps.deploy.outputs.url }}
    steps:
      - name: Deploy to ZAD
        id: deploy
        uses: RijksICTGilde/zad-actions/deploy@v4
        with:
          api-key: ${{ secrets.ZAD_API_KEY }}
          project-id: my-project
          deployment-name: pr${{ github.event.pull_request.number }}
          component: web
          image: ${{ env.REGISTRY }}/${{ env.IMAGE_NAME }}:pr-${{ github.event.number }}
          clone-from: production

  deploy-production:
    if: github.event_name == 'push' && github.ref == 'refs/heads/main'
    runs-on: ubuntu-latest
    needs: build
    environment:
      name: production
      url: ${{ steps.deploy.outputs.url }}
    steps:
      - name: Deploy to ZAD
        id: deploy
        uses: RijksICTGilde/zad-actions/deploy@v4
        with:
          api-key: ${{ secrets.ZAD_API_KEY }}
          project-id: my-project
          deployment-name: production
          component: web
          image: ${{ env.REGISTRY }}/${{ env.IMAGE_NAME }}:latest
```

The cleanup goes in a workflow of its own:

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
- A cleanup that fails (ZAD unreachable, an expired token) is not retried, and a deploy run still busy when the PR closes can create the deployment again after it was removed. Run [scheduled-cleanup](./scheduled-cleanup) with `source: zad` as a safety net; it finds and removes what is left behind.

> [!WARNING]
> Never check out or run the PR's code in this workflow. It runs with secrets and a write token, also for PRs from outside. No `actions/checkout` of `github.event.pull_request.head.sha` or `head.ref`, no build, no scripts from the PR. The cleanup action needs no checkout at all.

## ZAD Operations Manager API

These actions use [zad-cli](https://github.com/RijksICTGilde/zad-cli) to interact with the ZAD Operations Manager API. The CLI handles retries, task polling, and error reporting.

- **API Docs**: `https://operations-manager.rig.prd1.gn2.quattro.rijksapps.nl/docs`

### Other clusters

The actions use the production cluster by default. To use another ZAD cluster, such as staging at `https://zad.staging.rijksapp.dev`, set `api-base-url` to that cluster's API (its host followed by `/api`):

```yaml
- uses: RijksICTGilde/zad-actions/deploy@v4
  with:
    api-key: ${{ secrets.ZAD_STAGING_API_KEY }}
    project-id: my-project
    deployment-name: pr-${{ github.event.pull_request.number }}
    component: web
    image: ghcr.io/org/app:pr-${{ github.event.pull_request.number }}
    api-base-url: https://zad.staging.rijksapp.dev/api
```

Set the same `api-base-url` on `cleanup` and `scheduled-cleanup`, or they look for the deployment on production. Projects, and with them their members and tokens, exist per cluster: make the token in the Operations Manager of the cluster you deploy to.

### URL Pattern

Deployed applications are accessible at:
```
https://{component}-{deployment}-{project}.rig.prd1.gn2.quattro.rijksapps.nl
```

## Claude Code Plugin

This repository is also available as a [Claude Code](https://docs.anthropic.com/en/docs/claude-code) plugin via the [overheid-plugins marketplace](https://github.com/MinBZK/overheid-claude-plugins). It provides 3 skills to assist with development:

| Skill | Description |
|-------|-------------|
| `/zad-actions:lint` | Run pre-commit linting |
| `/zad-actions:release` | Create a new release with changelog extraction |
| `/zad-actions:validate-action` | Validate action.yml files for correctness |

### Install

```bash
claude plugin marketplace add MinBZK/overheid-claude-plugins
claude plugin install zad-actions@overheid-plugins
```

## Contributing

Contributions are welcome! Please open an issue or pull request.

## License

EUPL-1.2 - see [LICENSE](./LICENSE) for details.
