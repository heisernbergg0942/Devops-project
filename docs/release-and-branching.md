# Branching and release operation

The workflow triggers are defined in `.github/workflows/ci.yml`:

- Push validation: `main`, `develop`, `feature/**`, `fix/**`, `release/**`, and `hotfix/**`.
- Pull-request validation: PRs targeting `main` or `develop`.
- Release workflow: tags matching `v*.*.*`.

These are workflow event filters, not proof that branch protection, code-owner review, tag protection, or GitHub environment approvals are enabled. Confirm those settings in repository administration.

## Publication and deployment eligibility

- Only a push to `main` or an eligible stable version tag can publish.
- `scripts/ci/release-policy.js` requires a stable SemVer tag such as `v1.0.1`, an exact match with the `package.json` version, and a tag commit reachable from `origin/main`.
- A current `main` run can publish the commit SHA and `latest`; a stale `main` run may publish its SHA but cannot update `latest` or deploy.
- A valid release tag publishes the commit SHA and version tag; it does not move `latest`.
- Deployment uses the published image digest, and runs only after successful publication for current `main` or a valid release tag.
- The `final` branch is for this documentation deliverable and is not a push trigger in the workflow.

When preparing a release, update `package.json` and `package-lock.json` consistently, use the normal reviewed integration path, and place the tag on a commit already in `main` history. Keep release tags and production workflow changes protected by the GitHub controls appropriate to the project.
