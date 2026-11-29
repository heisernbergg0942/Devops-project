# Architecture

## Components and responsibilities

| Component | Responsibility | Why it fits this project |
| --- | --- | --- |
| Node.js 24 and built-in `http` | Serves the dashboard, health endpoint, and JSON errors. | A small demonstration service can stay dependency-free at runtime; there is no framework or external service to operate. |
| Node's built-in `node:test` and `fetch` | Exercises route behavior and CI helper policies. | Tests run with the runtime without adding a separate test framework. |
| Docker | Packages the service as a versioned runtime image. | The same built image can be smoke-tested, scanned, published, and then deployed. |
| GitHub Actions | Runs validation, gated image publication, and deployment jobs. | Workflow permissions and job dependencies make the release path visible and constrained in source control. |
| GHCR | Stores the container image. | The pipeline publishes the image already tested in CI and passes its registry digest to deployment. |
| AWS IAM OIDC federation | Grants eligible GitHub jobs temporary AWS credentials. | Avoids storing long-lived AWS access keys in GitHub repository secrets. |
| AWS Systems Manager Run Command | Delivers the deployment helper to the manager instance. | Allows remote command execution without opening SSH or exposing Docker management ports. |
| EC2 and Docker Swarm | Hosts an existing manager and worker cluster and the `devops-app` service. | The deployment helper performs a rolling image update on the existing service. The cluster and service are prerequisites, not provisioned by this repository. |
| SSM Parameter Store SecureString | Holds a read-only GHCR token for the manager to retrieve. | Separates registry pull credentials from source code, workflow command text, and GitHub secrets. |

These reasons describe the fit of the implemented design; the repository does not record a formal decision log or prove why the original author selected each product.

## Runtime request path

```mermaid
flowchart LR
    Client -->|HTTP GET /| Server[Node.js HTTP server :3000]
    Client -->|HTTP GET /health| Server
    Server -->|HTML dashboard + package version| Client
    Server -->|JSON healthy status| Client
    Server -->|Unknown path: JSON 404| Client
    Server -->|Non-GET: JSON 405 + Allow GET| Client
```

The process binds to `0.0.0.0:3000` in both the development and container runtime. The Docker image has a health check against `127.0.0.1:3000/health`.

## CI/CD and AWS trust boundaries

```mermaid
flowchart TD
    Change[Push, pull request, or release tag] --> CI[GitHub Actions validation job]
    CI -->|lint + unit tests + release policy| Build[Build one Docker image]
    Build --> Smoke[Run container and smoke-test /health]
    Smoke --> Scan[Trivy HIGH/CRITICAL gate]
    Scan -->|failure| NoRelease[No image export/publication]
    Scan -->|eligible successful push| Artifact[Image tar + checksum + expected image ID]
    Artifact --> Publish[Serialized publisher verifies and loads same image]
    Publish --> GHCR[(GHCR SHA/version tags)]
    Publish --> Digest[Resolve published digest]
    Digest --> Eligible{Current main or valid release tag?}
    Eligible -->|No| End[No deployment]
    Eligible -->|Yes| OIDC[GitHub OIDC token]
    OIDC --> Role[AWS deployment IAM role]
    Role --> SSM[SSM Run Command to manager]
    SSM --> Token[Manager instance role reads GHCR SecureString]
    Token --> Pull[Manager pulls exact digest]
    Pull --> Update[Swarm start-first update, one task at a time]
    Update --> Verify[Verify image, replicas, and /health]
```

### Key boundaries

- **Validation to publication:** pull requests and non-release branches may validate, but only a successful `main` or eligible version-tag push can publish. The publication job verifies the artifact checksum and Docker image ID against the build job output.
- **Publication to deployment:** publishing resolves the registry digest after pushing. Deployment receives that digest; it does not rebuild or deploy `latest`.
- **GitHub to AWS:** only the deployment job requests `id-token: write` and assumes the role. The template trusts this repository's `main` and `v*` tag refs, with audience `sts.amazonaws.com`.
- **AWS to EC2:** the deployment role sends the AWS-managed `AWS-RunShellScript` document only to the configured manager instance. The manager's EC2 role is separately used for SSM managed-instance access and retrieving the GHCR token parameter.
- **EC2 to Swarm:** the manager uses Docker Swarm to update a pre-existing service, forwards registry auth to workers, and checks the rollout. The repository does not create the cluster, nodes, service, network, load balancer, or security groups.

## Container design

The root `Dockerfile` uses `node:24-alpine`, copies npm manifests, runs `npm ci --omit=dev`, removes npm/cache, copies only `src/`, switches to UID/GID `1000:1000`, exposes port `3000`, configures an HTTP health check, and starts `node src/server.js`. The OCI source label identifies the repository. This reduces runtime contents and ensures development-only lint dependencies are not installed in the image.

`--pull` in CI refreshes the base image tag. Consequently, different runs of the same source revision are not guaranteed to be byte-identical; within one run, CI transfers and verifies the exact image that passed its gates.

## Explicitly external / not established by this repository

- AWS account, region, VPC/subnets, EC2 instances, Swarm initialization and node membership.
- Existing Swarm service `devops-app`, its published port, desired replica count, and ingress/load-balancing setup.
- GitHub repository secrets/variables, package Actions access, repository rulesets, and any environment approval rule.
- Whether a particular hosted workflow succeeded or the service is currently reachable.

See [deployment setup and manual checks](deployment.md#verification-status-and-manual-checks) before making claims about a live environment.
