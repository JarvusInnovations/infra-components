# infra-components
A collection of reusable infrastructure-as-code components

## Release actions

Three GitHub Actions run releases through a `Release: vX.Y.Z` pull request:

- [`release-prepare`](github-actions/release-prepare/README.md) opens and refreshes the pull request
- [`release-validate`](github-actions/release-validate/action.yml) checks its title
- [`release-publish`](github-actions/release-publish/README.md) creates the tag and release when it is merged, [with or without a personal access token](github-actions/release-publish/README.md#without-a-personal-access-token)
