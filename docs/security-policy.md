# Security controls

Security controls are implemented in `.github/workflows/ci.yml`, `trivy.yaml`, `infra/cloudformation/deployment-access.yml`, and the deployment helpers. This guide explains the controls and their limits.

## Image vulnerability scanning

CI scans the same local Docker image that passed the container smoke test. Trivy is pinned to `v0.76.2`, scans the Docker image source, and reads thresholds from `trivy.yaml`.

| Finding or condition | Pipeline result |
| --- | --- |
| HIGH or CRITICAL vulnerability, fixed or unfixed | Fail validation; do not export or publish the image. |
| LOW, MEDIUM, or UNKNOWN finding | Not blocking under the current policy. |
| Scanner, database, or scan error / timeout | Fail closed; do not publish. |

The gate is vulnerability scanning, not secret detection, static analysis, or an AWS infrastructure audit. A clean scan describes the database and image at scan time, not a guarantee of safety. Review the Trivy report, update the base image or locked dependency in a reviewed change, and run the complete pipeline. Do not silently ignore scanner errors or add blanket vulnerability exceptions.

## GitHub Actions permissions and image identity

- The workflow defaults to `contents: read`; only `publish` adds `packages: write`, and only `deploy` adds `id-token: write`.
- Actions are pinned to full commit SHAs. Checkout does not persist its token.
- The image is built once for the validation job. Before publication, the next job checks the artifact SHA-256 and compares the loaded image ID with the build job output.
- GHCR receives the tested image. Deployment consumes its registry digest, not the mutable `latest` tag.
- Publication and deployment are serialized in separate non-cancelling concurrency groups.

## AWS credentials and registry token

- GitHub Actions exchanges its OIDC token for temporary credentials in the narrowly trusted deployment IAM role; no long-lived AWS access key is required in GitHub secrets.
- The deployment role sends `AWS-RunShellScript` only to the configured manager instance. SSM is used instead of SSH; no SSH ingress is required for the workflow.
- The EC2 instance profile provides SSM managed-instance access and permission to read the configured GHCR token parameter. The token is a read-only GHCR credential stored as SSM `SecureString` and is not passed as part of the SSM command payload.
- Keep the manager/worker roles, GHCR package permissions, security groups, and OIDC trust conditions aligned with [the AWS deployment guide](deployment.md). Never commit real tokens, account credentials, or private instance details.

## Network exposure

Do not expose Swarm control-plane or overlay-network ports to the public internet. Restrict manager/worker cluster ports to the Swarm node security group. Restrict application port 3000 to the required load balancer or approved clients. Use SSM for administrative access instead of public SSH. Actual AWS security-group IDs and rules are external account configuration and are not represented in this repository.

## Updating dependencies and actions

Use `npm ci` to install the exact development dependencies in `package-lock.json`. Update package manifests and lockfile together. When changing an action pin or Trivy version, confirm the upstream release and immutable commit, inspect the change, and rerun validation; do not guess commit SHAs.
