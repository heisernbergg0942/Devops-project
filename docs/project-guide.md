# Project setup and operating guide

This guide explains the finished application and the normal path from a local checkout to an automated deployment. It describes the implementation in the repository; AWS resources and GitHub settings are configured outside the source tree.

## 1. Prerequisites

- Git and access to this repository.
- Node.js 24.x and npm (`.nvmrc` selects Node 24).
- Docker Engine for building and running the container.
- For deployment administration: AWS CLI v2, AWS access to the target account, and the permissions needed to manage the documented CloudFormation/IAM/EC2 resources.
- An existing two-node EC2 Docker Swarm environment (one manager and one worker) and an existing service named `devops-app`; the deployment script updates rather than creates these.

The repository does not record instance IDs, AMI, instance types, subnets, or account details. Obtain those from the AWS account owner; do not substitute example IDs as if they were project values.

## 2. Set up and run the application locally

```bash
nvm install
nvm use
npm ci
npm run lint
npm test
npm start
```

The service binds to `0.0.0.0:3000`. Visit `http://localhost:3000/` or run:

```bash
curl -i http://127.0.0.1:3000/
curl -i http://127.0.0.1:3000/health
```

The API is intentionally small:

| Request | Result |
| --- | --- |
| `GET /` | HTML dashboard with the package version. |
| `GET /health` | HTTP 200, JSON `{"status":"healthy"}`. |
| Other GET path | JSON 404. |
| Any non-GET method | JSON 405 and `Allow: GET`. |

`src/server.js` uses Node's built-in HTTP module and `package.json` for the displayed version. This keeps the runtime small and avoids a web-framework dependency for a service with two endpoints. Node's built-in `node:test` and `fetch` cover the application and CI policy helpers without a separate test framework. ESLint is a development dependency only.

## 3. Build and check the production container

```bash
docker build --pull -t devops-demo:local .
docker run -d --name devops-demo-local \
  -p 127.0.0.1:3000:3000 devops-demo:local
APP_URL=http://127.0.0.1:3000 npm run test:smoke
docker inspect --format '{{.State.Health.Status}}' devops-demo-local
docker logs devops-demo-local
docker rm -f devops-demo-local
```

The image uses `node:24-alpine`, installs production-only npm packages, removes npm and its cache, copies only `src/`, runs as UID/GID `1000:1000`, exposes 3000, and defines a Docker health check for `/health`. `.dockerignore` keeps tests and local files out of the build context. `--pull` refreshes the base image; therefore, rebuilding the same source later is not guaranteed to produce identical image bytes.

## 4. Understand the deployment destination

The intended runtime is two EC2 instances in an existing Docker Swarm:

| Node | Swarm responsibility | Deployment requirements |
| --- | --- | --- |
| Manager EC2 | Swarm control plane; receives the deployment through SSM; pulls the image and issues the service update. | Required `ManagerInstanceId`; Docker Engine/CLI, active Swarm manager status, SSM Agent, AWS CLI v2, `curl`, and the `devops-project-swarm-node` instance profile. |
| Worker EC2 | Joins the Swarm and can run service tasks. | `WorkerInstanceId` is optional in the template, but is used for the documented two-instance topology; Docker Engine, SSM Agent, and the same instance profile. |

The project configuration identifies these roles but does not contain the actual instance IDs or describe the selected AMI, instance class, IP addresses, AZs, VPC/subnets, or security group IDs. The worker parameter being optional means the template can also be used in a manager-only setup; it does not prove that an actual worker was attached. Confirm the two instances in EC2 and the `docker node ls` output before recording those account-specific values in a secure project handover.

The manager and worker communicate over private Swarm networking. The manager's profile gives the node managed-instance permissions and access to the GHCR SecureString; GitHub Actions uses a separate OIDC-assumed deployment role. Port 22 is not needed for the pipeline. Recommended node-to-node ports and client ingress rules are in the [AWS deployment guide](deployment.md#5-security-group-rules).

## 5. Configure the AWS access path

The CloudFormation template `infra/cloudformation/deployment-access.yml` creates access resources only; it does not launch or configure the EC2 instances, install Docker, initialize Swarm, or create `devops-app`.

1. Set the AWS profile and region for the real account, then confirm the caller identity:

   ```bash
   export AWS_REGION='<your-aws-region>'
   export MANAGER_INSTANCE_ID='<manager-instance-id>'
   export WORKER_INSTANCE_ID='<worker-instance-id>'
   aws sts get-caller-identity
   ```

   Replace the instance ID placeholders with the real IDs from the target AWS account. Do not commit them if they are treated as private environment details.

2. Deploy the access stack with the real manager and worker IDs (for example, pass `WorkerInstanceId` when the worker exists):

   ```bash
   aws cloudformation deploy \
     --region "$AWS_REGION" \
     --template-file infra/cloudformation/deployment-access.yml \
     --stack-name devops-project-deployment-access \
     --capabilities CAPABILITY_NAMED_IAM \
     --parameter-overrides \
       ManagerInstanceId="$MANAGER_INSTANCE_ID" \
       WorkerInstanceId="$WORKER_INSTANCE_ID"
   ```

   If the account already has the GitHub OIDC provider, also pass `CreateOIDCProvider=false` and `ExistingOIDCProviderArn=<provider-arn>`. The template outputs the deployment role ARN, instance profile name, and profile-association commands.

3. Attach the output instance profile to both nodes. If either EC2 instance already has a profile, inspect and replace its association rather than associating a second one. Wait for both SSM Agents to register.

4. Store a read-only GHCR token in the configured SSM Parameter Store `SecureString`. Do not commit it or put it in GitHub secrets. See the [full token setup](deployment.md#4-store-the-ghcr-read-token-in-ssm).

5. Create the GitHub repository secret `AWS_DEPLOY_ROLE_ARN` from the CloudFormation output and `SWARM_MANAGER_INSTANCE_ID` from the manager's real EC2 ID. Set optional repository variables only when overriding workflow defaults. See [configuration reference](deployment.md#github-repository-configuration).

The reason for this split is that GitHub Actions receives short-lived AWS credentials via OIDC, while the manager uses its EC2 instance profile to access SSM and fetch the registry credential. Neither AWS access keys nor the GHCR read token need to be stored in GitHub.

## 6. Prepare Docker Swarm and the service

Swarm initialization and service creation are external prerequisites, not resources defined by this repository. If starting from uninitialized nodes, perform the approved Docker Engine installation for the selected OS. The standard Swarm bootstrap commands are:

```bash
# On the manager, using its private address:
docker swarm init --advertise-addr "$MANAGER_PRIVATE_IP"
docker swarm join-token worker

# On the worker, use the join command and one-time token returned above:
docker swarm join --token "$WORKER_JOIN_TOKEN" "$MANAGER_PRIVATE_IP:2377"
```

Treat the worker token as a credential. For an existing cluster, do not initialize it again; inspect `docker node ls` instead.

Before enabling automated deployment, verify on the manager:

```bash
docker info --format '{{.Swarm.LocalNodeState}}'
docker node ls
docker service inspect devops-app
docker service ps devops-app
```

The service must already exist, use replicated mode with the expected replica count (default 2), and publish host port 3000 to container port 3000. Its image must be accessible to the Swarm nodes. The expected shape for an operator-created service is:

```bash
# IMAGE_REF must name an image already available in GHCR.
docker service create \
  --name devops-app \
  --replicas 2 \
  --publish published=3000,target=3000 \
  --with-registry-auth \
  "$IMAGE_REF"
```

This is a generic bootstrap example, not a service manifest tracked by the project or proof that these exact options were used in AWS. The deploy helper changes only the image and rolling-update settings; it does not create the service, set replica count, or add port publishing. Placement constraints, overlay network settings, and the initial image source are environment-specific and are not recorded in this repository.

## 7. Trigger and verify automated deployment

Merge/push the reviewed application change to `main`, or create a stable version tag that matches `package.json` and points to `main` history. GitHub Actions validates, builds once, tests and scans the image, publishes the verified image to GHCR, then deploys its digest using OIDC and SSM. Refer to [CI/CD](ci-cd.md) for the complete workflow.

The repository has a successful hosted run for source commit `682850393c44710af8f7d96c39153bba7272fb0c` on **2026-11-29**: [GitHub Actions run 46265119687](https://github.com/heisernbergg0942/Devops-project/actions/runs/46265119687). The `build-and-test`, `publish`, and `Deploy to Docker Swarm` jobs all concluded `success`. The deployment helper only reports success after confirming the requested image, expected number of running replicas, and a healthy `/health` response. This is evidence that the automated deployment completed successfully for that run; it is not proof that the endpoint remains reachable now or a record of the account's private instance metadata.

To independently verify a future deployment:

1. In the Actions run, confirm all three jobs succeeded and retain the run URL.
2. On the manager, inspect the service image and rollout:

   ```bash
   docker service inspect --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' devops-app
   docker service inspect --format '{{json .UpdateStatus}}' devops-app
   docker service ps devops-app --no-trunc
   curl -fsS http://127.0.0.1:3000/health
   ```

3. Compare the service image with the digest emitted by the publish job. Confirm the SSM Run Command status is `Success` and the service has the expected number of running replicas. Test the externally published address separately if there is a load balancer or public ingress.

The current repository and public workflow record do not expose the actual manager/worker instance IDs, EC2 configuration, SSM command ID, published digest in human-readable documentation, public application URL, or current health state. These account-specific details must be collected from AWS/GitHub and should be shared only if safe to disclose.
