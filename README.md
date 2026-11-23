# Taskboard

A two-service task list used to practice a DevSecOps pipeline. The app is small on purpose. The pipeline, the containers, and the AWS layout are the project.

- Frontend: nginx serving a static page on port 8080, with `/health`.
- Backend: Node.js API on port 3000, with `/health`, `/ready`, and `/api/tasks`.
- Database: Postgres. Locally it is a container. On AWS it is RDS in the private subnets.

```text
browser ? frontend :8080 ? /api/* ? backend :3000 ? Postgres
```

On AWS the load balancer does that split. `/` goes to the frontend target group and `/api/*` goes to the backend target group. The diagram is [`docs/architecture.svg`](docs/architecture.svg). The required 12-stage pipeline is [`docs/pipeline.png`](docs/pipeline.png).

## Run it locally

Install Docker and Node.js 22 or newer.

```powershell
cd project\taskboard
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

Stages 2ù10 run on every push and every pull request, as separate jobs, and each must pass before `main` can change. Stages 11ù12 run only after CI succeeds on `main`.

| Stage | Job | What it does |
| --- | --- | --- |
| 1 | ù | Feature branch and pull request |
| 2 | 2 Secret scanning | Gitleaks over the full history |
| 3 | 3 Linting | ESLint |
| 4 | 4 Format check | Prettier |
| 5 | 5 Dockerfile lint | Hadolint |
| 6 | 6 Unit tests | Jest with a coverage gate |
| 7 | 7 Static analysis | SonarCloud quality gate |
| 8 | 8 Dependency scan | Snyk, high and critical. Dependabot opens updates |
| 9 | 9 Build image | Multi-stage backend image and nginx frontend image |
| 10 | 10 Image scan | Trivy, high and critical |
| 11 | 11 Push image | ECR tags `sha-<commit>` and `v<version>`, via OIDC |
| 12 | 12 Rolling deploy | SSM tag, Auto Scaling instance refresh, smoke test |

If the smoke test fails, job 12 writes the previous tag back and refreshes again. **Actions ? Rollback** does the same thing for a tag you type in.

Connect GitHub, SonarCloud, and Snyk with [`docs/GITHUB-AND-SCANNERS.md`](docs/GITHUB-AND-SCANNERS.md). Build the AWS account with [`docs/AWS-STEP-BY-STEP.md`](docs/AWS-STEP-BY-STEP.md). That guide is the deploy-from-scratch and the teardown procedure. Do the budget step before you create the NAT gateway.

## Branching

`main` is protected. Work is done on `feature/<name>` branches and merged by pull request with one approval from another group member. Required status checks are the nine CI jobs in the table. The deploy jobs are not required checks, because they run after the merge.

Every member commits, opens a pull request, or reviews one. Do not share a GitHub login.

## Network

| Name | CIDR | Zone | Who lives here |
| --- | --- | --- | --- |
| `taskboard-vpc` | `10.0.0.0/16` | ù | The whole stack |
| `taskboard-public-a` | `10.0.1.0/24` | `us-east-1a` | Load balancer subnet, NAT gateway |
| `taskboard-public-b` | `10.0.2.0/24` | `us-east-1b` | Load balancer subnet |
| `taskboard-private-a` | `10.0.11.0/24` | `us-east-1a` | Instances and RDS |
| `taskboard-private-b` | `10.0.12.0/24` | `us-east-1b` | Instances and RDS |

Public route table sends `0.0.0.0/0` to the internet gateway. Private route table sends `0.0.0.0/0` to one NAT gateway in `us-east-1a`. One NAT keeps the bill down. The private zone that does not host the NAT still has a route, so a failure of zone A would also remove that egress path. The report should say that.

| Security group | Inbound | Why |
| --- | --- | --- |
| `taskboard-alb-sg` | TCP 80 from the internet | The public URL |
| `taskboard-app-sg` | TCP 8080 and 3000 from `taskboard-alb-sg` only | Instances take traffic only from the balancer. No SSH |
| `taskboard-rds-sg` | TCP 5432 from `taskboard-app-sg` only | Database is private |

Locally, Compose puts the three containers on one network. The browser talks to the frontend. The frontend resolves `backend` through Docker DNS and proxies `/api/`. The backend resolves `db`. On AWS those containers still share a Compose network on each instance, and the load balancer reaches the published ports. The database host is the RDS endpoint from Secrets Manager, over TLS, with Amazon's public CA bundle in the image.

Services are built separately: `docker build -f backend/Dockerfile backend` and `docker build -f frontend/Dockerfile frontend`. Each has a health check. The backend image is multi-stage, pinned to `node:24.16.0-alpine3.22`, and runs as `node`. The frontend image is pinned to `alpine:3.22.8` with nginx `1.28.3-r9` and runs as `nginx`.

## IAM and secrets

| Role | Assumes it | Allowed to |
| --- | --- | --- |
| `taskboard-github-ci` | This repo, any ref | Read the two ECR repositories |
| `taskboard-github-deploy` | This repo, `main` only | Push those images, write `/taskboard/*`, refresh `taskboard-asg` |
| `taskboard-ec2` | The instances | Pull those images, read the image tag and `taskboard/db` |

GitHub uses OIDC. There is no AWS access key in the repo or in Actions secrets. The database password is in Secrets Manager. Scanner rules are in [`SECURITY.md`](SECURITY.md).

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
