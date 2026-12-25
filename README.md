# TaskFlow – Enterprise DevOps Automation Platform

[![CI](https://github.com/m1n1m0n0/taskflow-devops-capstone/actions/workflows/ci.yml/badge.svg?branch=develop)](https://github.com/m1n1m0n0/taskflow-devops-capstone/actions/workflows/ci.yml)

DevOps capstone project for the Cloud DevOps and Platform Engineering module.
TaskFlow is a small Flask task-management API. The point of the project is the
delivery pipeline around it: tests, security gates, container image, registry,
Kubernetes, Terraform and monitoring.

| Read | For |
| --- | --- |
| [Architecture](docs/architecture.md) | Diagrams, decisions, and what production would still need |
| [Troubleshooting](docs/troubleshooting.md) | What to check when something fails, and how to roll back |
| [Failure demos](docs/failure-demos.md) | Eight failures on demand, how each is detected and fixed |
| [Evidence](docs/evidence.md) | Screenshots and links for each area of the assignment |
| [Questions and answers](docs/questions.md) | Short answers to the assignment's 15 questions |
| [Releases](https://github.com/m1n1m0n0/taskflow-devops-capstone/releases) | Published versions, each with its SBOM and scan report |

## Set up everything

You need Docker Desktop with Kubernetes turned on, Git, and
[Helm](https://helm.sh). In PowerShell:

```powershell
git clone https://github.com/m1n1m0n0/taskflow-devops-capstone.git
cd taskflow-devops-capstone
.\scripts\install-argocd.ps1
.\scripts\install-monitoring.ps1
```

Argo CD then deploys the latest release to <http://localhost:30080>. The
sections below explain each part, and how to run the app without Kubernetes.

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
| GET | `/health/db` | Which store is in use; 503 if the database is down |
| GET | `/metrics` | Request counts, response times and task totals for Prometheus |
| GET | `/tasks` | All tasks as JSON |
| POST | `/tasks` | Create a task from `{"title": "..."}`; 400 if the title is missing, blank or not text |
| GET | `/tasks/<id>` | One task; 404 if it does not exist |
| PUT | `/tasks/<id>` | Update `title` and/or `status` (`Pending`, `In Progress`, `Completed`); 400 on bad input, 404 if missing |
| DELETE | `/tasks/<id>` | Delete a task; 404 if it does not exist |

Without any settings, tasks are kept in memory, as in the original brief: they
are lost when the process restarts, and every replica has its own list. With a
database configured, they are kept in [PostgreSQL](#postgresql) instead.

## Branches

| Branch | Purpose |
| --- | --- |
| `main` | Production-ready code. Protected: changes arrive only through pull requests. |
| `develop` | Integration branch. Protected the same way. Feature branches merge here first. |
| `feature/*` | One branch per change, merged into `develop` by pull request. |

## Continuous integration

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs on every push and
pull request to `main` and `develop`. Seven jobs run in parallel, and any one of
them failing fails the run:

| Job | Tool | Fails when |
| --- | --- | --- |
| Unit tests | pytest | Any test fails |
| Secret scan | Gitleaks 8.30.1 | A secret is found anywhere in the git history (not only the current files) |
| Static analysis | Semgrep 1.188.0 (`p/python`, `p/flask`, `p/dockerfile`) | Any blocking finding |
| Dependency audit | pip-audit 2.10.1 | Any known vulnerability in the runtime or test packages |
| Container image | Docker, Trivy 0.77.0, Syft 1.58.0 | The smoke test fails, or a HIGH or CRITICAL vulnerability has a fix available |
| Kubernetes | kind | The manifests are rejected, or deploying, scaling or rolling back fails on a throwaway cluster |
| Infrastructure | Terraform 1.17.1, Checkov 3.4.15, Conftest 0.71.1 | Terraform is unformatted or invalid, or a Checkov or project rule fails |

- Gitleaks and Semgrep results are uploaded as SARIF, so findings appear in the
  repository's **Security → Code scanning** tab.
- The pip-audit table is written to the run's summary page and kept as an artifact.
- Third-party actions are pinned to commit SHAs (version in a comment) and every
  tool version is pinned, so a run cannot change because something upstream moved.
- Semgrep rulesets are named explicitly instead of `--config=auto`, which keeps
  results reproducible and sends no project metadata to the Semgrep registry.
- [Dependabot](.github/dependabot.yml) proposes updates every week. Its pull
  requests must pass the same checks.
- The workflow also has `workflow_call`, so the release workflow reuses exactly
  these gates before it builds and publishes an image.

### Policy as code

[`policy/kubernetes.rego`](policy/kubernetes.rego) holds this project's own
rules for the Kubernetes files, written for Open Policy Agent and run by
Conftest. Checkov covers general good practice; these cover decisions made here:

- No container runs as root, and each has a memory limit and a readiness probe.
- Images have a fixed version or digest, never `latest`.
- Passwords come from a Secret, and no Secret is stored in Git.
- The Deployment sets no `replicas`, because the autoscaler does.
- Everything is in the `taskflow` namespace.

The rules have [tests of their own](policy/kubernetes_test.rego), so a rule that
stops working fails CI too.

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
| `flask run` | gunicorn, 1 worker and 4 threads | Flask's own server is for development only. One worker, because without a database each worker would hold its own task list |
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
    V --> G[All CI gates]
    G --> A{Approval:<br/>production}
    A -->|approved| P[Push image to GHCR]
    P --> R[GitHub release<br/>with SBOM]
    R --> K[Deploy published image<br/>to a kind cluster]
    A -->|rejected| X[Nothing published]
```

- **The scanned image is the published image.** The CI job saves it, and the
  publish job loads and pushes that same file. Nothing is rebuilt in between.
- **A person approves.** The publish job uses the `production` environment,
  which has a required reviewer.
- **No stored credentials.** Publishing uses the short-lived `GITHUB_TOKEN`,
  and only the publish job can write packages.
- **The SBOM ships with the release**, next to the full Trivy report.

## Kubernetes

Turn on Kubernetes in Docker Desktop, then deploy a released version:

```powershell
.\scripts\deploy.ps1 -Version v1.2.0
kubectl get pods,services,deployments -n taskflow
curl.exe http://localhost:30080/health
```

The package on GHCR is public, so no `imagePullSecret` is needed.

| Manifest | What it does |
| --- | --- |
| [`namespace.yaml`](k8s/namespace.yaml) | Creates `taskflow` and enforces the `restricted` Pod Security Standard, so a pod that wants to run as root is refused |
| [`deployment.yaml`](k8s/deployment.yaml) | The app: readiness and liveness probes on `/health`, CPU and memory limits, read-only filesystem, no capabilities |
| [`hpa.yaml`](k8s/hpa.yaml) | Autoscaler: 2 to 6 replicas, based on CPU |
| [`service.yaml`](k8s/service.yaml) | One stable address in front of the pods, open on `localhost:30080` |
| [`networkpolicy.yaml`](k8s/networkpolicy.yaml) | Only the app and the backup may reach the database, and the app may reach only the database and DNS, where the network plugin enforces it |
| [`postgres.yaml`](k8s/postgres.yaml) | The database: ConfigMap, Service, StatefulSet and volume |
| [`backup.yaml`](k8s/backup.yaml) | A copy of the database every night, on a disk of its own |

- **Updates without downtime.** `maxUnavailable: 0` keeps every old pod until
  its replacement is ready.
- **Readiness and liveness are different.** A pod that fails readiness gets no
  traffic but keeps running. A container that fails liveness is restarted.

### Scaling and rolling back

```powershell
kubectl scale deployment/taskflow --replicas=3 -n taskflow
kubectl rollout status deployment/taskflow -n taskflow
kubectl rollout history deployment/taskflow -n taskflow
kubectl rollout undo deployment/taskflow -n taskflow
```

With metrics-server installed, the [autoscaler](#autoscaling) sets the number
back to what the load needs, so a manual change does not last.

`deploy.ps1` rolls back by itself when a new version does not become ready.

[`scripts/k8s-verify.sh`](scripts/k8s-verify.sh) rehearses this on every pull
request and every release. It deploys the image, restores a deleted task from a
backup, scales to three, releases an image tag that does not exist, checks that
the old pods still answer while the new one is in `ImagePullBackOff`, then rolls
back.

### Why releases are deployed in two steps

GitHub's runners cannot reach a cluster on a laptop. The release workflow
deploys the published image to a temporary kind cluster to prove it works, and
`deploy.ps1` then rolls the same image out locally. A self-hosted runner could
do it in one step, but on a public repository a pull request could then run
someone else's code on the laptop.

## PostgreSQL

The app uses PostgreSQL when `DATABASE_URL` or `PGHOST` is set. The code is in
[`app/store.py`](app/store.py), and CI runs the whole test suite twice, once in
memory and once against a real database.

| | In memory | PostgreSQL |
| --- | --- | --- |
| Tasks after a restart | Lost | Kept |
| Several replicas | Each has its own list | All share one list |
| Needs setup | No | A database and a password |

### With Docker Compose

```powershell
$env:POSTGRES_PASSWORD = [guid]::NewGuid().ToString('N')
docker compose up -d --wait
curl.exe http://localhost:5000/health/db
docker compose restart
docker compose down
```

The data stays in a named volume after `down`. PostgreSQL stores the password
the first time it starts, so later runs with the same volume need the same
password.

### On Kubernetes

[`k8s/postgres.yaml`](k8s/postgres.yaml) runs PostgreSQL as a StatefulSet with
its own 1 GiB volume, so the data outlives the pod.

- **Settings** (host, database, user) are in a ConfigMap.
- **The password** is in a Secret. `deploy.ps1` creates it with a random value
  the first time, so it is never typed, shown or committed.
- **A database outage does not restart the app.** Both probes use `/health`,
  which ignores the database. Task requests return 503 until it is back, and
  `/health/db` reports the outage.

The Kubernetes check in CI adds a task, deletes every app pod and the database
pod, and confirms that the task is still there.

**Docker Desktop does not enforce the network policy.** A test pod in another
namespace could still reach the database port, so there the password is the
only protection. The policy takes effect on clusters whose network plugin
supports it, such as Calico or Cilium.

This is one database pod without replication. A production system would need a
second one, or a managed database.

### Backup and restore

Every night at 02:00 UTC, a CronJob saves a copy of the database with `pg_dump`
and keeps the newest 7. If the cluster was off, the copy is made when it is back.

```powershell
.\scripts\backup.ps1 list
.\scripts\backup.ps1 run
.\scripts\backup.ps1 restore -File latest
```

Add `-Environment qa`, `staging` or `prod` for another environment. A restore
asks first, because it replaces every task.

- **A restore can be undone.** It first makes a copy of the current tasks.
- **It is all or nothing.** The restore is one transaction, so a damaged copy
  changes nothing.
- **The database cannot change its copies.** It sees their disk as read-only.
- **A rollback should keep the copies,** also to a release that had no backups:
  Argo CD is told never to remove their disk.
- **It is tested.** On every pull request, CI makes a copy, deletes a task,
  restores the copy and checks that the task is back.

**The copies are in the same cluster as the database.** They help when data is
deleted or damaged, not when the whole cluster is lost. A production system
would also send them to storage elsewhere, such as Amazon S3.

## Argo CD

GitHub cannot reach a cluster on a laptop, so the cluster fetches releases
itself. Argo CD runs inside it and keeps it equal to the `deploy` branch.

```mermaid
flowchart LR
  tag[Tag on main] --> gates[All CI gates] --> ok{Approval}
  ok --> push[Publish image] --> kind[Test on a throwaway cluster]
  kind --> branch[Commit to deploy branch]
  argo[Argo CD in the cluster] -- checks every minute --> branch
  argo --> app[TaskFlow]
```

```powershell
.\scripts\install-argocd.ps1
kubectl get application taskflow -n argocd
```

Argo CD is at <http://localhost:30880>, user `admin`. The script prints a
command that copies the password to the clipboard.

- **Only approved releases are deployed.** The last job of the
  [release workflow](.github/workflows/cd.yml) writes the `deploy` branch, after
  the approval and the Kubernetes test. The image is pinned by digest.
- **Manual changes are undone.** Try
  `kubectl delete service taskflow-service -n taskflow` and list the services
  again.
- **Going back takes one click and an approval.** Run
  [TaskFlow Rollback](https://github.com/m1n1m0n0/taskflow-devops-capstone/actions/workflows/rollback.yml)
  with a version such as `v1.2.0`. It puts that release back on `deploy`, without
  rebuilding anything. The branch is also a history of every deployment.
- **A bad release does no harm.** Kubernetes keeps the old pods until the new
  ones are ready, and Argo CD shows the release as Progressing, then Degraded.
- **Argo CD has limits.** Its [project](argocd/taskflow.yaml) allows this
  repository and the `taskflow` namespace only. It may never delete the
  namespace, because that would delete the database.
- **The database password stays out of Git.** The script creates it in the
  cluster.

Once Argo CD is running, `deploy.ps1` refuses to run, because Argo CD would undo
its changes. Use it on clusters without Argo CD.

## Helm chart

[`charts/taskflow`](charts/taskflow) packages TaskFlow so that someone else can
install it with one command. My own environments do not use it: they need only
small differences, which Kustomize handles without templates.

It needs a Secret with the database password first. In PowerShell:

```powershell
.\scripts\new-db-password.ps1 -Namespace taskflow-helm
helm install taskflow charts/taskflow -n taskflow-helm --set service.type=ClusterIP --wait
helm test taskflow -n taskflow-helm
```

Upgrade, look at the history, go back and remove:

```powershell
helm upgrade taskflow charts/taskflow -n taskflow-helm --reuse-values --set autoscaling.maxReplicas=4
helm history taskflow -n taskflow-helm
helm rollback taskflow 1 -n taskflow-helm
helm uninstall taskflow -n taskflow-helm
```

- **Settings** are in [`values.yaml`](charts/taskflow/values.yaml): version,
  Service type, number of pods, resources and storage.
- **One install per namespace**, because the object names are fixed.
- **The password is not a setting.** Helm keeps every value in its release
  history, so the chart only refers to a Secret.
- **Uninstalling keeps the database disk and its backups.** Deleting the
  namespace removes both.
- **CI keeps it correct:** the chart must give the same objects as
  [`k8s`](k8s), pass the same policies, and install, upgrade and roll back on a
  throwaway cluster.

## Four environments

A release moves through four environments, one step at a time. AWS and Azure are
**simulated**: Terraform starts one small Kubernetes cluster (k3s) per cloud in
Docker. Nothing contacts a cloud provider and nothing is billed.

| Environment | Cluster | Pods | Address |
| --- | --- | --- | --- |
| dev | Docker Desktop, namespace `taskflow` | 2–6 | <http://localhost:30080> |
| qa | Docker Desktop, namespace `taskflow-qa` | 1–2 | <http://localhost:30081> |
| staging | `aws-staging`, simulated AWS | 2–4 | <http://localhost:30082> |
| prod | `azure-prod`, simulated Azure | 3–6 | <http://localhost:30083> |

```mermaid
flowchart LR
  release[Approved release] --> dev --> qa --> staging[staging on simulated AWS]
  staging --> ok{Approval} --> prod[prod on simulated Azure]
```

```powershell
.\scripts\environments.ps1 up
gh workflow run promote.yml -f version=v1.2.1 -f environment=qa
.\scripts\environments.ps1 status
```

- **No step can be skipped.** The
  [promotion workflow](.github/workflows/promote.yml) refuses a version that was
  never in the environment before. Whether it worked well there is a person's
  decision, because GitHub cannot see a cluster on a laptop.
- **The same image everywhere.** Only the differences in
  [`environments`](environments) change: address, storage and number of pods.
- **One Argo CD runs all four.** It reads the `environments` branch and signs in
  to each cloud cluster with an account limited to the `taskflow` namespace.
- **Each environment has its own database and password.**
- **Going back** is a promotion of an earlier version to the same environment.
- **Network policies are enforced** in staging and prod, unlike on Docker Desktop:
  a pod outside the `taskflow` namespace cannot reach the database.

What the simulation shows is the process: separate clusters, load balancers,
storage classes and promotion. It does not show cloud sign-in, managed databases,
several machines or HTTPS. The [cluster definitions](clouds/main.tf) would be
replaced by EKS and AKS; the rest would stay nearly the same.

`environments.ps1 down` removes QA and both clusters with their data. Dev stays.

### A real AWS environment

[`aws`](aws/main.tf) creates a real EKS cluster for a short demo. Argo CD deploys
the same `staging` folder to it, so it runs a release that already passed QA.
It is not running now: see the [screenshots](docs/evidence.md#aws) of the demo.

```powershell
aws login --region us-east-2 --profile taskflow
.\scripts\aws-environment.ps1 up      # about 15 minutes
.\scripts\aws-environment.ps1 status
.\scripts\aws-environment.ps1 down    # deletes everything and checks for leftovers
```

- **It costs money while it exists**, roughly 0.20 USD per hour: the cluster, two
  small machines, a load balancer and public addresses.
- **Only this computer can open it**, because TaskFlow has no login. The network
  and the cluster API accept one address.
- **`down` works in order:** Argo CD first, then the load balancer and disk that
  Kubernetes created, then everything Terraform created.

## Monitoring

Install [Helm](https://helm.sh), then run one script. It is safe to run again.

```powershell
winget install --id Helm.Helm --exact
.\scripts\install-monitoring.ps1
```

It installs metrics-server, Prometheus, Alertmanager and Grafana, and creates a
random Grafana password as a Secret. Grafana is at
<http://localhost:30300/d/taskflow>, user `admin`. The script prints a command
that copies the password to the clipboard.

| What | Where |
| --- | --- |
| Is the app alive? | `/health`, used by both probes |
| Is the database reachable? | `/health/db`, and `taskflow_store_up` in `/metrics` |
| CPU and memory now | `kubectl top pods -n taskflow` |
| Logs from every pod | `kubectl logs -n taskflow -l app=taskflow --prefix` |
| Traffic, errors, response times, pods | [Grafana dashboard](monitoring/grafana-dashboard.json) |
| Alerts | [`taskflow-monitor.yaml`](monitoring/taskflow-monitor.yaml) |

There are three alerts: no pod is answering, the database is unreachable, and
more than 5% of requests are failing. Alertmanager shows them but sends no
messages, because no email or chat receiver is set up.

`/metrics` is open to anyone who can reach the app, like the rest of the API,
which has no login. It shows totals and route patterns, never task titles. On a
public service I would serve it on a separate port that only Prometheus can
reach.

### Autoscaling

[`hpa.yaml`](k8s/hpa.yaml) keeps 2 to 6 pods and adds more when they average
over 70% of the CPU they request. To see it work:

```powershell
.\scripts\load-test.ps1 -Seconds 120
```

In testing, CPU use reached 240% of the request, the app went from 2 to 6 pods,
and use settled at 68%. It answered about 386 requests per second with no
server errors.

With Docker Compose, `docker compose --profile monitoring up -d` starts
Prometheus alone at <http://localhost:9090>.

## Terraform

[`infrastructure/`](infrastructure) builds the image and runs it as a local
Docker container on port 5001. It needs Docker running, but no cloud account.

```powershell
cd infrastructure
terraform init
terraform fmt
terraform validate
terraform plan
terraform apply
curl.exe http://localhost:5001/health
terraform destroy
```

| Term | Meaning here |
| --- | --- |
| Provider | The plugin that talks to an API, here `kreuzwerker/docker` for the local Docker daemon |
| Resource | Something Terraform manages: one image and one container |
| `init` | Downloads the provider at the version recorded in `.terraform.lock.hcl` |
| `fmt`, `validate` | Tidy the layout, then check that the configuration makes sense |
| `plan` | Shows what would change, without changing it |
| `apply` | Makes the change. It waits for the health check, so it fails if the app does not answer |
| State | Terraform's record of what it created. It can hold sensitive values, so Git ignores it |
| `destroy` | Removes only what is in the state. The Kubernetes pods are not affected |

Checkov has no built-in rules for the Docker provider, so its Terraform scan
checked nothing at first. [`infrastructure/policies`](infrastructure/policies)
adds three: a read-only filesystem, no privileged mode, and a port that is open
on this computer only.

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
| Checkov | CKV2_K8S_6: pods have no NetworkPolicy | True positive. Any pod in the cluster could reach any port, and a compromised pod could connect anywhere. | Added [`networkpolicy.yaml`](k8s/networkpolicy.yaml) |
| Checkov | CKV_K8S_43 (use a digest) and CKV_K8S_15 (always pull) | Accepted. The tag shows which version runs, and the release workflow refuses to publish a version twice. Always pulling would stop kind and an offline laptop from using a loaded image. | Skipped with the reason written in [`deployment.yaml`](k8s/deployment.yaml) |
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
- [x] Phase 5 – Security checks
- [x] Phase 6/7 – GHCR publishing ([v1.0.0](https://github.com/m1n1m0n0/taskflow-devops-capstone/releases/tag/v1.0.0))
- [x] Phase 8 – Kubernetes
- [x] Phase 9 – Terraform
- [x] Extension – PostgreSQL, Docker Compose, ConfigMap and Secret
- [x] Phase 10 – Monitoring
- [x] Extension – Argo CD
- [x] Failure scenarios, documentation and Dependabot
- [x] Extension – Rollback workflow and Conftest policies
- [x] Extension – Dev, QA, staging and production, with simulated clouds
- [x] Extension – Real AWS environment for short demos
- [x] Extension – Helm chart
- [x] Extension – Database backup and restore

## Challenges and solutions

| Problem | Cause | Fix |
| --- | --- | --- |
| `test_home` failed with `jinja2.exceptions.TemplateNotFound: index.html` when the handout code was run unchanged | Flask looks for `templates/` next to the module that creates the app, here `app/templates/`. The handout puts `templates/` at the repo root. | `Flask(__name__, template_folder="../templates")` in `app/main.py` |
| gunicorn logged `Permission denied: '/home/taskflow'` at every start | It creates a control socket in the user's home folder, and the non-root user has none | `--no-control-socket` in the Dockerfile |
| A second `terraform plan` always wanted to change `memory_swap` | Docker sets swap to twice the memory limit when it is not given, so the real container never matched the configuration | Set `memory_swap` explicitly |
| A deploy would reset the pod count chosen by the autoscaler | The Deployment had a fixed `replicas: 2` | Removed `replicas` from the Deployment, so the autoscaler sets it |
| CPU and memory panels were empty on Docker Desktop | It reports usage per pod, not per container | The queries now use the pod totals |
| Installing Argo CD failed with `exists and cannot be imported into the current release` | An earlier Argo CD had been removed, but its cluster-wide definitions were still there | Checked that nothing used them, then ran the Helm command once with `--take-ownership --force-conflicts` |
