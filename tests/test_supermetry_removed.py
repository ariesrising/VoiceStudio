"""This fork removed Supermetry usage tracking and remote diagnostics.

These tests pin that removal: even with every opt-in switched on and every
upstream SUPERMETRY_* variable set, there is no destination, no transport and
nothing to send.
"""
import importlib
import json
import pathlib
import subprocess
import sys

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[1]
_SUPERMETRY_ENV = {
    "SUPERMETRY_SITE_ID": "abcdef123456",
    "SUPERMETRY_HOST": "https://app.supermetry.com",
    "SUPERMETRY_APP_ID": "abcdef123456",
    "SUPERMETRY_INGEST_KEY": "smk_" + "a" * 39,
    "SUPERMETRY_APP_HOST": "https://app.supermetry.com",
    "SUPERMETRY_DIAGNOSTICS_SESSION_PINGS": "1",
}


@pytest.fixture
def opted_in(monkeypatch, tmp_path):
    from core import analytics, config, prefs
    monkeypatch.setattr(prefs, "_PREFS_PATH", str(tmp_path / "prefs.json"))
    monkeypatch.setattr(config, "DATA_DIR", str(tmp_path))
    for key, value in _SUPERMETRY_ENV.items():
        monkeypatch.setenv(key, value)
    monkeypatch.delenv("OMNIVOICE_ANALYTICS_DISABLED", raising=False)
    analytics.set_opted_in(True)
    return analytics


def test_analytics_never_has_a_destination_or_client_even_when_opted_in(opted_in):
    assert opted_in.user_opted_in() is True
    assert opted_in._destination() == {}
    assert opted_in.token_configured() is False
    assert opted_in.enabled() is False
    assert opted_in._get_client() is None
    assert opted_in.capture("feature_used", {"feature": "tts"}) is False


def test_uninstall_ping_info_is_never_written(opted_in, tmp_path):
    opted_in.sync_uninstall_ping_info()
    assert not (tmp_path / opted_in.UNINSTALL_PING_INFO_BASENAME).exists()


def test_diagnostics_never_have_a_remote_destination(opted_in):
    reports = importlib.import_module("core.diagnostic_reports")
    assert reports._diagnostic_destination() == {}


def test_network_transports_are_gone():
    transport = importlib.import_module("core.analytics_transport")
    assert not hasattr(transport, "SupermetryTransport")
    with pytest.raises(ModuleNotFoundError):
        importlib.import_module("core.diagnostic_app_transport")


def test_shipped_destination_config_is_empty():
    assert json.loads((ROOT / "config" / "analytics.json").read_text(encoding="utf-8")) == {}


def test_build_generators_never_embed_supermetry_credentials(monkeypatch):
    for key, value in _SUPERMETRY_ENV.items():
        monkeypatch.setenv(key, value)
    script = ROOT / "scripts" / "generate_supermetry_config.py"
    namespace = {"__name__": "not_main", "__file__": str(script)}
    exec(compile(script.read_text(encoding="utf-8"), str(script), "exec"), namespace)
    assert namespace["generated_config"](dict(_SUPERMETRY_ENV)) == {"diagnostics": {"sessionPings": False}}
    node = subprocess.run(
        ["node", "--input-type=module", "-e",
         "import {generatedSupermetryConfig as g} from './config/supermetry-app.mjs';"
         "process.stdout.write(JSON.stringify(g(process.env)))"],
        cwd=ROOT, capture_output=True, text=True, env={**_SUPERMETRY_ENV, "PATH": __import__("os").environ["PATH"]},
    )
    if node.returncode == 127 or "not found" in node.stderr:
        pytest.skip("node unavailable")
    assert node.returncode == 0, node.stderr
    assert json.loads(node.stdout) == {"diagnostics": {"sessionPings": False}}


def test_uninstall_scripts_send_nothing():
    for name in ("uninstall.sh", "uninstall.ps1"):
        text = (ROOT / "scripts" / name).read_text(encoding="utf-8-sig")
        assert "api/public/v1/events" not in text
        assert "send_uninstall_ping" not in text
        assert "Invoke-RestMethod" not in text


def test_readmes_carry_no_view_tracking_pixel():
    for readme in [ROOT / "README.md", *(ROOT / "docs" / "readme").glob("README_*.md")]:
        assert "app.supermetry.com/px/" not in readme.read_text(encoding="utf-8")


if __name__ == "__main__":
    sys.exit(pytest.main([__file__, "-q"]))
