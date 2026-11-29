# Continuous deployment to AWS Docker Swarm

This guide documents the deployment path implemented in `.github/workflows/ci.yml`, `infra/cloudformation/deployment-access.yml`, and `scripts/cd/`. The template creates IAM/OIDC access resources only; it does **not** create or configure EC2 instances, the Docker Swarm cluster, the application service, networking, or load balancing.

The deployment job runs only after the existing `publish` job has successfully
pushed the tested image to GHCR. It does not rebuild, retag, or rescan the image.
Instead, it deploys the **published image digest** to the existing `devops-app`
service on the Swarm manager.

## Security model

- GitHub Actions authenticates to AWS with **GitHub OIDC**. No long-lived AWS
  access keys are stored in the repository.
- The deployment role can call `ssm:SendCommand` only for `AWS-RunShellScript`
  on the manager instance. The workflow cannot use it against other instances.
- The manager is reached through **AWS Systems Manager Run Command**, not SSH.
  No inbound SSH rule is required.
- Docker Swarm management and overlay ports are not exposed to the internet.
  They remain restricted to the Swarm node security group.
- The GHCR read token is stored as an **SSM SecureString**, not in the workflow,
  Git history, or the SSM command text. The manager reads it with its EC2 IAM
  role at deployment time.
- The deployment job is serialized with a non-cancelling concurrency group, so
  two runs cannot roll the service at the same time.
- A stale `main` run may still publish its own commit-SHA tag, but it does **not**
  deploy. Only the current `main` or a validated release tag is deployable.

### OIDC and IAM roles in the CloudFormation template

`infra/cloudformation/deployment-access.yml` defines two distinct roles and, optionally, the GitHub OIDC provider:

- **GitHub OIDC provider:** issuer `https://token.actions.githubusercontent.com`, audience/client ID `sts.amazonaws.com`. Set `CreateOIDCProvider=false` and provide `ExistingOIDCProviderArn` if the account already has this provider.
- **Deployment role (`devops-project-github-deploy` by default):** trust requires audience `sts.amazonaws.com` and a subject for this repository's `refs/heads/main` or `refs/tags/v*`. The tag trust pattern is broader than SemVer; release-policy validation in the workflow independently requires a matching stable version tag on `main` history. The role may send the AWS-managed `AWS-RunShellScript` document only to the configured manager instance. It can read SSM command results and instance information using read actions scoped to `*` in the template.
- **EC2 instance role/profile (`devops-project-swarm-node` by default):** includes `AmazonSSMManagedInstanceCore`, permission to read only the configured GHCR token parameter, and `kms:Decrypt` constrained to requests via the regional SSM service. The profile must be attached to the manager and any worker that needs managed-instance access. The manager needs the AWS CLI to fetch the token; the worker needs Docker and SSM Agent.

The template's defaults include the repository `heisernbergg0942/Devops-project`, parameter `/devops-project/ghcr/read-token`, and role/profile names above. Review and override the parameters for the actual AWS account. No AWS account ID, region, instance ID, or role ARN is embedded as a verified deployed value in this guide.

## Deployment flow

```mermaid
flowchart TD
    A[main push or v*.*.* tag] --> B[Existing CI: lint, test, build, smoke, Trivy]
    B --> C[Publish exact tested image to GHCR]
    C --> D[Resolve image digest]
    D --> E{Release tag or current main?}
    E -->|No| F[Skip deployment]
    E -->|Yes| G[GitHub OIDC assumes AWS deploy role]
    G --> H[SSM Run Command on Swarm manager]
    H --> I[Read GHCR token from SSM SecureString]
    I --> J[Pull immutable digest]
    J --> K[docker service update: start-first rolling update]
    K --> L[Verify image, 2/2 replicas, and /health]
```

## GitHub repository configuration

Create these repository secrets:

| Secret | Purpose |
| --- | --- |
| `AWS_DEPLOY_ROLE_ARN` | ARN of the IAM role created by the CloudFormation template. |
| `SWARM_MANAGER_INSTANCE_ID` | EC2 instance ID of the Swarm manager. |

Optional repository variables (defaults are shown):

| Variable | Default | Purpose |
| --- | --- | --- |
| `AWS_REGION` | `us-east-1` | Region containing the manager and IAM resources. |
| `SWARM_SERVICE_NAME` | `devops-app` | Existing Swarm service to update. |
| `SWARM_HEALTH_PORT` | `3000` | Published application port. |
| `SWARM_REPLICAS` | `2` | Required running replica count. |
| `GHCR_USERNAME` | Repository owner | GHCR account for the read token. |
| `GHCR_TOKEN_PARAMETER` | `/devops-project/ghcr/read-token` | SSM SecureString parameter name. Set to `-` only if the package is public or the manager already has a valid Docker login that you maintain manually. |

No AWS access key, SSH private key, password, or GHCR token is stored in GitHub
Secrets for this workflow. The two repository secrets hold only the role ARN and
manager instance ID. The AWS role is assumed through OIDC, and the GHCR token
stays in SSM.

For a manual approval gate, create a `production` environment in the repository
and add `environment: production` to the `deploy` job. The current OIDC trust
policy is scoped to the repository's `main` and `v*` tag refs, so the
environment does not have to change the trust policy unless you also want to
restrict it to the environment subject.

## One-time AWS setup

The repository does not assume the EC2 instances already have an IAM role, SSM
agent, or deployment access. Perform the following once.

### 1. Create the deployment access stack

The template creates:

- The GitHub OIDC provider (or reuses an existing one).
- A GitHub Actions deployment role restricted to this repository's `main` and
  `v*` tag refs. The workflow separately validates release tags as stable SemVer.
- An EC2 role and instance profile with `AmazonSSMManagedInstanceCore` and read
  access to the GHCR token parameter.
- Outputs with the commands needed to attach the instance profile.

```bash
aws sts get-caller-identity

aws cloudformation deploy \
  --region us-east-1 \
  --template-file infra/cloudformation/deployment-access.yml \
  --stack-name devops-project-deployment-access \
  --capabilities CAPABILITY_NAMED_IAM \
  --parameter-overrides \
    ManagerInstanceId=i-0123456789abcdef0 \
    WorkerInstanceId=i-0fedcba9876543210
```

If the account already has the GitHub OIDC provider, set
`CreateOIDCProvider=false ExistingOIDCProviderArn=arn:aws:iam::<account-id>:oidc-provider/token.actions.githubusercontent.com`.
Include both as additional values in the `--parameter-overrides` list. Replace the sample region and instance IDs with the values for the target account; these examples do not identify the practicum's actual AWS resources.

Read the stack outputs:

```bash
aws cloudformation describe-stacks \
  --stack-name devops-project-deployment-access \
  --query 'Stacks[0].Outputs'
```

Set the `DeployRoleArn` output as the `AWS_DEPLOY_ROLE_ARN` GitHub secret.

### 2. Attach the instance profile to both nodes

Use the `ManagerInstanceProfileCommand` and `WorkerInstanceProfileCommand`
outputs. For example:

```bash
aws ec2 associate-iam-instance-profile \
  --region us-east-1 \
  --instance-id i-0123456789abcdef0 \
  --iam-instance-profile Name=devops-project-swarm-node
```

If an instance already has an instance profile, replace the association instead
of adding a second one:

```bash
aws ec2 describe-iam-instance-profile-associations \
  --filters Name=instance-id,Values=i-0123456789abcdef0

aws ec2 replace-iam-instance-profile-association \
  --association-id iip-assoc-0123456789abcdef0 \
  --iam-instance-profile Name=devops-project-swarm-node
```

The instance profile change can take a few minutes to appear. Restart the SSM
agent if the node does not become managed after that.

### 3. Verify SSM and install the required tools

Both nodes need the SSM agent. The manager also needs the AWS CLI v2 to read the
SecureString when `GHCR_TOKEN_PARAMETER` is configured, and `curl` for the health
check. The worker needs Docker and the SSM agent; the manager passes registry
authentication to workers with `--with-registry-auth`.

Check that both instances are managed:

```bash
aws ssm describe-instance-information \
  --query 'InstanceInformationList[].[InstanceId,PingStatus,PlatformName]' \
  --output table
```

If the SSM agent is missing on Ubuntu, install it and enable the service:

```bash
sudo snap install amazon-ssm-agent --classic
sudo systemctl enable --now snap.amazon-ssm-agent.amazon-ssm-agent.service
```

Install AWS CLI v2 on the manager using the official AWS installer, or use your
organisation's package source. Verify it with `aws --version`. Verify `curl`
with `curl --version`.

### 4. Store the GHCR read token in SSM

Create a token with the smallest possible scope: classic PAT `read:packages`, or
a fine-grained token with package read access. Do not use a token with repository
write access.

```bash
read -rsp 'GHCR read token: ' GHCR_READ_TOKEN; echo
aws ssm put-parameter \
  --name /devops-project/ghcr/read-token \
  --type SecureString \
  --value "$GHCR_READ_TOKEN" \
  --overwrite
unset GHCR_READ_TOKEN
```

The manager's instance role can read only this parameter and decrypt it through
SSM. Rotate the token by repeating the `put-parameter` command; no workflow
change is needed. The manager keeps the read-only GHCR login in its root Docker
config so later task restarts can pull the image. Do not reuse a token with
package write or repository write access.

### 5. Security group rules

Do not expose SSH or Docker Swarm ports publicly. Recommended inbound rules:

| Port | Source | Purpose |
| --- | --- | --- |
| none for `22/tcp` from `0.0.0.0/0` | Use SSM Session Manager instead | Administrative access |
| `2377/tcp` | Swarm node security group | Swarm manager control plane |
| `7946/tcp` and `7946/udp` | Swarm node security group | Node gossip |
| `4789/udp` | Swarm node security group | Overlay network |
| `3000/tcp` | Load balancer or approved clients only | Application traffic |

SSM requires outbound HTTPS to the SSM, SSM Messages, and EC2 Messages
endpoints, or VPC endpoints for those services. It does not require inbound
ports. Use SSM Session Manager for administrative shell access:

```bash
aws ssm start-session --target i-0123456789abcdef0
```

## What the deployment job does

1. The `publish` job pushes the commit-SHA and optional version tag, then reads
   the registry digest from Docker's `RepoDigests`.
2. The `deploy` job runs only when the publish job succeeded and the ref is a
   release tag or the current `main`.
3. `scripts/cd/deploy.sh` checks that the manager is online in SSM, packages
   `scripts/cd/remote-deploy.sh`, and sends it with `AWS-RunShellScript`.
4. On the manager, the script refreshes the GHCR login from SSM, pulls the exact
   digest, and runs `docker service update` with:
   - one task at a time,
   - `start-first` ordering,
   - automatic rollback on update failure,
   - registry auth forwarded to workers.
5. The script verifies the service image, desired replica count, `2/2` running
   replicas, and `GET /health` returning `{"status":"healthy"}`.

The workflow never deploys `latest`; the digest is the deployment reference even
when a version tag was also published.

## Manual verification and rollback

Use SSM Session Manager to inspect the manager without opening SSH:

```bash
docker service ps devops-app --no-trunc
docker service inspect --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' devops-app
docker service inspect --format '{{json .UpdateStatus}}' devops-app
curl -fsS http://127.0.0.1:3000/health
```

Roll back to the previous service specification if needed:

```bash
docker service rollback devops-app
docker service ps devops-app
```

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Manager is not online in SSM | Instance profile attached, SSM agent running, outbound HTTPS or VPC endpoints, correct region and instance ID. |
| `docker pull` is denied | GHCR token scope, `GHCR_USERNAME`, SSM parameter name, and that the manager can read the SecureString. |
| Service update fails or rolls back | `docker service ps devops-app --no-trunc` and `docker service logs devops-app`. Check the image health check and worker connectivity. |
| `/health` fails | Published port `3000`, ingress routing mesh, security group rules between nodes, and task logs. |
| Deployment is skipped | Confirm the run is a current `main` push or a valid `v*.*.*` release tag. Stale `main` runs intentionally do not deploy. |

## Verification status and manual checks

Repository source verifies that the workflow and deployment helpers are present and describes what they attempt. It does not establish that AWS resources were created, GitHub settings were configured, a hosted run passed, or an application is currently serving traffic. The static homepage text “Successful” is not a health or deployment signal.

Before reporting a live deployment as successful, record and verify all of the following:

1. **Workflow evidence:** a successful GitHub Actions run for current `main` or an eligible release tag; confirm the `build-and-test`, `publish`, and `deploy` jobs succeeded.
2. **Image identity:** the digest output from the publisher and the exact digest shown in `docker service inspect` on the manager match.
3. **AWS identity and SSM:** the `AWS_DEPLOY_ROLE_ARN` role can be assumed via OIDC for the expected repository/ref; the manager is `Online` in SSM; the Run Command invocation reports `Success`.
4. **Swarm state:** the intended service exists before deployment, has the expected replica count (default `2`), and its tasks are running on the existing nodes. The deploy helper updates only the image; it does not set replicas or publish ports.
5. **Application health and access:** `/health` returns the expected JSON through the intended client path, and external access/load balancing is separately confirmed if required.
6. **GitHub configuration:** verify repository secrets `AWS_DEPLOY_ROLE_ARN` and `SWARM_MANAGER_INSTANCE_ID`, the optional variables in the table above, package access for `GITHUB_TOKEN`, and any applicable repository protection or approval settings.

### Details that must be supplied or confirmed manually

- AWS account ID, region, existing OIDC-provider status, EC2 manager/worker IDs, and CloudFormation stack status.
- VPC, subnets, security groups, outbound SSM connectivity, SSM agent and installed manager tools.
- Swarm node membership, service creation/configuration, published port, expected replicas, image-pull behavior, and any load balancer/DNS/TLS layer.
- GitHub repository secret/variable values, GHCR package Actions access, rulesets, and whether a production approval gate is desired.
- A real deployment run URL, SSM command ID/result, deployed image digest, and observed health result.

Do not put actual tokens, secret values, AWS credentials, or private infrastructure identifiers in documentation or Git. Replace example instance IDs in commands only in a secure terminal. The example values in this guide are placeholders, not project account details.
