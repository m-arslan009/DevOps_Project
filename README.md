# Taskboard

A two-service task list used to practice a DevSecOps pipeline. The app is small on purpose. The pipeline, the containers, and the AWS layout are the project.

- Frontend: nginx serving a static page on port 8080, with `/health`.
- Backend: Node.js API on port 3000, with `/health`, `/ready`, and `/api/tasks`.
- Database: Postgres. Locally it is a container. On AWS it is RDS in the private subnets.

```text
browser ? frontend :8080 ? /api/* ? backend :3000 ? Postgres
```

On AWS the load balancer does that split. `/` goes to the frontend target group and `/api` and `/api/*` go to the backend target group. The diagram is [`docs/architecture.svg`](docs/architecture.svg). The required 12-stage pipeline is [`docs/pipeline.png`](docs/pipeline.png). [Live TaskBoard](http://taskbo-Publi-oYMn3dqomT4r-1297122177.ap-southeast-2.elb.amazonaws.com)

## Run it locally

Install Docker and Node.js 22 or newer.

```powershell
copy .env.example .env
```

Edit `.env` and set `POSTGRES_PASSWORD` to any local password. That file stays on your machine.

```powershell
docker compose up --build -d
```

Open [http://localhost:8080](http://localhost:8080). Add a task, mark it, and delete it.

Stop it with:

```powershell
docker compose down
```

`docker compose down -v` also deletes the local database volume.

To run the same checks the pipeline runs, use Git Bash or WSL:

```bash
./scripts/build-and-test.sh
```

That script creates `.env` if the password is empty, lints, tests, builds, boots the stack, and calls the smoke test. `./scripts/smoke-test.sh http://127.0.0.1:8080` is the check the deploy job runs against the load balancer. `./scripts/backup-db.sh` dumps the local database into `backups/`.

## Pipeline

Stages 1 through 10 run on pushes and pull requests. Stage 1 gates all nine protected main checks. Stages 11 and 12 run after CI succeeds on main.

| Stage | Job | What it does |
| --- | --- | --- |
| 1 | 1 Commit and process validation | Check commit and change set |
| 2 | 2 Secret scanning | Gitleaks over the full history |
| 3 | 3 Linting | ESLint |
| 4 | 4 Format check | Prettier |
| 5 | 5 Dockerfile lint | Hadolint |
| 6 | 6 Unit tests | Jest with a coverage gate |
| 7 | 7 Static analysis | SonarCloud quality gate |
| 8 | 8 Dependency scan | Snyk, high and critical. Dependabot opens updates |
| 9 | 9 Build image | Multi-stage backend image and nginx frontend image |
| 10 | 10 Image scan | Trivy, high and critical |
| 11 | 11 Push image | ECR tags `sha-<commit>` and `v<version>-ci.g<commit>`, via OIDC |
| 12 | 12 Rolling deploy | SSM release digests, Auto Scaling instance refresh, smoke test |

Job 12 restores the last verified release after a rollout failure. GitHub Actions also supports manual rollback to a retained, verified release tag.

Configure scanners with [GitHub and scanners](docs/GITHUB-AND-SCANNERS.md). Follow [Phase 4 runtime and release](docs/AWS-PHASE4.md) for AWS activation, verification, rollback and teardown.

## Branching

`main` is protected. Work is done on `feature/<name>` branches and merged by pull request with one approval from another group member. Required status checks are the nine CI jobs in the table. The deploy jobs are not required checks, because they run after the merge.

Every member commits, opens a pull request, or reviews one. Do not share a GitHub login.

## Network

The Sydney VPC uses `10.0.0.0/16`. Each subnet has a distinct route table or tier-specific association.

| Tier | `ap-southeast-2a` | `ap-southeast-2b` | Routing |
| --- | --- | --- | --- |
| Public ALB | `10.0.1.0/24` | `10.0.2.0/24` | Default route to the internet gateway. A `t4g.micro` NAT instance in A provides private application HTTPS egress. |
| Private app | `10.0.11.0/24` | `10.0.12.0/24` | Default route to the NAT instance and an S3 gateway endpoint route. |
| Isolated database | `10.0.21.0/24` | `10.0.22.0/24` | VPC local routing. The subnet group spans both zones and hosts one encrypted Single-AZ PostgreSQL writer. |

The `taskboard-app` launch template uses Amazon Linux 2023, `t3.micro`, 20 GiB encrypted gp3, required IMDSv2, and no public IPv4 or SSH. The ASG spans both private app subnets, runs at two hosts, allows up to four, and tracks average CPU at 45%. ELB health checks use frontend `/health` and database-backed API `/ready`. The single NAT host and Single-AZ RDS writer are separate availability limits.

| Security group | Inbound | Why |
| --- | --- | --- |
| `taskboard-alb-sg` | TCP 80 from the internet | The public URL |
| `taskboard-app-sg` | TCP 8080 and 3000 from `taskboard-alb-sg` only | Instances take traffic only from the balancer. No SSH |
| `taskboard-rds-sg` | TCP 5432 from `taskboard-app-sg` only | Database is private |

Locally, Compose puts the three containers on one network. The browser talks to the frontend. The frontend resolves `backend` through Docker DNS and proxies `/api/`. The backend resolves `db`. On AWS those containers still share a Compose network on each instance, and the load balancer reaches the published ports. The database host is the RDS endpoint from Secrets Manager, over TLS, with Amazon's public CA bundle in the image.

Services are built separately with `docker build -f backend/Dockerfile backend` and `docker build -f frontend/Dockerfile frontend`. Each has a health check. The backend image is multi-stage, pinned to `node:24.16.0-alpine3.22`, and runs as `node`. The frontend image is pinned to `alpine:3.22.8`, installs the version of nginx pinned in its Dockerfile, and runs as `nginx`.

## IAM and secrets

| Role | Assumes it | Allowed to |
| --- | --- | --- |
| `taskboard-github-publish` | Exact protected `main` OIDC subject | Publish and read metadata in the two immutable ECR repositories |
| `taskboard-github-deploy` | Exact protected `main` OIDC subject | Read image metadata, write the release parameters, and refresh `taskboard-asg` |
| `taskboard-ec2` | EC2 service | Pull the images, read release parameters and the `taskboard/db` secret, connect to SSM, and publish scoped logs and memory metrics |

GitHub uses OIDC. There is no AWS access key in the repo or in Actions secrets. The database password is in Secrets Manager. Scanner rules are in [`SECURITY.md`](SECURITY.md).

## Deploy from scratch and retire after grading

1. Confirm the selected AWS Region in AWS Settings and review the Free plan, credits, and budget. Configure [GitHub and the scanners](docs/GITHUB-AND-SCANNERS.md) and the scoped OIDC roles.
2. Create and verify the [Sydney foundation stack](docs/AWS-PHASE3-FOUNDATION.md) at zero app capacity. Keep `RUNTIME_ENABLED=false` while the first reviewed main run passes CI and publishes both immutable images.
3. Follow the [runtime and first release runbook](docs/AWS-PHASE4.md#first-release-and-activation). Render `infra/render-runtime.mjs`, inspect the `prepared` change set, seed the verified ECR digests, and inspect and apply the `active` change set. Check the ALB, RDS, both target groups and SSM before enabling deployment and running the live smoke test.
4. Verify the `TaskBoard-Phase5` CloudWatch dashboard, both `/taskboard/` application log groups with seven-day retention, and the two alarms on the confirmed `taskboard-phase5-alerts` SNS topic. The fleet uses an SSM State Manager association for the CloudWatch memory agent.

Keep the live runtime until grading is complete. For approved retirement, follow the [teardown runbook](docs/AWS-PHASE4.md#rollouts-and-teardown). Disable deployment, drain the app fleet using reviewed CloudFormation change sets, and decide which RDS snapshots, ECR images, and log groups to retain. If retiring the whole project, remove the retained monitoring resources from Phase 5 and review any retained billable resources after stack deletion.

## Layout

```text
backend/                 API, tests, Dockerfile
frontend/                page, nginx, Dockerfile
scripts/                 smoke test, local build, backup, deploy, rollback
infra/                   user data, production compose, IAM policies
load/scale.js            k6 script for the scale-out demo
.github/workflows/       CI, CD, manual rollback, read-only CI role check
docs/AWS-STEP-BY-STEP.md the AWS guide
```

## Group

| Name | Roll number | Contribution |
| --- | --- | --- |
| Umer Naseer | 23L-3040 | Application, pipeline, containers, and the AWS guide |
| | | |
| | | |

Add a row for each member, and make sure their GitHub account shows up in the commit and review history.
