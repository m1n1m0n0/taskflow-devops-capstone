# Troubleshooting

Start with what changed and what is not ready:

```powershell
kubectl get pods -n taskflow
kubectl get events -n taskflow --sort-by=.lastTimestamp
kubectl get application taskflow -n argocd
```

## Kubernetes

| What you see | Look at | Usual cause | Fix |
| --- | --- | --- | --- |
| `ImagePullBackOff`, `ErrImagePull` | `kubectl describe pod <pod> -n taskflow`, under Events | Wrong image name or tag, or a private package without a pull secret | Correct the tag, or roll back |
| `CrashLoopBackOff` | `kubectl logs <pod> -n taskflow --previous` | The app stops at startup | Fix the error in the log, or roll back |
| `Running` but `0/1` ready | `kubectl describe pod <pod> -n taskflow`: "Readiness probe failed" | Wrong probe path or port, or the app is still starting | Compare the probe with the app's `/health` |
| `CreateContainerConfigError` | Same command | The Secret `taskflow-db` is missing | `.\scripts\new-db-password.ps1` |
| `Pending` | Same command | Not enough CPU or memory, or the volume is not ready | Free resources; `kubectl get pvc -n taskflow` |
| The manifest is refused: "cannot unmarshal", "Invalid value" | The field named in the message | A typing mistake in the YAML | Check first with `kubectl apply --dry-run=server -f <file>` |
| The pod is refused: "violates PodSecurity" | The rule named in the message | The pod asks for root or extra rights | Add the security settings used in `deployment.yaml` |
| Task requests return 503 | `curl.exe http://localhost:30080/health/db` and `kubectl logs postgres-0 -n taskflow` | The database is down | `kubectl get pods -n taskflow`; the StatefulSet restarts it |
| Autoscaler shows `<unknown>` | `kubectl top pods -n taskflow` | metrics-server is missing or has just started | Wait a minute, or run `install-monitoring.ps1` |

## Restoring data

A rollback changes the app, not the data. To put deleted tasks back:

```powershell
.\scripts\backup.ps1 list
.\scripts\backup.ps1 restore -File latest
```

If no new copies appear, look at the last runs with
`kubectl get cronjobs,jobs -n taskflow`.

## Rolling back

**With Argo CD**, open
[TaskFlow Rollback](https://github.com/m1n1m0n0/taskflow-devops-capstone/actions/workflows/rollback.yml),
choose **Run workflow**, enter a version such as `v1.2.0` and approve it. Or from
a terminal:

```powershell
gh workflow run rollback.yml -f version=v1.2.0
```

It accepts every version Argo CD has deployed, so `v1.2.0` or later. Without
GitHub Actions, undo the last deployment by hand:

```powershell
git fetch origin
git switch deploy
git pull
git revert --no-edit HEAD
git push origin deploy
git switch develop
```

`kubectl rollout undo` does not last here, because Argo CD puts back what Git
says. **Without Argo CD**, use
`kubectl rollout undo deployment/taskflow -n taskflow`; `deploy.ps1` does this by
itself when a new version does not become ready.

## Argo CD

| What you see | Cause | Fix |
| --- | --- | --- |
| Unknown, "unable to resolve 'deploy'" | No release has created the branch yet | Release a version |
| Progressing for a long time | The new pods are not ready | Use the Kubernetes table above |
| A manual change disappears | Self-heal works as intended | Change it in Git and release |
| `exists and cannot be imported` while installing | Remains of an older Argo CD | Check that nothing uses them, then run the Helm command from `install-argocd.ps1` once with `--take-ownership --force-conflicts` |

## CI and releases

| What fails | Meaning | Fix |
| --- | --- | --- |
| Unit tests | The behaviour changed | Run `python -m pytest -v` locally |
| Secret scan | A secret is in the Git history, even if a later commit removed it | **Revoke the secret first**, then clean the history |
| Static analysis | Semgrep found a risky pattern | Fix it, or explain a false alarm next to the code |
| Dependency audit | A package has a known vulnerability | Upgrade to the version in the "Fix Versions" column |
| Container image | A HIGH or CRITICAL finding has a fix, or the smoke test failed | Update the package or the base image digest |
| Kubernetes | The app did not deploy, keep its data, scale or roll back | Read the "diagnostics" part of the log |
| Infrastructure | Terraform, Checkov or a project rule | `terraform fmt`, `terraform validate`, or read the rule named in the log |
| Rollback: "was never deployed" or "already the deployed version" | The version does not exist on `deploy`, or is running now | Choose one from the list in the log |
| "is already released" | Versions are never replaced | Use the next version number |
| The release waits | It needs your approval | Actions → the run → Review deployments |

## Docker, Compose and Terraform

| What you see | Fix |
| --- | --- |
| `port is already allocated` | `docker ps` shows what uses the port; stop that container |
| `set POSTGRES_PASSWORD in your shell first` | Set it as shown at the top of `compose.yaml` |
| `password authentication failed` with Compose | The volume keeps the password from its first start. Use the same one again |
| Terraform cannot connect to Docker | Start Docker Desktop |
