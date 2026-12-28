#!/bin/bash

# Start each workflow named in DISPATCH_WORKFLOWS at the release tag.
#
# A release created with a workflow's built-in token does not trigger
# `on: release` or `on: push: tags` workflows. A `workflow_dispatch` event does
# start a run with that token, so the workflows that follow a release are
# started explicitly here.
#
# Environment: DISPATCH_WORKFLOWS, RELEASE_TAG, GH_REPO, GH_TOKEN
#   DISPATCH_RETRY_DELAY  seconds between attempts while the new tag is not
#                         visible to the dispatch API yet (default 5)

max_attempts=4
failed=()

# separators: commas and any whitespace
read -r -d '' -a workflows <<< "${DISPATCH_WORKFLOWS//,/ }" || true

for workflow in "${workflows[@]}"; do
    # accept a full path as well as a file name
    workflow="${workflow##*/}"

    for (( attempt = 1; ; attempt++ )); do
        echo "Starting ${workflow} at ${RELEASE_TAG}..."
        if output="$(gh workflow run "${workflow}" --ref "${RELEASE_TAG}" -f "release-tag=${RELEASE_TAG}" 2>&1)"; then
            echo "${output:-Started ${workflow}}"
            break
        fi
        echo "${output}"

        # Retry only when the API says it cannot see the tag. After any other
        # error a run may exist, and a second one could publish twice.
        if (( attempt < max_attempts )) && [[ "${output}" == *"No ref found"* ]]; then
            sleep "${DISPATCH_RETRY_DELAY:-5}"
            continue
        fi

        failed+=("${workflow}")
        break
    done
done

if (( ${#failed[@]} > 0 )); then
    echo "::error title=Release ${RELEASE_TAG} exists but not every workflow was started::Could not start: ${failed[*]}. The error from GitHub and the commands to start them by hand are in this step's log."
    echo
    echo "The release ${RELEASE_TAG} was created. Do not re-run this job: it would fail because the release exists."
    echo "Check that:"
    echo "  - the job has 'permissions: actions: write' (and 'contents: write')"
    echo "  - the workflow file exists on the default branch and at ${RELEASE_TAG}"
    echo "  - at ${RELEASE_TAG} it has a 'workflow_dispatch' trigger with a 'release-tag' input"
    echo "Then start each one by hand:"
    for workflow in "${failed[@]}"; do
        echo "  gh workflow run ${workflow} --repo ${GH_REPO} --ref ${RELEASE_TAG} -f release-tag=${RELEASE_TAG}"
    done
    exit 1
fi
