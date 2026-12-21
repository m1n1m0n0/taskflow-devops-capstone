import os

from flask import Flask, jsonify, render_template, request

# templates/ sits at the repo root, not inside app/, so tell Flask where it is
app = Flask(__name__, template_folder="../templates")

tasks = [
    {"id": 1, "title": "Learn Docker", "status": "Pending"},
    {"id": 2, "title": "Learn GitHub Actions", "status": "Completed"}
]


@app.route("/")
def home():
    return render_template("index.html", tasks=tasks)


@app.route("/health")
def health():
    return jsonify({
        "status": "healthy",
        "application": "TaskFlow"
    }), 200


@app.route("/tasks", methods=["GET"])
def get_tasks():
    return jsonify(tasks)


@app.route("/tasks", methods=["POST"])
def create_task():
    data = request.get_json(silent=True) or {}
    title = data.get("title").strip()
    if not title:
        return jsonify({"error": "Title is required"}), 400

    task = {
        "id": max([t["id"] for t in tasks], default=0) + 1,
        "title": title,
        "status": "Pending"
    }
    tasks.append(task)
    return jsonify(task), 201


VALID_STATUSES = ("Pending", "In Progress", "Completed")


def find_task(task_id):
    return next((t for t in tasks if t["id"] == task_id), None)


@app.route("/tasks/<int:task_id>", methods=["GET"])
def get_task(task_id):
    task = find_task(task_id)
    if task is None:
        return jsonify({"error": "Task not found"}), 404
    return jsonify(task)


@app.route("/tasks/<int:task_id>", methods=["PUT"])
def update_task(task_id):
    task = find_task(task_id)
    if task is None:
        return jsonify({"error": "Task not found"}), 404

    data = request.get_json(silent=True) or {}
    if "title" not in data and "status" not in data:
        return jsonify({"error": "Send a title, a status, or both"}), 400
    if "title" in data and not str(data["title"]).strip():
        return jsonify({"error": "Title cannot be empty"}), 400
    if "status" in data and data["status"] not in VALID_STATUSES:
        return jsonify({
            "error": "Invalid status",
            "allowed": list(VALID_STATUSES)
        }), 400

    if "title" in data:
        task["title"] = str(data["title"]).strip()
    if "status" in data:
        task["status"] = data["status"]
    return jsonify(task), 200


@app.route("/tasks/<int:task_id>", methods=["DELETE"])
def delete_task(task_id):
    global tasks
    existing = [t for t in tasks if t["id"] == task_id]
    if not existing:
        return jsonify({"error": "Task not found"}), 404

    tasks = [t for t in tasks if t["id"] != task_id]
    return jsonify({"message": "Task deleted"}), 200


if __name__ == "__main__":
    # Semgrep finding avoid_app_run_with_bad_host: binding 0.0.0.0 exposes the
    # dev server on every network interface. Default to localhost; a container
    # (or anyone who needs it) must opt in explicitly with TASKFLOW_HOST=0.0.0.0.
    app.run(host=os.environ.get("TASKFLOW_HOST", "127.0.0.1"), port=5000)
