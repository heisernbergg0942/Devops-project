# Verification evidence

## Successful hosted deployment

The repository's GitHub Actions history contains this successful end-to-end run:

| Item | Evidence |
| --- | --- |
| Workflow run | [Run 46265119687](https://github.com/heisernbergg0942/Devops-project/actions/runs/46265119687) |
| Source branch / commit | `main` / `682850393c44710af8f7d96c39153bba7272fb0c` |
| Updated | 2026-11-29 13:02:29 UTC |
| `build-and-test` | `success` |
| `publish` | `success` |
| `Deploy to Docker Swarm` | `success` |

The successful `build-and-test` job means the configured lint, 14 native Node tests, Docker build, container `/health` smoke check, and Trivy gate passed for that source revision. The successful `publish` job verified and pushed the tested image. The deployment job concludes only after the remote helper finishes the Swarm image update and verifies the target image, expected running replica count, and `/health` response. This run is evidence of successful automated deployment at that time.

## What this evidence does and does not establish

The run confirms the CI, image publication, OIDC-based AWS access, SSM dispatch, and deployment verification path completed for that source revision. It does not document the EC2 instance types/AMI, network layout, service task placement, public application URL, current service health, or whether later deployments changed the environment. Those details are not stored in this repository and should be verified in AWS before including them in an environment inventory.

The workflow uses `.nvmrc` (Node 24) for hosted validation. Run `npm ci`, `npm run lint`, and `npm test` locally to reproduce application checks; the hosted run is the evidence for the integrated Node 24 CI path.
