# Development process

This guide reconstructs the implementation path from tracked files and the visible Git history. Commit messages provide milestones, but do not establish every design discussion, test run, approval, or production event. Treat those as unknown unless independently confirmed.

## Project milestones visible in Git

The current `main` history records the following high-level progression:

1. **Repository setup (2026-10-24):** initial commits and a separate Bash learning branch appear in history. That learning work is not part of the current application source tree.
2. **Application and container (2026-11-24):** commits add the Node.js application and Dockerfile, followed by a Docker build and smoke-test CI job.
3. **Registry publication (2026-11-24):** GHCR integration and OCI source metadata are added; a subsequent fix addresses publishing/package linkage.
4. **Pipeline hardening (2026-11-24):** repository structure, checks, release policy, diagnostics, and image handoff are hardened. Merge commits record the integration of feature/release changes.
5. **Application and release fixes (2026-11-24):** stable release history includes HTTP method handling and a `v1.0.1` hotfix merge.
6. **Deployment and reliability work (2026-11-29):** history records Node-version/CI stabilization, Docker Swarm deployment, replica/update verification fixes, and the dashboard.

This is a summary of recorded history, not proof that every workflow or deployment succeeded. The exact commit log is available with `git log --oneline --decorate`.

## Application contract

`src/server.js` uses Node's built-in HTTP module and reads the version from `package.json`:

| Request | Behavior |
| --- | --- |
| `GET /` | Returns the HTML dashboard, including the package version. |
| `GET /health` | Returns status `200`, JSON content type, and `{"status":"healthy"}`. |
| Other `GET` path | Returns JSON `404`. |
| Any non-GET method | Returns JSON `405`, with `Allow: GET`. |

The dashboard's deployment wording is static HTML; it should not be treated as runtime deployment evidence.

## Local development

Prerequisites: Node.js 24.x (`.nvmrc`), npm, and Docker Engine for container checks. Use a Linux/WSL project directory when working on Windows because the deployment helpers are Bash scripts.

```bash
nvm install
nvm use
npm ci
npm run lint
npm test
npm start
```

`npm ci` uses the committed lockfile. There are no runtime npm dependencies; ESLint and its support packages are development dependencies. Stop the server with Ctrl+C.

### Local image validation

```bash
docker build --pull -t devops-demo:local .
docker run -d --name devops-demo-local -p 127.0.0.1:3000:3000 devops-demo:local
APP_URL=http://127.0.0.1:3000 npm run test:smoke
docker inspect --format '{{.State.Health.Status}}' devops-demo-local
docker logs devops-demo-local
docker rm -f devops-demo-local
```

The smoke test retries `/health` and validates status, content type, and JSON body. The Docker health check has its own interval/start period, so it may initially report `starting`.

To reproduce the configured vulnerability gate with Trivy installed:

```bash
trivy image --config trivy.yaml --image-src docker devops-demo:local
```

## Checks and what they establish

- `npm run lint`: ESLint checks the source, tests, and CI scripts with zero warnings allowed.
- `npm test`: native Node tests cover route response behavior, smoke-check failures, and release/latest policy helper behavior.
- `npm run test:smoke`: checks a running service endpoint; it is used after starting the CI test container.
- `docker build --pull`: builds the runtime image from the checked-out source and current Node Alpine base tag.
- Trivy: blocks configured HIGH and CRITICAL findings, including unfixed ones; scanner errors also fail the workflow.
- Workflow shell syntax, AWS identity assumption, GHCR access, SSM reachability, and a live Swarm rollout require hosted/infrastructure validation; local application tests cannot establish those.

## Change and release workflow as implemented

The repository uses GitFlow-style branch names in its workflow triggers: `main`, `develop`, `feature/**`, `fix/**`, `release/**`, and `hotfix/**`. Pull requests targeting `main` or `develop` run validation. The workflow does not run on `final` by branch-name trigger. Only `main` pushes and validated stable version tags are publication-eligible; release-tag commits must match `package.json` and be reachable from `origin/main`.

For a release, update `package.json` and `package-lock.json` together through a reviewed change, integrate the release commit into `main`, then create a matching stable tag such as `v1.0.1` on a commit reachable from `main`. Tag creation is outside this documentation task. Review [CI/CD](ci-cd.md) and [deployment](deployment.md) for the exact safeguards and external prerequisites.

## Out of scope for local source validation

No cloud resource, IAM role, EC2 instance, Swarm service, GitHub secret, package permission, or hosted deployment is represented as verified just because a corresponding template or workflow exists. Capture the actual GitHub run URL, deployment job result, image digest, SSM command result, and service health when verifying a real deployment.
