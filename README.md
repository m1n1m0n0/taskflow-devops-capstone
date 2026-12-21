# TaskFlow – Enterprise DevOps Automation Platform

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
pip install -r requirements.txt
python -m flask --app app.main run --host 0.0.0.0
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
| POST | `/tasks` | Create a task from `{"title": "..."}`; 400 if the title is missing |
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
| `develop` | Integration branch. Feature branches merge here first. |
| `feature/*` | One branch per change, merged into `develop` by pull request. |

## Progress

- [x] Phase 1 – Repository and branches
- [x] Phase 2 – Application and tests
- [ ] Phase 3 – GitHub Actions CI
- [ ] Phase 4 – Docker
- [ ] Phase 5 – Security checks
- [ ] Phase 6/7 – GHCR publishing
- [ ] Phase 8 – Kubernetes
- [ ] Phase 9 – Terraform
- [ ] Phase 10 – Monitoring

## Challenges and solutions

| Problem | Cause | Fix |
| --- | --- | --- |
| `test_home` failed with `jinja2.exceptions.TemplateNotFound: index.html` when the handout code was run unchanged | Flask looks for `templates/` next to the module that creates the app, here `app/templates/`. The handout puts `templates/` at the repo root. | `Flask(__name__, template_folder="../templates")` in `app/main.py` |
