# DevOps Practicum

A small Node.js web application packaged with Docker and delivered through a GitHub Actions CI/CD pipeline. On eligible `main` or version-tag pushes, CI validates and scans the built image, publishes that exact tested image to GitHub Container Registry (GHCR), and can deploy its immutable digest to an existing Docker Swarm service on AWS EC2 using GitHub OIDC and AWS Systems Manager (SSM).

> **Deployment status:** The repository contains the automation and its AWS setup template. It does not contain AWS account state or evidence of a successful hosted workflow/production rollout. Confirm the GitHub Actions run and live AWS service before describing a specific deployment as completed; see [verification and unknowns](docs/deployment.md#verification-status-and-manual-checks).

## What the application does

- `GET /` serves a small HTML practicum dashboard and the package version.
- `GET /health` returns `200` and `{"status":"healthy"}`.
- Other paths return JSON `404`; non-GET requests return JSON `405` with `Allow: GET`.
- The service uses Node.js built-in HTTP APIs and has no runtime npm dependencies.

## System overview

```mermaid
flowchart LR
    Dev[Developer / pull request] --> GH[GitHub Actions]
    GH -->|lint, tests, build, smoke, Trivy| Gate{All required checks pass?}
    Gate -->|No| Stop[No publish or deploy]
    Gate -->|Yes, eligible push| Artifact[Verified image artifact]
    Artifact --> Pub[Serialized publish job]
    Pub --> GHCR[(GHCR image + digest)]
    Pub -->|OIDC role + SSM Run Command with digest| Manager[Existing EC2 Swarm manager]
    Manager -->|pull exact digest| GHCR
    Manager -->|start-first rolling update| Swarm[Existing Docker Swarm service]
    Swarm --> Health[Replica and /health verification]
```

This pipeline assumes the AWS instances, Swarm cluster, and target service already exist. The repository does not provision compute, networking, or the Swarm service. See [architecture](docs/architecture.md) and [AWS deployment setup](docs/deployment.md).

## Quick start

Requirements: Node.js 24.x and npm. `.nvmrc` selects Node 24; Docker Engine is needed for the container check.

```bash
nvm install
nvm use
npm ci
npm run lint
npm test
npm start
```

Open `http://localhost:3000/` or check `http://localhost:3000/health`. To build and smoke-test a local container:

```bash
docker build --pull -t devops-demo:local .
docker run -d --name devops-demo-local -p 127.0.0.1:3000:3000 devops-demo:local
APP_URL=http://127.0.0.1:3000 npm run test:smoke
docker inspect --format '{{.State.Health.Status}}' devops-demo-local
docker rm -f devops-demo-local
```

## Documentation

| Guide | Contents |
| --- | --- |
| [Documentation index](docs/README.md) | Guide map and source-of-truth files |
| [Architecture](docs/architecture.md) | Components, boundaries, image lifecycle, and deployment diagram |
| [Development process](docs/development-process.md) | Project history, implementation decisions, local development, and checks |
| [CI/CD pipeline](docs/ci-cd.md) | Workflow triggers, gates, publication safeguards, OIDC handoff, and deployment |
| [AWS / Swarm deployment](docs/deployment.md) | CloudFormation, OIDC, IAM, SSM, GHCR token, instance prerequisites, and manual verification |
| [Security policy](docs/security-policy.md) | Trivy blocking policy, action pins, and credential controls |
| [Repository hygiene](docs/repository-cleanup.md) | Branch conventions and safe repository practices |

## Source layout

```text
.github/workflows/ci.yml       CI, image publication, and deployment orchestration
src/server.js                  HTTP service and dashboard
test/                          Node.js tests
scripts/ci/                    Release eligibility, smoke test, latest promotion guard
scripts/cd/                    SSM dispatch and remote Swarm update
infra/cloudformation/          GitHub OIDC and EC2 IAM access template
docs/                          Project, pipeline, and deployment documentation
Dockerfile                     Production container image definition
trivy.yaml                     Blocking container vulnerability scan configuration
```

## Important scope and verification notes

- The `final` documentation branch is not a workflow branch trigger in `.github/workflows/ci.yml`; CI runs on its listed branches, pull requests targeting `main`/`develop`, and matching version tags.
- The dashboard's “Successful” text is static page content, not a deployment monitor.
- AWS identifiers, account settings, security-group rules, service creation/configuration, GitHub repository secrets/variables, and a hosted successful rollout cannot be verified from source alone. Items needing confirmation are marked in the guides.
