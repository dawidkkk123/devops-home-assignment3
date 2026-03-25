"""
Payment API stub for DevOps home assignment.
Exposes /health for liveness/readiness and a simple root endpoint.
Add tracing (e.g. OpenTelemetry) and Secret Manager access via Workload Identity as required.
"""
import os
import logging
import json
from flask import Flask, jsonify, request

from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.exporter.cloud_trace import CloudTraceSpanExporter
from opentelemetry.instrumentation.flask import FlaskInstrumentor
from opentelemetry.sdk.resources import Resource
from google.cloud import secretmanager


# Structured JSON logging – Cloud Logging parses severity natively
class JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        return json.dumps({
            "severity": record.levelname,
            "message": record.getMessage(),
            "logger": record.name,
        })


_handler = logging.StreamHandler()
_handler.setFormatter(JsonFormatter())
logging.basicConfig(level=logging.INFO, handlers=[_handler])
logger = logging.getLogger("payment-api")


def setup_tracing(application: Flask) -> None:
    """Configure OpenTelemetry to export spans to Cloud Trace."""
    resource = Resource.create({"service.name": "payment-api"})
    provider = TracerProvider(resource=resource)
    provider.add_span_processor(BatchSpanProcessor(CloudTraceSpanExporter()))
    trace.set_tracer_provider(provider)
    FlaskInstrumentor().instrument_app(application)


def read_secret(project_id: str, secret_name: str) -> str:
    """Read a secret value from Secret Manager via Workload Identity."""
    if not project_id or not secret_name:
        logger.warning("GCP_PROJECT_ID or SECRET_NAME not set; skipping")
        return ""
    client = secretmanager.SecretManagerServiceClient()
    name = f"projects/{project_id}/secrets/{secret_name}/versions/latest"
    response = client.access_secret_version(request={"name": name})
    return response.payload.data.decode("utf-8")


app = Flask(__name__)

# Loaded once at first request
_api_key: str = ""


@app.before_request
def _load_secret_once():
    global _api_key
    if _api_key == "" and not app.config.get("_secret_attempted"):
        app.config["_secret_attempted"] = True
        project_id  = os.environ.get("GCP_PROJECT_ID", "")
        secret_name = os.environ.get("SECRET_NAME", "")
        try:
            _api_key = read_secret(project_id, secret_name)
            if _api_key:
                logger.info("Secret loaded successfully")
        except Exception as exc:
            logger.error("Failed to load secret: %s", exc)


@app.route("/health")
def health():
    return {"status": "ok"}, 200


@app.route("/ready")
def ready():
    """Readiness probe – passes only after secret is loaded (or not required)."""
    if _api_key == "" and os.environ.get("SECRET_NAME"):
        return jsonify({"status": "not ready"}), 503
    return jsonify({"status": "ready"}), 200


@app.route("/")
def index():
    return {"service": "payment-api", "version": "1.0.0"}, 200


@app.route("/payments", methods=["POST"])
def create_payment():
    """Stub payment endpoint."""
    tracer = trace.get_tracer(__name__)
    with tracer.start_as_current_span("create_payment") as span:
        body = request.get_json(silent=True) or {}
        amount = body.get("amount", 0)
        span.set_attribute("payment.amount", amount)
        logger.info("Processing payment amount=%s", amount)
        return jsonify({"id": "pay_stub_001", "status": "accepted", "amount": amount}), 200


# Initialise tracing when module is loaded by gunicorn.
# Wrapped in try/except so local dev without GCP credentials still works.
try:
    setup_tracing(app)
except Exception as _exc:
    logger.warning("Tracing setup skipped: %s", _exc)


if __name__ == "__main__":
    port = int(os.environ.get("PORT", 8080))
    app.run(host="0.0.0.0", port=port)