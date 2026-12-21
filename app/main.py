import os

from flask import Flask, jsonify, render_template, request

from app.metrics import init_metrics
from app.store import StoreUnavailable, create_store

# templates/ sits at the repo root, not inside app/, so tell Flask where it is
app = Flask(__name__, template_folder="../templates")

store = create_store()

VALID_STATUSES = ("Pending", "In Progress", "Completed")
NOT_FOUND = ({"error": "Task not found"}, 404)

init_metrics(app, lambda: store, VALID_STATUSES)


@app.errorhandler(StoreUnavailable)
def store_unavailable(error):
    app.logger.error("Task store unavailable: %s", error.__cause__ or error)
    return jsonify({"error": str(error)}), 503


def json_body():
    """Return the request's JSON object, or {} if it is missing or not an object."""
    data = request.get_json(silent=True)
    return data if isinstance(data, dict) else {}


def clean_title(value):
    """Return the trimmed title, or "" if it is missing, blank or not a string."""
    return value.strip() if isinstance(value, str) else ""


@app.route("/")
def home():
    return render_template("index.html", tasks=store.list())


@app.route("/health")
def health():
    return jsonify({
        "status": "healthy",
        "application": "TaskFlow"
    }), 200


# Separate from /health on purpose. If a liveness probe checked the database, a
# database outage would make Kubernetes restart every healthy pod for nothing.
@app.route("/health/db")
def health_db():
    store.ping()
    return jsonify({"status": "healthy", "store": store.name}), 200


@app.route("/tasks", methods=["GET"])
def get_tasks():
    return jsonify(store.list())


@app.route("/tasks", methods=["POST"])
def create_task():
    data = json_body()
    title = clean_title(data.get("title"))
    if not title:
        return jsonify({"error": "Title is required"}), 400

    return jsonify(store.create(title)), 201


@app.route("/tasks/<int:task_id>", methods=["GET"])
def get_task(task_id):
    task = store.get(task_id)
    return jsonify(task) if task else NOT_FOUND


@app.route("/tasks/<int:task_id>", methods=["PUT"])
def update_task(task_id):
    if store.get(task_id) is None:
        return NOT_FOUND

    data = json_body()
    if "title" not in data and "status" not in data:
        return jsonify({"error": "Send a title, a status, or both"}), 400
    if "title" in data and not clean_title(data["title"]):
        return jsonify({"error": "Title must be non-empty text"}), 400
    if "status" in data and data["status"] not in VALID_STATUSES:
        return jsonify({
            "error": "Invalid status",
            "allowed": list(VALID_STATUSES)
        }), 400

    task = store.update(
        task_id, title=clean_title(data.get("title")) or None, status=data.get("status"))
    return jsonify(task) if task else NOT_FOUND


@app.route("/tasks/<int:task_id>", methods=["DELETE"])
def delete_task(task_id):
    if not store.delete(task_id):
        return NOT_FOUND
    return jsonify({"message": "Task deleted"}), 200


if __name__ == "__main__":
    # Semgrep finding avoid_app_run_with_bad_host: binding 0.0.0.0 exposes the
    # dev server on every network interface. Default to localhost; a container
    # (or anyone who needs it) must opt in explicitly with TASKFLOW_HOST=0.0.0.0.
    app.run(host=os.environ.get("TASKFLOW_HOST", "127.0.0.1"), port=5000)
