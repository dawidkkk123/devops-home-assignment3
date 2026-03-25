"""
Unit tests for payment-api (Flask).
Run: pytest tests/ -v
Gate 2 in the CI pipeline – must pass before the image is pushed.
The pipeline installs: pip install -r app/requirements.txt httpx pytest pytest-asyncio
These tests use Flask's built-in test client (no httpx/asyncio required).
"""
import os
import sys
import pytest
from unittest.mock import patch, MagicMock


@pytest.fixture
def client():
    """
    Flask test client with all GCP dependencies mocked so the suite runs
    in CI without any real credentials or network access.
    """
    # Remove cached module so patches apply cleanly on every test
    sys.modules.pop("main", None)

    with patch(
        "opentelemetry.exporter.cloud_trace.CloudTraceSpanExporter.__init__",
        return_value=None,
    ), patch(
        "opentelemetry.exporter.cloud_trace.CloudTraceSpanExporter.export",
        return_value=None,
    ), patch(
        "opentelemetry.sdk.trace.export.BatchSpanProcessor.__init__",
        return_value=None,
    ), patch(
        "opentelemetry.sdk.trace.export.BatchSpanProcessor.on_end",
    ), patch(
        "opentelemetry.instrumentation.flask.FlaskInstrumentor.instrument_app"
    ), patch(
        "main.secretmanager.SecretManagerServiceClient"
    ) as mock_sm:

        sm_inst = MagicMock()
        mock_sm.return_value = sm_inst
        mock_resp = MagicMock()
        mock_resp.payload.data = b"test-secret-value"
        sm_inst.access_secret_version.return_value = mock_resp

        import main as app_module

        app_module.app.config["TESTING"] = True
        app_module.app.config["_secret_attempted"] = False
        app_module._api_key = ""
        os.environ.pop("SECRET_NAME", None)

        with app_module.app.test_client() as c:
            yield c


def test_health(client):
    r = client.get("/health")
    assert r.status_code == 200
    assert r.get_json() == {"status": "ok"}


def test_index(client):
    r = client.get("/")
    assert r.status_code == 200
    data = r.get_json()
    assert data["service"] == "payment-api"
    assert data["version"] == "1.0.0"


def test_ready_no_secret_env(client):
    """Without SECRET_NAME set /ready must return 200."""
    r = client.get("/ready")
    assert r.status_code == 200
    assert r.get_json()["status"] == "ready"


def test_create_payment(client):
    r = client.post("/payments", json={"amount": 49.99})
    assert r.status_code == 200
    data = r.get_json()
    assert data["status"] == "accepted"
    assert data["amount"] == 49.99


def test_create_payment_zero(client):
    r = client.post("/payments", json={"amount": 0})
    assert r.status_code == 200
    assert r.get_json()["amount"] == 0


def test_create_payment_no_body(client):
    r = client.post("/payments", json={})
    assert r.status_code == 200
    assert r.get_json()["amount"] == 0