---
name: generate-workflow
description: "Genereer een GitHub Actions workflow voor een repo die zad-actions deploy/cleanup gebruikt. Gebruik bij 'workflow genereren', 'setup zad', 'integratie', 'voorbeeld workflow'."
allowed-tools:
  - Read(*)
metadata:
  created-with-ai: "true"
  created-with-model: claude-opus-4-20250514
  created-date: "2025-02-16"
  status: concept
---

# Generate ZAD Workflow

Generate a complete GitHub Actions workflow for a repository that uses zad-actions for deployment.

## Usage

```
/generate-workflow
```

Or with arguments: `/generate-workflow project-id=my-project component=web` or `/generate-workflow project-id=my-project multi-component`

## Steps

1. **Gather project details.** Ask the user for (or accept as arguments):
   - `project-id` (required): ZAD project identifier (e.g., `regel-k4c`)
   - `component` (required unless `multi-component` enabled): Component reference (e.g., `web`, `api`, `editor`)
   - `container-registry` (optional, default: `ghcr.io`): Container registry to use
   - `image-name` (optional, default: `${{ github.repository }}`): Docker image name
   - Features to enable (ask the user):
     - `wait-for-ready` — wait for deployment health check
     - `qr-code` — QR code in PR comment for mobile testing
     - `comment-on-pr` — post deployment URL as PR comment
     - `clone-from` — clone config from existing deployment (e.g., `production`)
     - `path-suffix` — append a path to the deployment URL (e.g., `/docs/`)
     - `production-deploy` — add production deploy job on push to main
     - `multi-component` — deploy multiple components in a single atomic API call (uses `components` JSON input instead of `component`/`image`)

   - `scheduled-cleanup` — add a weekly scheduled cleanup job for stale PR environments

2. **Read current action inputs** from `deploy/action.yml`, `cleanup/action.yml`, and `scheduled-cleanup/action.yml` to ensure generated workflow uses correct input names and defaults.

3. **Generate the workflow file** with the following structure:

```yaml
name: Deploy

on:
  pull_request:
  push:
    branches: [main]  # only if production-deploy enabled

env:
  REGISTRY: ghcr.io
  IMAGE_NAME: ${{ github.repository }}

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: write
    steps:
      - uses: actions/checkout@v6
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
    needs: build
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write  # if comment-on-pr
    environment:
      name: pr-${{ github.event.pull_request.number }}
      url: ${{ steps.deploy.outputs.url }}
    steps:
      - name: Deploy to ZAD
        id: deploy
        uses: RijksICTGilde/zad-actions/deploy@v4
        with:
          api-key: ${{ secrets.ZAD_API_KEY }}
          project-id: <project-id>
          deployment-name: pr-${{ github.event.pull_request.number }}
          component: <component>
          image: ${{ env.REGISTRY }}/${{ env.IMAGE_NAME }}:pr-${{ github.event.number }}
```

   If `multi-component` is enabled, replace the `component`/`image` inputs in the deploy step with `components`:

```yaml
  deploy-preview:
    if: github.event_name == 'pull_request'
    needs: build
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write  # if comment-on-pr
    environment:
      name: pr-${{ github.event.pull_request.number }}
      url: ${{ steps.deploy.outputs.url }}  # first component's URL
    steps:
      - name: Deploy to ZAD
        id: deploy
        uses: RijksICTGilde/zad-actions/deploy@v4
        with:
          api-key: ${{ secrets.ZAD_API_KEY }}
          project-id: <project-id>
          deployment-name: pr-${{ github.event.pull_request.number }}
          components: |
            [
              {"name": "<component-1>", "image": "${{ env.REGISTRY }}/<image-1>:pr-${{ github.event.number }}"},
              {"name": "<component-2>", "image": "${{ env.REGISTRY }}/<image-2>:pr-${{ github.event.number }}"}
            ]
```

   **Generate the cleanup as a separate workflow**, `.github/workflows/cleanup-preview.yml`, on `pull_request_target`, never as a job in the deploy workflow above. GitHub sends no `pull_request` event when a PR with merge conflicts is closed, so a cleanup on `pull_request` misses those PRs:

```yaml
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
      pull-requests: write  # if delete-pr-comment
    steps:
      # pull_request_target runs with secrets: never check out or run the PR's code here.
      - name: Cleanup
        uses: RijksICTGilde/zad-actions/cleanup@v4
        with:
          api-key: ${{ secrets.ZAD_API_KEY }}
          project-id: <project-id>
          deployment-name: pr-${{ github.event.pull_request.number }}
          delete-github-env: 'true'
          delete-github-deployments: 'true'
          delete-container: 'true'
          container-org: ${{ github.repository_owner }}
          container-name: ${{ github.event.repository.name }}
          # Every build of the PR: pr-<n> and any pr-<n>-* tag
          container-tag: 'pr-${{ github.event.pull_request.number }} pr-${{ github.event.pull_request.number }}-*'
          github-admin-token: ${{ secrets.GITHUB_ADMIN_TOKEN }}
          # Bot PRs may have a preview too (a manual run), so clean them up; one without a preview ends as not_found.
          # A run Dependabot starts (it closes its own PR) may get only Dependabot secrets, so skip it; scheduled-cleanup catches what it leaves.
          skip-bot-prs: ${{ github.actor == 'dependabot[bot]' }}
```

   Rules for this workflow:
   - **Never add `actions/checkout`** or any step that runs code from the PR. `pull_request_target` runs with secrets and a write token, also for PRs from a fork. The cleanup action needs no checkout. Keep the comment above the steps in the generated file
   - Keep the `if:` guard: it skips PRs from a fork, which never got a preview because the deploy runs on `pull_request`
   - Keep `skip-bot-prs: ${{ github.actor == 'dependabot[bot]' }}`. On `pull_request_target` a bot PR gets the secrets, so its preview (from a manual run) is cleaned up too, and one without a preview ends as `not_found`, which counts as clean. A run Dependabot starts itself, when it closes its own PR, may get only Dependabot secrets, so that one is skipped; `scheduled-cleanup` catches what it leaves
   - Tell the user that changes to this workflow only take effect after they are merged, since `pull_request_target` runs the file from the base branch
   - Recommend `scheduled-cleanup` with `source: zad` as a safety net: a failed cleanup is not retried, and a deploy still running when the PR closes can create the deployment again

   Always write `container-tag` out, with the comment above it, so whoever reads the workflow sees what gets deleted. `pr-<number> pr-<number>-*` is every build of the PR, which is also what the action does without a tag. Adjust the patterns when the images are tagged differently; `*` is a wildcard and several patterns are separated by whitespace.

   If `multi-component` is enabled, replace `container-org`/`container-name`/`container-tag` with the `containers` JSON input, again with the tags written out:

```yaml
          # Every build of the PR: pr-<n> and any pr-<n>-* tag
          containers: |
            [
              {"org": "${{ github.repository_owner }}", "name": "<image-1>", "tag": "pr-${{ github.event.pull_request.number }} pr-${{ github.event.pull_request.number }}-*"},
              {"org": "${{ github.repository_owner }}", "name": "<image-2>", "tag": "pr-${{ github.event.pull_request.number }} pr-${{ github.event.pull_request.number }}-*"}
            ]
```

   If `scheduled-cleanup` is enabled, add a separate workflow or job:

```yaml
  scheduled-cleanup:
    if: github.event_name == 'schedule'
    runs-on: ubuntu-latest
    permissions:
      deployments: write
      packages: write
      pull-requests: read
    steps:
      - uses: RijksICTGilde/zad-actions/scheduled-cleanup@v4
        with:
          api-key: ${{ secrets.ZAD_API_KEY }}
          project-id: <project-id>
          source: zad
          fail-on-error: true
          delete-container: true
          # Every build of each closed PR; {pr} is the number from the deployment name
          container-tag-patterns: 'pr-{pr} pr-{pr}-*'
          container-org: ${{ github.repository_owner }}
          container-name: ${{ github.event.repository.name }}
          github-admin-token: ${{ secrets.GITHUB_ADMIN_TOKEN }}
```

   - `source: zad` finds the PR deployments in the ZAD project itself. The default, `github-environments`, only finds deployments that still have a GitHub environment
   - Without GitHub environments per PR (no `environment:` on the preview job), leave out `github-admin-token` and set `delete-github-env: false`
   - For more than one image, list the packages in `container-names` (whitespace or newline separated) instead of `container-name`
   - Write `container-tag-patterns` out, with its comment, even though `pr-{pr} pr-{pr}-*` is the default; adjust it when the preview images are tagged differently

   Add `concurrency: { group: scheduled-cleanup, cancel-in-progress: false }` when scheduled-cleanup is included.

4. **Add inline YAML comments** explaining:
   - Why each `permissions:` block is needed
   - What each secret is for
   - What optional features do

5. **List required secrets** the user must configure:
   - `ZAD_API_KEY` (always required): a ZAD API token. In the Operations Manager, on the project's **Team** tab under **Leden en tokens**, an `Admin` adds a service account with the role `Developer CI` and makes a token for it. `Developer CI` changes deployments that are not on production and reads as `Viewer`, which covers what the actions read back afterwards (the task and the URLs). For a production deploy use a separate service account, stored as an environment secret: `Ops CI` when the pipeline only replaces the image of an existing deployment, `Ops` otherwise. Not a token of a human member, which carries every role that person has. Every token expires (30 days by default, 365 at most), so the secret needs replacing before then
   - `GITHUB_ADMIN_TOKEN` (if `delete-github-env` is used) — PAT with repo admin permissions

6. **Output the workflows** as code blocks the user can copy, or write them directly to `.github/workflows/deploy.yml` and `.github/workflows/cleanup-preview.yml` if the user confirms.

## Important notes

- Always use `@v4` for zad-actions references (current major version)
- The `github-token` input defaults to `${{ github.token }}` so it doesn't need to be passed explicitly
- `pull-requests: write` permission is needed for `comment-on-pr` and `delete-pr-comment`
- `packages: write` permission is needed for container deletion, and the repository needs the `Admin` role on the package (package settings, **Manage Actions access**)
- ZAD URL pattern: `https://{component}-{deployment}-{project}.rig.prd1.gn2.quattro.rijksapps.nl`
- Bot PRs (dependabot, renovate, pre-commit-ci, github-actions) are skipped by default. Add `skip-bot-prs: 'false'` to deploy if the user wants bot PR deployments; the cleanup workflow above already cleans up bot PRs
