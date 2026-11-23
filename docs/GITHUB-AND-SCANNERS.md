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

## 2. Push this folder

In PowerShell, from `project\taskboard`:

```powershell
git remote add origin https://github.com/UmerNaseer1525/taskboard.git
git push -u origin main
```

If Git asks you to sign in, use GitHub's browser login. Do not create a personal access token and paste it into a file.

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
3. Open your account settings and create an **Auth Token**.
4. In GitHub **Settings ? Secrets and variables ? Actions ? Secrets**, add:
   - Name: `SNYK_TOKEN`
   - Value: that token

Job **8 Dependency scan** runs `snyk test --severity-threshold=high` in `backend`. High and critical findings fail the job. Medium and low findings do not fail it; Dependabot still opens update pull requests for them.

Dependabot is already configured in `.github/dependabot.yml`. After the first push, **Settings ? Advanced Security ? Dependabot** should show it enabled. On a public repo this is on by default. If a Dependabot pull request appears, review it and merge it through the same checks.

## 6. Confirm CI on a pull request

1. Create a branch, for example `feature/readme-typo`.
2. Change one word in the README, commit, and push the branch.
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

The **CD** workflow does not run on this pull request. It runs after a green CI push to `main`, and it will fail until AWS is set up. That is expected. Do not add the CD jobs to branch protection.

## 7. Protect main

1. **Settings ? Rules ? Rulesets ? New ruleset ? New branch ruleset**. On an older screen this is **Settings ? Branches ? Add branch protection rule**.
2. Name it `protect-main`.
3. Target branch: `main`.
4. Turn on:
   - Restrict deletions
   - Block force pushes
   - Require a pull request before merging
   - Required approvals: **1**
   - Require review from someone other than the last pusher, if that box exists
   - Require status checks to pass
5. Search for and add each of the nine check names from section 6. Add them only after they have run at least once. GitHub will not offer a check it has never seen.
6. Do not add **11 Push image** or **12 Rolling deploy**. Those run after the merge.
7. Save the ruleset.

Ask a teammate to approve your pull request, then merge it. `main` should now refuse a direct push.

## 8. Show a security check blocking a pull request

Do this on a throwaway branch. Do not merge it.

1. Branch from `main`: `feature/leak-demo`.
2. Add a file `leak-demo.txt`. Start from the AWS documentation's example key, which scanners already ignore, and change the last letter from `E` to `X`:

   ```
   aws_access_key_id=AKIAIOSFODNN7EXAMPLE
   ```

   After that one-letter change the line is still not a real account, and Gitleaks reports it. Do not use a key from your own AWS account.

3. Commit and push only that branch. Open a pull request.
4. Job **2 Secret scanning** fails and the merge box stays blocked. Screenshot the failed job and the blocked pull request.
5. Close the pull request without merging.
6. Delete the branch on GitHub: **Branches ? feature/leak-demo ? delete**.

Gitleaks on `main` reads `main` history. A commit that never landed on `main` does not stay in that history. Do not merge the demo, and do not put a real key in it.

## 9. What is left

Follow `docs/AWS-STEP-BY-STEP.md`. After images can be pushed, merging to `main` builds them, pushes `sha-<commit>` and `v<version>` to ECR, refreshes the Auto Scaling group, smoke-tests the load balancer, and rolls back if that test fails.
