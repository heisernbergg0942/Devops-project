# CI/CD pipeline

The executable source of truth is `.github/workflows/ci.yml`. The workflow has three dependent jobs: `build-and-test`, `publish`, and `deploy`.

## Events and release eligibility

| Event/ref | Validation | Publish | Deploy |
| --- | --- | --- | --- |
| Push to `main` | Yes | Yes after all checks pass | Only if the run is still the current `main` commit |
| Push to `develop`, `feature/**`, `fix/**`, `release/**`, `hotfix/**` | Yes | No | No |
| Pull request targeting `main` or `develop` | Yes | No | No |
| Push matching `v*.*.*` | Yes, including tag/package/ancestry policy | Only if stable SemVer matches `package.json` and commit is on `origin/main` | Yes after publication succeeds |
| Push to `final` | No branch-triggered run | No | No |

The tag trigger pattern is only an initial match. `scripts/ci/release-policy.js` rejects malformed, pre-release, or package-version-mismatched tags and verifies the tag commit is reachable from `origin/main`. It also checks the checkout SHA against the triggering SHA.

## Flow

```mermaid
flowchart TD
    Start[Branch push, PR, or version-tag push] --> Checkout[Checkout full history, no persisted credentials]
    Checkout --> Install[npm ci]
    Install --> Lint[ESLint]
    Lint --> Tests[Node native tests]
    Tests --> Policy[Release eligibility helper]
    Policy --> Build[Build Docker image once with --pull]
    Build --> Container[Run container on dynamically assigned loopback port]
    Container --> Smoke[Retry /health smoke test]
    Smoke --> Trivy[Trivy scan same local image]
    Trivy --> Cleanup[Always collect diagnostics and clean container]
    Cleanup --> Passed{All required steps pass?}
    Passed -->|No| Block[No image export or publication]
    Passed -->|Yes; eligible push| Export[Save image + SHA-256; record Docker image ID]
    Export --> Pub[Publisher verifies checksum and image ID]
    Pub --> GHCR[Push commit SHA and optional version tag]
    GHCR --> Latest{Current main commit?}
    Latest -->|Yes, main only| Promote[Push latest]
    Latest -->|No| Resolve[Resolve GHCR digest]
    Promote --> Resolve
    Resolve --> Deployable{Release tag or current main?}
    Deployable -->|No| Done[No deployment]
    Deployable -->|Yes| OIDC[Assume AWS role with GitHub OIDC]
    OIDC --> SSM[Send deployment through SSM]
    SSM --> Swarm[Update existing service and verify]
```

## Validation job

1. Checks out the triggering source with full history (needed for release ancestry checks) and does not persist the checkout token.
2. Uses `.nvmrc` (Node 24) and `npm ci --no-audit --no-fund`.
3. Runs `npm run lint`, `npm test`, and the release eligibility script.
4. Builds `devops-demo:ci` once using `docker build --pull`. The image ID is saved as a job output.
5. Starts that image with a dynamically allocated loopback host port and runs `npm run test:smoke` against `/health`.
6. Runs Trivy `v0.76.2` against the local Docker image using `trivy.yaml`. HIGH/CRITICAL findings (fixed or unfixed), scanner errors, and timeouts fail the job.
7. Always gathers container diagnostics, removes the test container, and uploads diagnostic output for seven days. If all required checks pass and the ref is eligible, saves the already-tested image, its SHA-256 checksum, and an artifact for one day.

## Publication job

The `publish` job depends on a successful validation job and runs only on eligible `main` or version-tag pushes. It has `packages: write`; the validation job does not. It downloads the attempt-specific artifact, checks its SHA-256, loads the image, and compares the loaded Docker image ID with the recorded build output. It then logs in to `ghcr.io` using the repository's `GITHUB_TOKEN` and pushes the full commit SHA tag plus an optional validated version tag.

For a `main` push, `scripts/ci/check-latest.js` queries GitHub's API for the current `main` SHA. Only an exact SHA match may move `latest`; an API error fails closed. Version tags never move `latest`. The publisher resolves the registry digest from the published commit tag and passes that immutable reference to the next job.

All publication jobs share a non-cancelling concurrency group. GitHub does not guarantee FIFO execution, so the explicit current-main check prevents an older queued run from promoting stale content to `latest` or deploying it. A stale main run may publish its own SHA tag but cannot deploy.

## Deployment job

Deployment requires a successful publish and a deployable ref. It has `id-token: write` for GitHub OIDC and no long-lived AWS access key. It configures the AWS role from the repository secret, then runs `scripts/cd/deploy.sh`. That helper sends `scripts/cd/remote-deploy.sh` to the configured manager via SSM. The remote helper obtains the registry pull token from SSM Parameter Store when configured, pulls the digest, updates the existing service, and verifies the result. The job has its own non-cancelling concurrency group so a new deployment does not interrupt an in-flight rollout.

The update is one task at a time, `start-first`, with a 10-second delay, rollback on failure, and a 30-second monitor period. The script then confirms the configured image, desired replica count, running replicas, and a healthy `/health` response. It does not create a service or alter its desired replica count.

## Image tags

Registry: `ghcr.io/heisernbergg0942/devops-project`.

| Eligible push | Tags | Deployment image |
| --- | --- | --- |
| Current `main` | Full 40-character commit SHA and `latest` | Published digest |
| Stale `main` | Full commit SHA | None |
| Valid stable version tag | Full commit SHA and matching version tag (for example `v1.0.1`) | Published digest |
| Pull request / other branch | None | None |

The image build uses the moving `node:24-alpine` base tag with `--pull`, so image bytes may differ on a rerun. The digest is the immutable deployment identifier for the image published by that particular run; do not treat `latest` or a source-SHA tag as immutable binary content.

## Permissions and controls

- Workflow default: `contents: read`.
- Publication job: adds `packages: write`.
- Deployment job: adds `id-token: write`.
- GitHub Action references in the workflow are pinned to full commit SHAs.
- Bash steps use `-euo pipefail`; checkout credentials are not persisted.
- Validation, publish, and deployment jobs have bounded timeouts; separate non-cancelling concurrency groups protect release operations.
- Artifact checksum and Docker image-ID checks bind publication to the validated image within the run.
- `final` is documentation-only and is deliberately not listed as a CI push trigger.

## What this pipeline does not prove by itself

Successful local checks do not verify GitHub package permissions, repository secrets/variables, OIDC trust in the live AWS account, SSM agent connectivity, GHCR token validity, Swarm service readiness, or external application reachability. See [AWS setup and verification](deployment.md).
