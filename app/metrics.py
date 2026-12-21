"""Prometheus metrics, served on /metrics."""
import time

from flask import Response, g, request
from prometheus_client import (
    CONTENT_TYPE_LATEST, CollectorRegistry, Counter, Gauge, Histogram,
    PlatformCollector, ProcessCollector, generate_latest)

from app.store import StoreUnavailable


def init_metrics(app, get_store, statuses):
    registry = CollectorRegistry()
    ProcessCollector(registry=registry)
    PlatformCollector(registry=registry)
    request_count = Counter(
        "taskflow_http_requests_total", "HTTP requests answered",
        ["method", "route", "status"], registry=registry)
    duration = Histogram(
        "taskflow_http_request_duration_seconds", "Time taken to answer a request",
        ["route"], registry=registry)
    store_up = Gauge(
        "taskflow_store_up", "1 if the task store answers, 0 if it does not",
        registry=registry)
    tasks = Gauge("taskflow_tasks", "Tasks by status", ["status"], registry=registry)

    @app.before_request
    def start_timer():
        g.started = time.perf_counter()

    @app.after_request
    def record(response):
        # The route pattern, not the path: /tasks/1 and /tasks/2 must not each
        # become a separate series, and neither must every random 404.
        route = request.url_rule.rule if request.url_rule else "unmatched"
        method = request.method if request.url_rule else "other"
        request_count.labels(method, route, response.status_code).inc()
        if "started" in g:
            duration.labels(route).observe(time.perf_counter() - g.started)
        return response

    @app.route("/metrics")
    def metrics():
        try:
            current = [task["status"] for task in get_store().list()]
            store_up.set(1)
            for status in statuses:
                tasks.labels(status).set(current.count(status))
        except StoreUnavailable:
            store_up.set(0)
            tasks.clear()
        return Response(generate_latest(registry), content_type=CONTENT_TYPE_LATEST)
