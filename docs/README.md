# Project documentation

Start with the root [README](../README.md) for the project summary and quick start. The guides explain the implemented system and distinguish checked-in configuration from account-specific AWS/GitHub settings.

## Guides

1. [Architecture](architecture.md) — application, CI, registry, AWS identity, SSM, and Swarm boundaries.
2. [Project setup and operation](project-guide.md) — prerequisites, local development, container validation, AWS/Swarm setup, and deployment.
3. [CI/CD pipeline](ci-cd.md) — workflow triggers and the validation-to-deployment sequence.
4. [AWS and Docker Swarm deployment](deployment.md) — required configuration, setup procedure, IAM and SSM details, troubleshooting, and deployment verification.
5. [Security policy](security-policy.md) — vulnerability gate and credential safeguards.
6. [Branching and releases](release-and-branching.md) — branch triggers and publication rules.
7. [Verification evidence](verification.md) — successful end-to-end GitHub Actions run and its scope.

## Source-of-truth map

| Concern | Repository source |
| --- | --- |
| HTTP behavior and page | `src/server.js` |
| Node/npm version and commands | `.nvmrc`, `package.json`, `package-lock.json` |
| Container contents and health check | `Dockerfile`, `.dockerignore` |
| Pipeline behavior | `.github/workflows/ci.yml` |
| Scan severity and failure behavior | `trivy.yaml` |
| CI policy helpers | `scripts/ci/` |
| SSM and Swarm deployment commands | `scripts/cd/` |
| GitHub OIDC trust and IAM permissions | `infra/cloudformation/deployment-access.yml` |

If prose and executable configuration differ, treat the repository configuration as authoritative and update the documentation after confirming the change.
