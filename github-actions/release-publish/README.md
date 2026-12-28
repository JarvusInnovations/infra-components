# GitHub Action: release-publish

Creates the tag and GitHub release when a `Release: vX.Y.Z` pull request is merged. The tag comes from the pull request's title and the release notes from its body. A version ending in `-rc.N` is marked as a prerelease.

## Inputs

| Input | Required | Default | Description |
| --- | --- | --- | --- |
| `github-token` | yes | — | Token used to create the release and to start the workflows in `dispatch-workflows`. |
| `dispatch-workflows` | no | `''` (none) | Workflow file names, separated by newlines, spaces or commas, to start at the release tag after the release is created. Skipped when `github-token` is not the built-in token. |

## Outputs

`release-tag`, `release-body` and `release-prerelease`.

## Running what follows a release

A release usually has to start another workflow: publish a package, build an image, deploy a site. Which event starts it depends on the token that creates the release:

| Token given | `on: release` and `on: push: tags` | `dispatch-workflows` |
| --- | --- | --- |
| Personal access token (or any token but the built-in one) | GitHub starts them | Skipped, with a notice in the log |
| Built-in `github.token` | [GitHub does not start them](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow#triggering-a-workflow-from-a-workflow) | The action starts them with `workflow_dispatch`, which GitHub allows |

Only one column applies to a release, so a workflow with both triggers runs once. The action decides by comparing the token it was given with the job's own.

## Without a personal access token

### 1. The release-publish workflow

```yaml
name: 'Release: Publish PR'

on:
  pull_request:
    branches: [ main ]
    types: [ closed ]

permissions:
  contents: write # create the tag and release
  actions: write  # start the workflows below

jobs:
  release-publish:
    runs-on: ubuntu-latest
    steps:
      - uses: JarvusInnovations/infra-components@channels/github-actions/release-publish/latest
        with:
          github-token: ${{ secrets.BOT_GITHUB_TOKEN || github.token }}
          dispatch-workflows: |
            publish.yml
```

**The secret is the switch.** While `BOT_GITHUB_TOKEN` exists, releases work as they do with a personal token, and nothing is dispatched. Once it is gone, the built-in token is used and the action starts the workflows. GitHub returns [an empty string for a secret that is not set](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-secrets), and an empty string counts as false, so `||` moves on to `github.token`.

- **An organization secret counts too.** If the organization shares a `BOT_GITHUB_TOKEN` with the repository, deleting the repository's own secret does not switch it: the organization's is used instead.
- **An expired token does not switch it.** The secret still has a value, so the release fails until the secret is replaced or deleted.

A new repository that never had the secret can pass `${{ github.token }}`. If nothing runs after a release, leave out `dispatch-workflows` and `actions: write`.

### 2. Each workflow that follows a release

Add a `workflow_dispatch` trigger with a `release-tag` input, and read the tag from whichever event started the run:

```yaml
name: Publish

on:
  release:
    types: [ published ]
  workflow_dispatch:
    inputs:
      release-tag:
        description: 'Release tag to publish, e.g. v1.2.3'
        required: true
        type: string

jobs:
  publish:
    runs-on: ubuntu-latest
    env:
      RELEASE_TAG: ${{ inputs.release-tag || github.event.release.tag_name }}
    steps:
      - uses: actions/checkout@v7
        with:
          ref: ${{ inputs.release-tag || github.event.release.tag_name }}
      # ...
```

- **Keep `on: release`.** It starts the workflow while the secret exists, and later for a release that a person creates by hand. It does not cause a second run (see the table above).
- **A workflow that runs `on: push: tags` needs the same trigger.** The built-in token's tag does not start it either. Name it in `dispatch-workflows` and add `workflow_dispatch` beside `push`.
- **The input must be declared.** GitHub rejects a dispatch that sends an input the workflow does not have.

The action runs `gh workflow run <file> --ref <tag> -f release-tag=<tag>`. The tag is the ref, so the workflow file and the code both come from the release, and `github.ref` is `refs/tags/<tag>`, as it is for `release` and tag-push events. GitHub requires the workflow file to exist on the default branch as well.

These differ from a run started by the release:

- `github.event_name` is `workflow_dispatch`. Check every `if:` that tests it.
- `github.event.release` is empty, including the notes and the prerelease flag. Look them up instead (the job needs `contents: read`):

    ```yaml
    - env:
        GH_TOKEN: ${{ github.token }}
        GH_REPO: ${{ github.repository }}
      run: |
        gh release view "$RELEASE_TAG" --json body --jq .body > notes.md
        prerelease=$(gh release view "$RELEASE_TAG" --json isPrerelease --jq .isPrerelease)
    ```

- `github.actor` is `github-actions[bot]`, not the person who merged.

### npm trusted publishing

An npm [trusted publisher](https://docs.npmjs.com/trusted-publishers) is set up with a repository and a workflow file name, not an event. A dispatched run of `publish.yml` is still `publish.yml`, so the setting on npmjs.com stays as it is. Three things to keep:

- Keep the file name. Do not move the publish step into a workflow that `publish.yml` is called from: npm checks the name of the calling workflow.
- Keep `id-token: write` on the publish job.
- If the trusted publisher names an environment, keep the same `environment:` on the publish job. If that environment limits which refs can deploy, it must allow the release tags, as it already does for `on: release`.

### Moving an existing repository

1. Add the `workflow_dispatch` trigger to every workflow that runs `on: release` or on a tag push, as shown above.
2. In the release-publish workflow, add the two permissions, the `||` form of the token, and `dispatch-workflows`.
3. Merge both to the working branch, at any time. Nothing changes while the secret exists.
4. Check what else reads the secret. Another workflow that needs it, for example to read a different private repository, breaks when it goes. In release-prepare, use `github.token` or the same `||` form.
5. Delete the secret. If the organization has one with the same name, remove this repository's access to it as well.
6. Check the next release: the publish workflow has one run, with the event `workflow_dispatch`, at the new tag. Then revoke the token if nothing else uses it.

### When it fails

**A workflow could not be started.** The job fails after the release exists, and its log has the error and the command that starts each workflow by hand:

```bash
gh workflow run publish.yml --ref v1.2.3 -f release-tag=v1.2.3
```

Do not re-run the release job: it stops at creating a release that already exists.

**The release could not be created, with a 403 or 404.** The built-in token cannot create a release on a commit whose files in `.github/workflows/` [were added or changed relative to the default branch](https://docs.github.com/en/rest/releases/releases#create-a-release), and no `permissions:` setting allows it. A Release PR normally brings the release branch level with the working branch, so the two match. They can differ when the release branch has its own workflow changes, or when a workflow change lands on the default branch before the release job runs. In that case, create the release by hand as a person who can change workflows. Workflows that keep `on: release` or `on: push: tags` then start by themselves; start any others with the command above.

### The other two release actions

Neither needs a personal access token.

- **`release-prepare`** needs `contents: read` and `pull-requests: write`, and the repository setting *Allow GitHub Actions to create and approve pull requests*. With the built-in token, the `pull_request` workflows of the Release PR it opens wait for approval: someone with write access selects **Approve workflows to run** on the pull request. With a personal access token they run at once.
- **`release-validate`** only reads tags, so `contents: read` is enough. It is one of the workflows that wait for that approval when the Release PR is opened. A person editing the title starts it as usual.

A person has to merge the Release PR. If a workflow merges it with the built-in token, the `closed` event does not start release-publish.
