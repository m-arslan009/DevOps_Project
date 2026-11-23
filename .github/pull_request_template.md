## What changed

## How to test

- [ ] `./scripts/build-and-test.sh` passes locally, or the CI jobs below are green
- [ ] No secrets, passwords, or cloud keys are in the diff

## Pipeline

Stages 2 through 10 must pass before this can merge. A high or critical finding from Gitleaks, SonarCloud, Snyk, or Trivy is a failed pull request.
