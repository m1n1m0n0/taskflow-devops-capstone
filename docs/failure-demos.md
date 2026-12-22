# Failure demos

The brief lists eight failures. One script shows each of them and one extra, how
it is detected and how it is fixed:

```powershell
.\scripts\failure-demo.ps1 wrong-tag
.\scripts\failure-demo.ps1 wrong-tag -Fix
```

| Failure | Command | Detected by | Response |
| --- | --- | --- | --- |
| Unit test fails | `unit-test` | pytest: `assert 'broken' == 'healthy'` | Fix the code |
| Secret committed | `secret` | Gitleaks, even though a later commit deleted it | Revoke the secret, then remove it from the history |
| Vulnerable dependency | `dependency` | pip-audit: Flask 3.1.0 | Upgrade to the fixed version |
| Image vulnerability | `image` | Trivy: two HIGH findings in pip's tools | Remove what the app does not need |
| Project rule broken (extra) | `policy` | Conftest: `must set runAsNonRoot` | Correct the manifest |
| Invalid Kubernetes YAML | `invalid-yaml` | The API server: `cannot unmarshal string` | Correct the field; dry-run first |
| Container crashes | `crash` | `CrashLoopBackOff`, then `kubectl logs --previous` | Roll back, fix the start command |
| Wrong image tag | `wrong-tag` | `ImagePullBackOff`, then the pod's events | Roll back, correct the tag |
| Health endpoint fails | `health` | `Running` but `0/1` ready, "statuscode: 404" | Correct the probe path |

- The first six fix themselves in the same run: the tool runs again on the real
  project and passes. The last three wait for `-Fix`, so there is time to
  investigate.
- The last three run in the namespace `taskflow-demo`, so the real app and Argo
  CD are not affected. Remove it with `.\scripts\failure-demo.ps1 -Cleanup`.
- In each of them the old pod keeps serving. That is `maxUnavailable: 0` at work.

## The same failure in the real pipeline

This opens a pull request that must not be merged:

```powershell
git fetch origin
git switch -c demo/broken-test origin/develop
(Get-Content app/main.py -Raw).Replace('"healthy"', '"broken"') | Set-Content app/main.py -NoNewline
git commit -am "Demo: break the health endpoint"
git push -u origin demo/broken-test
gh pr create --base develop --title "Demo: broken health check" --body "Shows CI blocking a bad change. Do not merge."
gh pr checks --watch
```

"Unit tests" turns red and GitHub refuses the merge. To clean up:

```powershell
gh pr close demo/broken-test --delete-branch
```

[PR #4](https://github.com/m1n1m0n0/taskflow-devops-capstone/pull/4) is a real
example, with the [failed run](https://github.com/m1n1m0n0/taskflow-devops-capstone/actions/runs/50892465611)
and the fix that followed.
