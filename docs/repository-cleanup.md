# Repository and branch hygiene

## Branch and release conventions

The workflow `.github/workflows/ci.yml` listens for pushes to:

- `main`
- `develop`
- `feature/**`
- `fix/**`
- `release/**`
- `hotfix/**`

It also listens to pull requests targeting `main` or `develop` and tags matching `v*.*.*`. Those are workflow trigger patterns, not proof that GitHub branch protection, PR review rules, tag rulesets, or environment approvals are enabled. The `final` branch is intended for documentation review and is not a configured branch-push trigger.

The workflow only permits publication from `main` and validated release tags; deployment is restricted further to the current `main` or eligible release tags. A stable release tag must exactly match the package version and point to a commit reachable from `origin/main`.

## Safe repository practices

- Fetch before comparing local and remote history. Use fast-forward-only updates where appropriate; do not rewrite shared history to “catch up.”
- Review the full status and diff before staging. Stage only the files intended for a change, especially when documentation and deployment scripts are edited in the same checkout.
- Preserve unique branch work until its owner confirms it is merged or no longer needed. Check ancestry before asking to retire a branch.
- Protect production workflow and deployment changes with review and appropriate GitHub rulesets. Repository settings are external to this checkout and must be verified in GitHub.
- Keep AWS IDs/ARNs, GHCR tokens, passwords, and private environment details out of tracked files. `.gitignore` is not a substitute for secret review.
- Keep package metadata and `package-lock.json` consistent; use `npm ci` to validate lockfile reproducibility.
- Keep the Docker runtime context narrow via `.dockerignore`; do not copy tests, CI helpers, local reports, or credentials into the production image.

## Historical audit note

An older version of this document included a point-in-time audit from a different checkout path and branch snapshot. That snapshot is not current evidence of this repository's present state. Use `git status --short --branch`, `git branch -avv`, and `git log --all --graph --decorate --oneline` to inspect a checkout, and verify GitHub settings and remote branches directly before making operational decisions.
