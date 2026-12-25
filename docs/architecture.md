# Architecture

## From a code change to the cluster

```mermaid
flowchart TB
  dev[Developer] -->|feature branch| pr[Pull request to develop]
  subgraph github[GitHub]
    pr --> ci{{"CI: 7 required checks"}}
    ci -->|green, merged| develop[develop]
    develop -->|pull request, same checks| main[main]
    main -->|tag vX.Y.Z| gates{{All CI checks again}}
    gates --> approve{A person approves}
    approve --> ghcr[(GHCR image)]
    approve --> rel[GitHub release with SBOM]
    ghcr --> kind[Test on a throwaway cluster]
    kind --> deploy[deploy branch]
  end
  subgraph laptop[Kubernetes on Docker Desktop]
    argo[Argo CD]
    app[TaskFlow]
  end
  argo -->|checks every minute| deploy
  argo -->|applies| app
  app -.->|image pulled by digest| ghcr
```

The seven checks are unit tests, Gitleaks, Semgrep, pip-audit, the container
image (build, smoke test, Trivy, SBOM), a Kubernetes deployment test, and
Terraform with Checkov and Conftest.

A rollback uses the same path: after an approval, the rollback workflow puts an
earlier release back on the `deploy` branch, and Argo CD applies it.

That is the dev environment. The promotion workflow then takes a release through
QA, staging and production, which are described in the
[README](../README.md#four-environments).

## Inside the cluster

```mermaid
flowchart LR
  user[Browser or curl] -->|localhost:30080| svc[Service]
  subgraph ns[Namespace taskflow]
    svc --> pods["TaskFlow pods (2 to 6)"]
    hpa[Autoscaler] -->|CPU above 70%| pods
    pods -->|5432| pg[(PostgreSQL StatefulSet)]
    pg --- vol[(1 GiB volume)]
    cm[ConfigMap: host, database, user] --> pods
    sec[Secret: password] --> pods
  end
  subgraph mon[Namespace monitoring]
    prom[Prometheus] --> graf[Grafana dashboard]
    prom --> alerts[Alertmanager]
  end
  prom -->|/metrics every 15 s| pods
```

## What runs where

| Address | What | Started by |
| --- | --- | --- |
| `localhost:5000` | The app from Python, Docker or Compose | You, while developing |
| `localhost:5001` | The app in a container | Terraform |
| `localhost:30080` | The released app on Kubernetes | Argo CD |
| `localhost:30300` | Grafana | `install-monitoring.ps1` |
| `localhost:30880` | Argo CD | `install-argocd.ps1` |

## Main decisions

| Decision | Reason | Cost |
| --- | --- | --- |
| The image that was scanned is the one published; nothing is rebuilt | What was tested is exactly what runs | The image travels between jobs as an artifact |
| The cluster fetches releases (Argo CD) instead of GitHub pushing them | GitHub cannot reach a laptop, and no cluster password has to be stored in GitHub | One more component to run |
| No self-hosted runner | On a public repository, a pull request could run its own code on the laptop | The workflow cannot deploy to the laptop directly |
| Probes use `/health`, which ignores the database | A database outage must not make Kubernetes restart healthy pods | `/health/db` and an alert have to report the outage |
| Terraform manages a separate container, not the cluster | It matches the brief and shows the full life cycle without risk to the real app | Two ways to run the app |

## What it would still need for production

- A login, and HTTPS in front of the app
- Database copies stored outside the cluster, and a second database instance, or
  a managed database
- A cluster with more than one machine, and a network plugin that enforces the
  network policies
- An email or chat receiver for the alerts
- A second person to approve releases; here the author approves their own
