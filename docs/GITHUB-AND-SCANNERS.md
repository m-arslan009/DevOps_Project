# GitHub, SonarCloud, and Snyk

Do this before the AWS guide. The application, Dockerfiles, scripts, and workflows are already in this folder. Continuous integration stays red until SonarCloud and Snyk are connected, because those stages are required and are not allowed to be skipped.

Use one shared GitHub repository for the group. The examples below use `UmerNaseer1525/taskboard`. Replace that with the account that will own the repo.

## 1. Create the repository

1. Sign in at [https://github.com](https://github.com).
2. Click **New repository**.
3. Name it `taskboard`.
4. Set visibility to **Public**. Branch protection and the instructor's access are simpler on a public repo, and this project has no passwords in it.
5. Do not add a README, .gitignore, or license. This folder already has them.
6. Create the repository.

## 2. Connect this checkout

In PowerShell, from `project\taskboard`:

```powershell
git remote add origin https://github.com/UmerNaseer1525/taskboard.git
git fetch origin
git log --oneline --left-right origin/main...main
```

If Git asks you to sign in, use GitHub's browser login. Do not create a personal access token and paste it into a file.

Use the established shared repository if it exists. A new repository needs an approved initial default branch before a pull request can target it. Coordinate the bootstrap with the repository administrator and confirm that CD is manual-only.

Every group member clones this repository and commits from their own GitHub account. Marks depend on that history. Do not share one login.

## 3. Add the group

1. **Settings ? Collaborators** (or **Collaborators and teams**).
2. Invite every member.
3. They accept the invite, clone the repo, and make at least one branch, one pull request, and one review.

Branch model:

- `main` is the protected branch. Nobody pushes to it directly.
- Work happens on `feature/<short-name>` branches.
- Merge only through a pull request.
- At least one other group member reviews the pull request.

## 4. Connect SonarCloud

1. Open [https://sonarcloud.io](https://sonarcloud.io) and choose **Log in with GitHub**.
2. If this is the first time, create an organization for the GitHub account that owns the repo. The organization key is shown on the organization page. It is often the GitHub username in lowercase.
3. Click **Analyze new project** and select `taskboard`. Import it.
4. Open the project. Copy the project key. It looks like `UmerNaseer1525_taskboard`.
   In the project, open **Administration → Analysis Method** and turn off **Automatic Analysis** to use the CI-supplied coverage report. Confirm the plan supports both branch and pull-request analysis and that the default branch has a baseline before validating PR analysis.
5. In SonarCloud, go to **My Account ? Security** and generate a token. Name it `taskboard-github`. Copy it once. It is a secret.
6. In the GitHub repo, open **Settings ? Secrets and variables ? Actions**.
7. On **Secrets**, add:
   - Name: `SONAR_TOKEN`
   - Value: the token you just copied
8. On **Variables**, add:
   - `SONAR_ORGANIZATION` = the organization key
   - `SONAR_PROJECT_KEY` = the project key

The quality gate stays on the default Sonar way gate. Do not weaken it. The workflow sets `sonar.qualitygate.wait=true`, so a failed gate fails job **7 Static analysis**.

## 5. Connect Snyk

1. Open [https://app.snyk.io](https://app.snyk.io) and sign up with GitHub.
2. Import the `taskboard` project if Snyk offers it. Importing turns on Snyk's own pull-request checks. The pipeline still runs `snyk test` itself.
3. Obtain a Snyk API token or personal access token with access to test projects in the intended Snyk organization. Use a dedicated CI account where available and confirm that its preferred organization and plan support CLI tests.
4. In GitHub **Settings ? Secrets and variables ? Actions ? Secrets**, add:
   - Name: `SNYK_TOKEN`
   - Value: that token

Job **8 Dependency scan** runs `snyk test --file=package-lock.json --dev --severity-threshold=high --ignore-policy` in the repository root and in `backend`. High and critical findings fail the job. Dependabot handles version updates on its separate schedule.

Dependabot is configured in `.github/dependabot.yml` for the two npm projects, Actions, and both Dockerfiles. If Dependabot is enabled, add the same two token names under **Settings → Secrets and variables → Dependabot** using appropriately scoped tokens. Dependabot-triggered runs receive these secrets from the Dependabot store. Review dependency updates through the same required checks.

In **Settings → Actions → General**, keep fork secrets and fork write tokens disabled wherever those settings are offered. Fork pull requests fail at **7 Static analysis** if they reach it. A maintainer can review the proposed changes and bring them onto a branch in the shared repository before opening a new PR for authenticated CI. Review workflow and package changes before putting external contributions on a trusted branch.

## 6. Confirm CI on a pull request

1. Confirm the intended remote, review staged and unstaged changes, and create `feature/phase-2-ci` from the agreed base.
2. Stage the approved paths explicitly, inspect `git diff --cached`, commit, and push the feature branch after approval.
3. Open a pull request into `main`.
4. Wait until these checks are listed, in this order, each as its own job:

   1. 2 Secret scanning
   2. 3 Linting
   3. 4 Format check
   4. 5 Dockerfile lint
   5. 6 Unit tests
   6. 7 Static analysis
   7. 8 Dependency scan
   8. 9 Build image
   9. 10 Image scan

5. If SonarCloud or Snyk fails, open the job log. Fix the code or the dependency. Do not delete the job and do not add `continue-on-error`.

Check the feature-branch push and PR runs. Confirm SonarCloud imports the LCOV report and passes the quality gate, Snyk completes both scans, and Trivy checks and scans both archives. CI uploads `images-<commit>-<attempt>` with `backend.tar`, `frontend.tar`, and `SHA256SUMS`. The Trivy job downloads the artifact by the build job's artifact ID, including on partial retries. The image tags use the checked-out SHA, which is the test merge SHA for a PR.

CD is manual-only during Phase 2. Keep this validation to the feature branch and PR.

Trivy fetches the vulnerability database once into a runner-local cache, with fallback registries for download errors. If every source fails, the job stops and reports the database error. Both image scans use the same cache and keep the HIGH and CRITICAL threshold.

## 7. Protect main

1. **Settings ? Rules ? Rulesets ? New ruleset ? New branch ruleset**. On an older screen this is **Settings ? Branches ? Add branch protection rule**.
2. Name it `protect-main` and set **Enforcement status** to **Active**.
3. Target `main` and leave the bypass list empty.
4. Turn on:
   - Restrict deletions
   - Block force pushes
   - Require a pull request before merging
   - Required approvals: **1**
   - Dismiss stale approvals when new commits are pushed
   - Require status checks to pass
   - Require branches to be up to date before merging
5. After the jobs have reported, add all nine check names from section 6 and select **GitHub Actions** as the expected source where offered. In a classic protection rule, also enable **Do not allow bypassing the above settings**.
6. Do not add **11 Push image** or **12 Rolling deploy**. Those run after the merge.
7. Save the ruleset.

Review the ruleset and PR merge box with a teammate. Confirm that the PR requires a review and passing status checks.

## 8. Show a security check blocking a pull request

1. Use an approved disposable repository with this CI workflow and the same required checks. Keep the fixture out of the shared repository because Gitleaks scans all fetched refs.
2. On a demo branch, add a text file with an `api_key` assignment whose quoted value is fresh random hex generated for this fixture alone. Confirm the exact Gitleaks invocation detects it in a scratch repository with redaction enabled.
3. Push the demo branch and open a PR into the protected branch of the disposable repository. Capture **2 Secret scanning** failing, the later jobs being skipped, and the merge box showing a required check failure. Close the PR without merging.

## 9. What is left

The existing CD workflow rebuilds images. The later CD phase must download the exact artifact scanned by the successful CI push for the protected branch's commit. From that CI run, select the `images-<commit>-<attempt>` artifact for the triggering SHA with the highest build attempt at or below the successful run attempt. A retry of failed jobs can reuse an earlier build attempt. Verify the checksums and load the archives before tagging them for the registry. Coordinate CD separately before merging the CI change to `main`.
