# Questions and answers

Short answers to the assignment's 15 questions, with where to see each one in
this project, and some follow-up questions.

| Part | Questions |
| --- | --- |
| Project and delivery | [1](#1-what-problem-does-your-project-solve), [2](#2-explain-your-complete-architecture), [3](#3-what-happens-when-a-developer-pushes-code), [4](#4-what-is-the-difference-between-ci-and-cd) |
| Docker | [5](#5-why-did-you-use-docker), [6](#6-what-is-the-difference-between-an-image-and-a-container), [7](#7-what-happens-if-a-docker-container-crashes) |
| Security | [8](#8-why-did-you-implement-security-scanning), [9](#9-what-is-an-sbom) |
| Kubernetes | [10](#10-what-is-the-difference-between-a-kubernetes-deployment-and-service), [11](#11-what-is-the-purpose-of-readiness-and-liveness-probes) |
| Terraform | [12](#12-how-does-terraform-work), [13](#13-what-happens-when-you-execute-terraform-destroy) |
| Operations | [14](#14-how-would-you-roll-back-a-failed-deployment), [15](#15-how-would-you-scale-this-application-for-10000-users) |
| Situations | [Follow-up questions](#follow-up-questions) |

## Project and delivery

### 1. What problem does your project solve?

TaskFlow is a web app for creating, updating and tracking daily tasks. The
DevOps problem behind it is that manual releases are slow, error-prone and lack
consistent security checks. The pipeline tests and scans every change
automatically, and a person only approves the release. If something goes wrong,
it can be rolled back.

### 2. Explain your complete architecture

| Part | What it does |
| --- | --- |
| GitHub | Stores the code |
| GitHub Actions | Tests, scans and builds the image |
| GHCR | Stores the released images |
| Argo CD | Watches Git and updates the cluster |
| Kubernetes | Runs the app and restarts it if it crashes |
| PostgreSQL | Saves the tasks |
| Prometheus and Grafana | Collect metrics and show them as graphs |

Argo CD watches Git, not GHCR. When the version in Git changes, Argo CD updates
Kubernetes, and Kubernetes pulls the image from GHCR.

See the [architecture diagrams](architecture.md).

### 3. What happens when a developer pushes code?

1. A pull request starts the checks: tests, security scans, an image build and a
   test on a temporary Kubernetes cluster. That image is not kept.
2. If the checks pass, the change is merged into `develop` and then `main`.
3. A version tag, such as `v1.2.2`, starts the release. All checks run again.
4. A person approves. The image that was scanned is stored in GHCR.
5. The pipeline writes the new version to the `deploy` branch, and Argo CD
   updates dev.
6. The same image is promoted to QA, staging and production. Production needs
   another approval.

### 4. What is the difference between CI and CD?

- **Continuous Integration** tests, scans and builds every change. It answers
  "is the code good?"
- **Continuous Delivery** publishes and deploys a version that passed. It
  answers "can we release it safely?"

Here, CI runs on every pull request, and CD starts with a version tag. It is
Delivery because a person approves the release. With no approval, it would be
Continuous Deployment.

See [ci.yml](../.github/workflows/ci.yml) and
[cd.yml](../.github/workflows/cd.yml).

## Docker

### 5. Why did you use Docker?

- **Environment consistency:** the code, Python and the libraries are in one
  image, so the app runs the same way everywhere.
- **Isolation:** the app runs separately from other apps on the same machine,
  with its own files, libraries and processes.

The same image runs in all four environments. Containers share the host's
kernel, so a virtual machine is isolated more strongly.

See the [Dockerfile](../Dockerfile).

### 6. What is the difference between an image and a container?

An image is a static, read-only template. A container is a running instance
created from it. One image can start many containers: production runs at least
three app containers from one image.

If a container changes a file, the image does not change, and the change is lost
when the container is deleted. That is why tasks are saved in PostgreSQL.

### 7. What happens if a Docker container crashes?

With plain Docker, the container stops and stays in the `Exited` state, unless
it has a restart policy such as `unless-stopped`.

In this project, Kubernetes restarts it automatically. Other pods keep serving
users, and the tasks are safe in PostgreSQL. If it keeps crashing, Kubernetes
waits longer before each restart (`CrashLoopBackOff`), and
`kubectl logs --previous` shows the reason.

See the [failure demos](failure-demos.md).

## Security

### 8. Why did you implement security scanning?

It is a safety net that catches problems before production. It runs on every pull
request, because problems are cheaper to fix early.

| Tool | Looks for |
| --- | --- |
| Gitleaks | Passwords and keys in code and Git history |
| Semgrep | Unsafe code |
| pip-audit | Python libraries with known vulnerabilities |
| Trivy | Known vulnerabilities in the Docker image |
| Checkov | Risky Terraform, Kubernetes, Dockerfile and workflow settings |

If a scan fails, the release stops. Trivy blocks high and critical problems that
already have a fix. The others are listed in a report with each release.

### 9. What is an SBOM?

A Software Bill of Materials is a machine-readable inventory of every component
in the image. If a library turns out to be vulnerable, a search shows whether it
is used, in which version, and which releases are affected.

The pipeline creates one with Syft and attaches it to every
[release](https://github.com/m1n1m0n0/taskflow-devops-capstone/releases) as
`sbom.json`. The SBOM lists what is inside; Trivy says which parts are
vulnerable.

## Kubernetes

### 10. What is the difference between a Kubernetes Deployment and Service?

- A **Deployment** keeps the right number of pods running. It replaces pods that
  disappear and updates them step by step.
- A **Service** gives those pods one fixed address and spreads requests between
  them. Pods come and go, but the address stays the same.

See [deployment.yaml](../k8s/deployment.yaml) and
[service.yaml](../k8s/service.yaml).

### 11. What is the purpose of readiness and liveness probes?

- **Readiness** decides when a container can receive traffic. If it fails,
  Kubernetes stops sending traffic to the pod.
- **Liveness** decides when to restart a stuck container.

Both check `/health`. It does not check the database on purpose: restarting the
app would not fix a database that is down. `/health/db` checks the database
separately.

## Terraform

### 12. How does Terraform work?

It compares the infrastructure described in code with what exists, then makes
API calls to close the gap.

| Command | What it does |
| --- | --- |
| `terraform init` | Downloads the providers |
| `terraform plan` | Shows what would change |
| `terraform apply` | Makes the changes |

Terraform records what it created in a state file. The state is not in Git,
because it can contain secrets. A team would keep it in shared, encrypted
storage with locking.

Here, Terraform created a [real AWS environment](../aws/main.tf) with a network
and an EKS cluster, and it creates the
[simulated staging and production clusters](../clouds/main.tf).

### 13. What happens when you execute terraform destroy?

It deletes the resources recorded in the state file, after asking for
confirmation. It cannot be undone, and their data is usually lost.

It does not know about resources that something else created. On AWS, Kubernetes
had created a load balancer and a disk. The
[script](../scripts/aws-environment.ps1) therefore removes Argo CD's application
and those resources first, then runs `terraform destroy`, and then checks that
nothing is left.

## Operations

### 14. How would you roll back a failed deployment?

1. Run the [rollback workflow](../.github/workflows/rollback.yml) with the last
   good version, and approve it.
2. It puts that version back in Git, and Argo CD updates dev. Nothing is
   rebuilt, because the old image is still in GHCR.
3. For QA, staging or production, run the
   [promote workflow](../.github/workflows/promote.yml) with the older version.

`kubectl rollout undo` is not enough. It changes only the cluster, so Argo CD
would put the version from Git back. A rollback changes the app, not the data.

### 15. How would you scale this application for 10,000 users?

First, find out how many are active at the same time. Then:

1. **More pods.** The pods do not store tasks, so the
   [autoscaler](../k8s/hpa.yaml) can add more when average CPU use passes 70%.
   Production runs 3 to 6 today, and that limit can be raised.
2. **More nodes,** when the pods no longer fit.
3. **A stronger database.** One PostgreSQL pod is the next bottleneck. A managed
   database, connection pooling, read replicas and a cache would help.
4. **A load test** before launch, while watching Grafana. The project has a
   [small one](../scripts/load-test.ps1).

## Follow-up questions

Situations rather than definitions, answered for this project as it is now.

### A new release is broken. What do you do first?

Restore the service, then look for the cause. For production, run the promote
workflow with the last good version and approve it. Confirm that the app is
healthy, and only then debug the bad release in another environment.

### What happens to the image on a pull request and on a version tag?

Both build, test and scan an image and create its SBOM. On a pull request, the
image is then thrown away. On a version tag, the release waits for approval, and
then the exact image that was scanned is stored in GHCR. It is not rebuilt.

### What happens if someone deletes a pod, or the Service?

Both come back, for different reasons. Kubernetes replaces the pod, because the
Deployment asks for a fixed number of them. Argo CD restores the Service,
because it is in Git but no longer in the cluster.

### What if a critical vulnerability has no fix yet?

The pipeline passes, but lists it in the scan report attached to the release.
Blocking would stop every release without making anything safer. The next step is
to check whether the app uses the vulnerable part, reduce the exposure, and
update as soon as there is a fix.

### What happens if PostgreSQL goes down?

Users see a 503 error. The app pods keep running and stay ready, because
`/health` does not check the database. Restarting them would not fix it. The app
works again when the database is back.

### How do you know that nothing is left in AWS?

By asking AWS, not Terraform, which knows only what is in its state file.
`scripts/aws-environment.ps1 check` looks for clusters, machines, networks, load
balancers, disks and roles that belong to this project.

### What differs between environments that run the same image?

The number of pods, the storage type, the way traffic comes in, and the data.
QA, staging and production run the same digest, so what was tested is what runs
in production. Testing in each one finds problems with everything around the
image.

### What is the biggest weakness, and what would you improve first?

The single database. It is copied every night, but the copies are in the same
cluster, so losing the cluster would lose both. In order:

1. **Copies outside the cluster,** for example in Amazon S3. Later, a managed
   database.
2. **Signed images:** sign with Cosign, and let the cluster accept only images
   that this pipeline built.
3. **A larger load test:** find out how many users the app can handle.
4. **Canary releases:** send a new version to a few users first, and roll back
   automatically if errors increase.

### Someone deleted all the tasks. Can you get them back?

Yes, up to the last copy. `scripts/backup.ps1 restore -File latest` puts it back
in one transaction, after saving the current state. Tasks added since that copy
are lost: normally at most one day of work. CI tests the restore on every pull
request, because a backup that was never restored may not work.
