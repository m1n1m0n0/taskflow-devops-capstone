# TaskFlow – Enterprise DevOps Automation Platform

[![CI](https://github.com/m1n1m0n0/taskflow-devops-capstone/actions/workflows/ci.yml/badge.svg?branch=develop)](https://github.com/m1n1m0n0/taskflow-devops-capstone/actions/workflows/ci.yml)

DevOps capstone project for the Cloud DevOps and Platform Engineering module.
TaskFlow is a small Flask task-management API. The point of the project is the
delivery pipeline around it: tests, security gates, container image, registry,
Kubernetes, Terraform and monitoring.

> This README grows phase by phase. Sections still to come are listed under
> [Progress](#progress).

## Run it locally

```powershell
python -m venv venv
venv\Scripts\activate
pip install -r requirements-dev.txt
python -m flask --app app.main run
```

In a second terminal:

```powershell
python -m pytest -v
```

Then open <http://localhost:5000> and <http://localhost:5000/health>.

## API

| Method | Path | Result |
| --- | --- | --- |
| GET | `/` | HTML page listing the tasks |
| GET | `/health` | `{"status": "healthy", "application": "TaskFlow"}` |
| GET | `/tasks` | All tasks as JSON |
| POST | `/tasks` | Create a task from `{"title": "..."}`; 400 if the title is missing, blank or not text |
| GET | `/tasks/<id>` | One task; 404 if it does not exist |
| PUT | `/tasks/<id>` | Update `title` and/or `status` (`Pending`, `In Progress`, `Completed`); 400 on bad input, 404 if missing |
| DELETE | `/tasks/<id>` | Delete a task; 404 if it does not exist |

Tasks are kept in memory, so they are lost whenever the process or pod
restarts, and each Kubernetes replica has its own separate list. A database
(SQLite or PostgreSQL) would fix both.

## Branches

| Branch | Purpose |
| --- | --- |
| `main` | Production-ready code. Protected: changes arrive only through pull requests. |
| `develop` | Integration branch. Protected the same way. Feature branches merge here first. |
| `feature/*` | One branch per change, merged into `develop` by pull request. |

## Continuous integration

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs on every push and
pull request to `main` and `develop`. Five jobs run in parallel, and any one of
them failing fails the run:

| Job | Tool | Fails when |
| --- | --- | --- |
| Unit tests | pytest | Any test fails |
| Secret scan | Gitleaks 8.30.1 | A secret is found anywhere in the git history (not only the current files) |
| Static analysis | Semgrep 1.188.0 (`p/python`, `p/flask`, `p/dockerfile`) | Any blocking finding |
| Dependency audit | pip-audit 2.10.1 | Any known vulnerability in the runtime or test packages |
| Container image | Docker, Trivy 0.77.0, Syft 1.58.0 | The smoke test fails, or a HIGH or CRITICAL vulnerability has a fix available |

- Gitleaks and Semgrep results are uploaded as SARIF, so findings appear in the
  repository's **Security → Code scanning** tab.
- The pip-audit table is written to the run's summary page and kept as an artifact.
- Third-party actions are pinned to commit SHAs (version in a comment) and every
  tool version is pinned, so a run cannot change because something upstream moved.
- Semgrep rulesets are named explicitly instead of `--config=auto`, which keeps
  results reproducible and sends no project metadata to the Semgrep registry.
- The workflow also has `workflow_call`, so the release workflow reuses exactly
  these gates before it builds and publishes an image.

### Failing test demo

[PR #4](https://github.com/m1n1m0n0/taskflow-devops-capstone/pull/4) broke a
test on purpose, to show that CI stops bad code:

1. **Break:** a first attempt at rejecting blank titles called `.strip()` on a
   missing title. `test_create_task_without_title` failed with
   `AttributeError: 'NoneType' object has no attribute 'strip'`
   ([failed run](https://github.com/m1n1m0n0/taskflow-devops-capstone/actions/runs/50892465611)).
2. **Block:** the CI jobs are required checks on `main` and `develop`, so
   GitHub refused the merge while "Unit tests" was red.
3. **Fix:** the title is now checked before it is trimmed. Review also pointed
   out that non-text titles and non-object JSON bodies crashed the same way, so
   `POST` and `PUT` both return 400 for those, with tests.

## Docker image

```powershell
docker build -t taskflow:v1 .
docker run -d --name taskflow-app -p 5000:5000 taskflow:v1
curl.exe http://localhost:5000/health
docker logs taskflow-app
docker rm -f taskflow-app
```

What the [`Dockerfile`](Dockerfile) changes from the handout, and why:

| Handout | Here | Why |
| --- | --- | --- |
| Runs as root | Fixed non-root user, UID 10001 | A break-in gets far fewer rights, and Kubernetes can enforce `runAsNonRoot` |
| `flask run` | gunicorn, 1 worker and 4 threads | Flask's own server is for development only. One worker, because each worker would hold its own in-memory task list |
| Installs pytest | `requirements.txt` is runtime only; tests use `requirements-dev.txt` | Test tools do not belong in production |
| pip stays in the image | Two-stage build, pip and setuptools removed | The app never installs packages, and they carried every fixable vulnerability below |
| `python:3.11-slim` | Same tag, pinned by digest | A tag can change overnight; a digest cannot |
| No health check | `HEALTHCHECK` on `/health` | `docker ps` shows whether the app answers, not just whether it started |

[`scripts/smoke-test.sh`](scripts/smoke-test.sh) starts the image with a
read-only filesystem and no Linux capabilities, then checks the health
endpoint, the page, the API and the user ID. CI runs it on every build.

## Releases

[`.github/workflows/cd.yml`](.github/workflows/cd.yml) runs when a version tag
is pushed:

```mermaid
flowchart LR
    T[Push tag v1.0.0] --> V[Tag is vX.Y.Z<br/>and on main]
    V --> G[All five CI gates]
    G --> A{Approval:<br/>production}
    A -->|approved| P[Push image to GHCR]
    P --> R[GitHub release<br/>with SBOM]
    A -->|rejected| X[Nothing published]
```

- **The scanned image is the published image.** The CI job saves it, and the
  publish job loads and pushes that same file. Nothing is rebuilt in between.
- **A person approves.** The publish job uses the `production` environment,
  which has a required reviewer.
- **No stored credentials.** Publishing uses the short-lived `GITHUB_TOKEN`,
  and only the publish job can write packages.
- **The SBOM ships with the release**, next to the full Trivy report.

## Security findings and remediation

The first CI run on the handout's code
([PR #3](https://github.com/m1n1m0n0/taskflow-devops-capstone/pull/3)) failed
two gates. Both findings were real and were fixed rather than suppressed.

| Tool | Finding | Assessment | Fix |
| --- | --- | --- | --- |
| pip-audit | Flask 3.1.0: PYSEC-2026-1377 (fixed in 3.1.1) and PYSEC-2026-2151 (fixed in 3.1.3) | Low practical risk here: one needs `SECRET_KEY_FALLBACKS`, the other a caching proxy plus session use, and TaskFlow has neither. Fixed anyway, because a patch release costs nothing and keeps the gate meaningful. | `Flask==3.1.3` |
| pip-audit | pytest 8.3.4: PYSEC-2026-1845 (fixed in 9.0.3) | Test-only dependency, never served. It still ships in the image while `requirements.txt` holds both, so it is upgraded. | `pytest==9.2.0` |
| Semgrep | `avoid_app_run_with_bad_host`: `app.run(host="0.0.0.0")` | True positive. Running `python -m app.main` on a laptop exposed the dev server to the whole network. | Bind to `127.0.0.1` by default; containers opt in with `TASKFLOW_HOST=0.0.0.0` |
| Trivy | Handout image: 13 vulnerabilities with a fix available, 2 of them HIGH (CVE-2026-24049 in wheel, CVE-2026-23949 in jaraco.context) | Both came with pip's tooling, which the running app never uses. | Remove pip, setuptools and wheel from the final image: 0 fixable findings left |
| Gitleaks | No leaks in 3 commits | – | – |

After the fixes: Semgrep 0 findings, pip-audit "No known vulnerabilities
found", 14/14 tests passed.

### Accepted risk: base image findings without a fix

On December 21, 2026, Trivy also listed 51 HIGH findings in the image, all in
Debian packages from the base image such as util-linux, SQLite and ncurses.
Debian had not released a fix for any of them, so there was nothing to upgrade
to. They are accepted for now, not hidden:

- The gate blocks HIGH and CRITICAL findings **that have a fix**. The day Debian
  ships one, the next build fails until the base image digest is updated.
- The full list is saved with every CI run and attached to every release.
- The container runs as a non-root user, and the smoke test shows it works with
  a read-only filesystem and no capabilities, which limits what an attacker
  could do with a flaw in a system tool.

## Progress

- [x] Phase 1 – Repository and branches
- [x] Phase 2 – Application and tests
- [x] Phase 3 – GitHub Actions CI
- [x] Phase 4 – Docker
- [x] Phase 5 – Security checks (Checkov comes with Terraform)
- [ ] Phase 6/7 – GHCR publishing
- [ ] Phase 8 – Kubernetes
- [ ] Phase 9 – Terraform
- [ ] Phase 10 – Monitoring

## Challenges and solutions

| Problem | Cause | Fix |
| --- | --- | --- |
| `test_home` failed with `jinja2.exceptions.TemplateNotFound: index.html` when the handout code was run unchanged | Flask looks for `templates/` next to the module that creates the app, here `app/templates/`. The handout puts `templates/` at the repo root. | `Flask(__name__, template_folder="../templates")` in `app/main.py` |
