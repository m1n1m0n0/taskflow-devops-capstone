import os

import pytest
from app import main
from app.main import app
from app.store import MemoryStore, PostgresStore, StoreUnavailable


@pytest.fixture
def client():
    app.config["TESTING"] = True
    with app.test_client() as client:
        yield client


def test_home(client):
    response = client.get("/")
    assert response.status_code == 200


def test_health(client):
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json["status"] == "healthy"


def test_get_tasks(client):
    response = client.get("/tasks")
    assert response.status_code == 200


def test_create_task(client):
    response = client.post("/tasks", json={"title": "Learn Kubernetes"})
    assert response.status_code == 201


def test_create_task_without_title(client):
    response = client.post("/tasks", json={})
    assert response.status_code == 400


def test_delete_missing_task(client):
    response = client.delete("/tasks/9999")
    assert response.status_code == 404


# --- feature/task-management: read and update a single task ---

def new_task(client, title="Write the runbook"):
    return client.post("/tasks", json={"title": title}).json["id"]


def test_get_single_task(client):
    task_id = new_task(client)
    response = client.get(f"/tasks/{task_id}")
    assert response.status_code == 200
    assert response.json["title"] == "Write the runbook"


def test_get_missing_task(client):
    response = client.get("/tasks/9999")
    assert response.status_code == 404


def test_update_task_status(client):
    task_id = new_task(client)
    response = client.put(f"/tasks/{task_id}", json={"status": "In Progress"})
    assert response.status_code == 200
    assert response.json["status"] == "In Progress"
    assert client.get(f"/tasks/{task_id}").json["status"] == "In Progress"


def test_update_task_title(client):
    task_id = new_task(client)
    response = client.put(f"/tasks/{task_id}", json={"title": "  Renamed  "})
    assert response.status_code == 200
    assert response.json["title"] == "Renamed"


def test_update_rejects_unknown_status(client):
    task_id = new_task(client)
    response = client.put(f"/tasks/{task_id}", json={"status": "Done-ish"})
    assert response.status_code == 400
    assert "Completed" in response.json["allowed"]


def test_update_rejects_empty_body(client):
    task_id = new_task(client)
    response = client.put(f"/tasks/{task_id}", json={})
    assert response.status_code == 400


def test_update_missing_task(client):
    response = client.put("/tasks/9999", json={"status": "Completed"})
    assert response.status_code == 404


def test_delete_existing_task(client):
    task_id = new_task(client)
    assert client.delete(f"/tasks/{task_id}").status_code == 200
    assert client.get(f"/tasks/{task_id}").status_code == 404


def test_create_rejects_blank_title(client):
    response = client.post("/tasks", json={"title": "   "})
    assert response.status_code == 400


def test_create_trims_title(client):
    response = client.post("/tasks", json={"title": "  Trim me  "})
    assert response.status_code == 201
    assert response.json["title"] == "Trim me"


@pytest.mark.parametrize("body", [{"title": None}, {"title": 123}, ["title"], "title"])
def test_create_rejects_malformed_body(client, body):
    response = client.post("/tasks", json=body)
    assert response.status_code == 400


@pytest.mark.parametrize("body", [{"title": None}, {"title": 123}, ["title"], "title"])
def test_update_rejects_malformed_body(client, body):
    task_id = new_task(client)
    response = client.put(f"/tasks/{task_id}", json=body)
    assert response.status_code == 400


# --- storage: the same suite runs in memory and against PostgreSQL ---

def test_expected_store_is_in_use(client):
    expected = "postgresql" if os.environ.get("DATABASE_URL") else "memory"
    response = client.get("/health/db")
    assert response.status_code == 200
    assert response.json["store"] == expected


def test_ids_are_not_reused(client):
    first = new_task(client)
    client.delete(f"/tasks/{first}")
    assert new_task(client) > first


def test_memory_store_forgets_after_restart():
    MemoryStore().create("Lost")
    assert "Lost" not in [t["title"] for t in MemoryStore().list()]


@pytest.mark.skipif(not os.environ.get("DATABASE_URL"), reason="needs PostgreSQL")
def test_postgres_keeps_tasks_after_restart(client):
    task_id = new_task(client, "Survives a restart")
    restarted = PostgresStore(os.environ["DATABASE_URL"])
    try:
        assert restarted.get(task_id)["title"] == "Survives a restart"
        assert restarted.list() == main.store.list()
    finally:
        restarted.close()


def test_titles_are_data_not_sql(client):
    title = "x'); DROP TABLE tasks; --"
    task_id = new_task(client, title)
    assert client.get(f"/tasks/{task_id}").json["title"] == title


def test_database_outage_returns_503_but_app_stays_alive(client, monkeypatch):
    store = PostgresStore("postgresql://nobody@127.0.0.1:1/none", timeout=1)
    monkeypatch.setattr(main, "store", store)
    try:
        with pytest.raises(StoreUnavailable):
            store.ping()
        assert client.get("/tasks").status_code == 503
        assert client.get("/health/db").status_code == 503
        assert client.get("/health").status_code == 200
    finally:
        store.close()


# --- metrics ---

def metric(client, name):
    for line in client.get("/metrics").text.splitlines():
        if line.startswith(name + " "):
            return float(line.rsplit(" ", 1)[1])
    return 0.0


def test_metrics_count_requests_by_route(client):
    name = 'taskflow_http_requests_total{method="GET",route="/tasks/<int:task_id>",status="404"}'
    before = metric(client, name)
    client.get("/tasks/9998")
    client.get("/tasks/9999")
    assert metric(client, name) == before + 2


def test_unknown_paths_share_one_series(client):
    client.get("/no-such-page-1")
    client.get("/no-such-page-2")
    text = client.get("/metrics").text
    assert "no-such-page" not in text
    assert 'route="unmatched"' in text


def test_metrics_do_not_reveal_python_version(client):
    assert "python_info" not in client.get("/metrics").text


def test_metrics_report_tasks_and_store(client):
    new_task(client)
    assert metric(client, "taskflow_store_up") == 1
    assert metric(client, 'taskflow_tasks{status="Pending"}') >= 1


def test_metrics_still_answer_when_database_is_down(client, monkeypatch):
    store = PostgresStore("postgresql://nobody@127.0.0.1:1/none", timeout=1)
    monkeypatch.setattr(main, "store", store)
    try:
        assert client.get("/metrics").status_code == 200
        assert metric(client, "taskflow_store_up") == 0
    finally:
        store.close()


# --- feature/task-progress: progress line on the home page ---

def test_home_shows_progress(client):
    task_id = new_task(client, "Release v1.2.2")
    tasks = client.get("/tasks").json
    done = sum(task["status"] == "Completed" for task in tasks)
    assert f"{done} of {len(tasks)} tasks completed" in client.get("/").text

    client.put(f"/tasks/{task_id}", json={"status": "Completed"})
    assert f"{done + 1} of {len(tasks)} tasks completed" in client.get("/").text
