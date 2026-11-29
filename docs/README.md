# Project documentation

Start with the root [README](../README.md) for the project summary and quick start. These guides explain the implementation as it exists in the repository; AWS resources and GitHub settings are external and require manual confirmation.

## Guides

1. [Architecture](architecture.md) — application, CI, registry, AWS identity, SSM, and Swarm boundaries.
2. [Development process](development-process.md) — development milestones, design choices, local workflow, and tests.
3. [CI/CD pipeline](ci-cd.md) — workflow triggers and the validation-to-deployment sequence.
4. [AWS and Docker Swarm deployment](deployment.md) — required configuration, setup procedure, IAM and SSM details, troubleshooting, and deployment verification.
5. [Security policy](security-policy.md) — vulnerability gate and credential safeguards.
6. [Repository hygiene](repository-cleanup.md) — branch conventions and safe repository practices.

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
