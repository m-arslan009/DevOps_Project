# Security policy

Taskboard requires nine CI checks for a pull request. Repository administrators enforce them through the `main` ruleset described in [GitHub, SonarCloud, and Snyk](docs/GITHUB-AND-SCANNERS.md).

## Reporting a problem

Tell the group maintainers. Do not open a public issue that includes a live password, token, or cloud key. If a secret was pushed, revoke it first, then remove it from history with the help of everyone who has a clone.

## What the pipeline blocks

| Stage | Tool | Fails when |
| --- | --- | --- |
| Secret scanning | Gitleaks, full git history | Any secret finding |
| Static analysis | SonarCloud | The quality gate fails |
| Dependency scanning | Snyk, plus Dependabot updates | High or critical vulnerability in either npm dependency tree, including development dependencies |
| Image scanning | Trivy | High or critical vulnerability in either image |

ESLint, Prettier, Hadolint, and Jest are required quality stages. They are not a substitute for the security stages.

CI grants read-only repository access to jobs that check out code. SonarCloud and Snyk credentials are scoped to their own steps. The authenticated stages require trusted repository branches. Fork pull requests run without secrets and fail at **7 Static analysis** if the preceding stages pass. A maintainer can review the proposed changes before bringing them onto a branch in the shared repository.

CI uploads only the Jest LCOV report and the two application image archives with their checksums. Trivy verifies the checksums and scans the archives without loading or running the application images. The build artifact can contain images from an unsuccessful CI run. A future release workflow must require a successful CI run for the exact protected-`main` commit before using its image artifact.

## Secrets

- Production database credentials live in AWS Secrets Manager (`taskboard/db`).
- The image tag the fleet should run lives in SSM Parameter Store under `/taskboard/`.
- GitHub Actions assumes `taskboard-github-deploy` with OIDC. There is no long-lived AWS access key in the repository or in GitHub Secrets.
- `.env` is gitignored and is only for the local Postgres password. `.env.example` has an empty password on purpose.
- The RDS CA bundle in `backend/certs/` is Amazon's public certificate bundle, not a private key.

## IAM

Three roles, each with a different job:

- `taskboard-github-ci` can read the two ECR repositories. It cannot push images or change the Auto Scaling group.
- `taskboard-github-deploy` can push those images, write the `/taskboard/*` parameters, and start an instance refresh. Its trust policy allows only `refs/heads/main` on this repository.
- `taskboard-ec2` can pull those images, read the image-tag parameters, and read the database secret. Session Manager and the CloudWatch agent use AWS managed policies on this role. The instance security group has no SSH port.

## Network

Instances accept application traffic only from the load balancer security group, on ports 8080 and 3000. The database accepts PostgreSQL only from the instance security group. The database is not publicly accessible. See the README network table.

## Application controls

- Task titles are trimmed, length-checked, and sent to Postgres as parameters.
- Request bodies are limited to 16 KB of JSON.
- Helmet sets the API response headers.
- The backend container runs as the `node` user. The frontend container runs as the `nginx` user.
- RDS connections set `rejectUnauthorized` and use the global RDS CA bundle.

## Accepted items

None yet. If a scanner reports a finding that is not a real vulnerability, add a row here before changing any config:

| Date | Tool | Finding id | Why it is not a vulnerability | What we changed |
| --- | --- | --- | --- | --- |
| | | | | |

Do not add a row in order to hide a real high or critical issue. Fix the dependency, the base image, or the code instead.
