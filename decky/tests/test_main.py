"""Runs main.py's Plugin against a stand-in for Decky's `decky` module."""

import asyncio
import importlib
import logging
import os
import sys
import types

import pytest

HERE = os.path.dirname(__file__)
sys.path.insert(0, os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(HERE, "..", "py_modules"))

import stormglass_core as core  # noqa: E402
from test_core import RELEASE_JSON, make_wow, make_zip  # noqa: E402


@pytest.fixture
def plugin(tmp_path, monkeypatch):
    fake = types.ModuleType("decky")
    fake.DECKY_USER_HOME = str(tmp_path)
    fake.DECKY_PLUGIN_SETTINGS_DIR = str(tmp_path / "settings")
    fake.DECKY_PLUGIN_RUNTIME_DIR = str(tmp_path / "runtime")
    fake.DECKY_PLUGIN_VERSION = "0.1.0"
    fake.DECKY_PLUGIN_DIR = os.path.join(HERE, "..")
    fake.logger = logging.getLogger("decky-test")
    fake.emitted = []

    async def emit(event, *args):
        fake.emitted.append((event, args))
    fake.emit = emit
    monkeypatch.setitem(sys.modules, "decky", fake)

    zip_bytes = make_zip("0.2.0")

    def fetch(url, timeout=20):
        import json
        if url.endswith("/releases/latest"):
            return json.dumps(RELEASE_JSON).encode()
        return zip_bytes
    monkeypatch.setattr(core, "_get", fetch)
    monkeypatch.setattr(core.fetch_latest_release, "__defaults__", (fetch,))
    monkeypatch.setattr(core.download_and_install, "__defaults__", (fetch,))

    main = importlib.import_module("main")
    main = importlib.reload(main)
    return main.Plugin(), fake


def run(coro):
    return asyncio.run(coro)


def test_status_and_install(tmp_path, plugin):
    p, _ = plugin
    make_wow(tmp_path)
    status = run(p.get_status(True))
    assert status["latest"]["version"] == "0.2.0"
    assert len(status["targets"]) == 1
    assert status["targets"][0]["installed"] is None

    assert status["pluginUpdate"] is True  # plugin 0.1.0 < release 0.2.0

    result = run(p.install())
    assert result["ok"] and result["version"] == "0.2.0"
    assert run(p.get_status(False))["targets"][0]["installed"] == "0.2.0"


def test_auto_update_only_touches_installed_copies(tmp_path, plugin):
    p, fake = plugin
    make_wow(tmp_path, prefix="compatdata/1")
    make_wow(tmp_path, prefix="compatdata/2")
    targets = core.list_targets(str(tmp_path), core.Settings())
    old = targets[0]["path"]
    os.makedirs(os.path.join(old, "Stormglass"))
    with open(os.path.join(old, "Stormglass", "Stormglass.toc"), "w") as f:
        f.write("## Version: 0.1.0\n")

    run(p._main())
    after = {t["path"]: t["installed"] for t in core.list_targets(str(tmp_path), core.Settings())}
    assert after[old] == "0.2.0"
    assert after[targets[1]["path"]] is None
    assert fake.emitted == [("stormglass_updated", ("0.2.0",))]


def test_no_plugin_update_when_current(tmp_path, plugin):
    p, fake = plugin
    fake.DECKY_PLUGIN_VERSION = "0.2.0"
    assert run(p.get_status(True))["pluginUpdate"] is False


def test_auto_update_off(tmp_path, plugin):
    p, fake = plugin
    run(p.set_auto_update(False))
    run(p._main())
    assert fake.emitted == []


def test_custom_path_and_toggle(tmp_path, plugin):
    p, _ = plugin
    root = tmp_path / "Other/World of Warcraft"
    (root / "_forever_").mkdir(parents=True)
    assert run(p.add_custom_path(str(tmp_path / "missing")))["ok"] is False
    assert run(p.add_custom_path(str(root)))["ok"] is True
    t = run(p.get_status(False))["targets"][0]
    assert t["customSource"] == str(root)

    run(p.set_target_enabled(t["path"], False))
    assert run(p.install())["ok"] is False  # nothing enabled

    run(p.remove_custom_path(str(root)))
    assert run(p.get_status(False))["targets"] == []


def test_toggle_addon_from_decky(tmp_path, plugin):
    p, _ = plugin
    make_wow(tmp_path)
    run(p.get_status(True))
    run(p.install())
    assert run(p.set_addon_enabled(False))["ok"]
    assert run(p.get_status(False))["targets"][0]["addonState"] == "disabled"
    assert run(p.set_addon_enabled(True))["ok"]
    assert run(p.get_status(False))["targets"][0]["addonState"] == "enabled"


def test_any_addon_toggle(tmp_path, plugin):
    p, _ = plugin
    make_wow(tmp_path)
    addons = core.list_targets(str(tmp_path), core.Settings())[0]["path"]
    os.makedirs(os.path.join(addons, "Bagnon"))
    with open(os.path.join(addons, "Bagnon", "Bagnon_Mainline.toc"), "w") as f:
        f.write("## Title: |cff00ff00Bagnon|r\n## Version: 1.2\n")
    listed = run(p.get_status(False))["addons"]
    assert listed == [{"name": "Bagnon", "title": "Bagnon", "version": "1.2", "enabled": True}]
    assert run(p.set_any_addon_enabled("Bagnon", False))["ok"]
    assert run(p.get_status(False))["addons"][0]["enabled"] is False
    assert not os.path.exists(os.path.join(addons, "Bagnon"))
    assert run(p.set_any_addon_enabled("Bagnon", True))["ok"]
    assert os.path.isdir(os.path.join(addons, "Bagnon"))
