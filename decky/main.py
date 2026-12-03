import asyncio
import os
import time

import decky  # provided by Decky Loader at runtime

import stormglass_core as core

SETTINGS_FILE = os.path.join(decky.DECKY_PLUGIN_SETTINGS_DIR, "settings.json")


class Plugin:
    def __init__(self):
        self.latest = None
        self.last_error = None
        self.just_updated = None
        self._roots = None
        self._roots_at = 0.0

    # ---- helpers ---------------------------------------------------------

    def _settings(self) -> core.Settings:
        return core.Settings.load(SETTINGS_FILE)

    # Searching the disks for WoW (SD card included) is the slow part, so
    # the result is reused for a minute; "check for updates" searches again.
    ROOTS_TTL = 60

    def _targets(self, settings=None, rescan=False):
        settings = settings or self._settings()
        now = time.monotonic()
        if rescan or self._roots is None or now - self._roots_at > self.ROOTS_TTL:
            self._roots = core.find_wow_roots(decky.DECKY_USER_HOME)
            self._roots_at = now
        return core.list_targets(decky.DECKY_USER_HOME, settings, self._roots)

    async def _refresh_latest(self):
        settings = self._settings()
        try:
            self.latest = await asyncio.to_thread(core.fetch_latest_release, settings.repo)
            self.last_error = None if self.latest else (
                f"No release with {core.ASSET_NAME} found in {settings.repo}")
        except Exception as e:  # network errors, rate limits, bad JSON
            decky.logger.warning(f"Release check failed: {e}")
            self.last_error = f"Could not check for updates: {e}"
        return self.latest

    async def _install(self, paths):
        if not self.latest:
            await self._refresh_latest()
        if not self.latest:
            return {"ok": False, "error": self.last_error, "results": []}
        if not paths:
            return {"ok": False, "error": "No WoW folder selected", "results": []}
        try:
            results = await asyncio.to_thread(
                core.download_and_install, self.latest, paths,
                os.path.join(decky.DECKY_PLUGIN_RUNTIME_DIR, "tmp"))
        except Exception as e:
            decky.logger.error(f"Install failed: {e}")
            return {"ok": False, "error": str(e), "results": []}
        ok = all(r["ok"] for r in results)
        decky.logger.info(f"Installed {self.latest['version']}: {results}")
        return {"ok": ok, "error": None if ok else "Some folders failed",
                "results": results, "version": self.latest["version"]}

    # ---- called from the frontend ----------------------------------------

    async def get_status(self, refresh: bool = False):
        if refresh or self.latest is None:
            await self._refresh_latest()
        # Disk work runs off the event loop so other Decky plugins stay snappy.
        return await asyncio.to_thread(self._status, refresh)

    def _status(self, rescan: bool):
        settings = self._settings()
        targets = self._targets(settings, rescan=rescan)
        return {
            "repo": settings.repo,
            "autoUpdate": settings.auto_update,
            "latest": self.latest,
            "error": self.last_error,
            "targets": targets,
            "pluginVersion": decky.DECKY_PLUGIN_VERSION,
            "pluginUpdate": bool(
                self.latest and self.latest.get("pluginUrl")
                and core.is_newer(self.latest["version"], decky.DECKY_PLUGIN_VERSION)),
            "justUpdated": self.just_updated,
            "addons": self._addons(settings, targets),
        }

    def _addons(self, settings=None, targets=None):
        """Add-ons across all WoW folders, merged by name."""
        merged = {}
        for t in (targets if targets is not None else self._targets(settings)):
            for a in core.list_addons(t["path"]):
                entry = merged.setdefault(a["name"], dict(a, enabled=False))
                entry["enabled"] = entry["enabled"] or a["enabled"]
        return sorted(merged.values(), key=lambda a: a["title"].lower())

    async def set_any_addon_enabled(self, name: str, enabled: bool):
        """Turn any WoW add-on on or off in every folder it's in."""
        ok = True
        for t in await asyncio.to_thread(self._targets):
            if core.addon_state(t["path"], name) == "missing":
                continue
            try:
                await asyncio.to_thread(core.set_addon_enabled, t["path"], bool(enabled), name)
            except (OSError, ValueError) as e:
                decky.logger.error(f"Could not change {name} in {t['path']}: {e}")
                ok = False
        return {"ok": ok}

    async def install(self):
        paths = [t["path"] for t in await asyncio.to_thread(self._targets) if t["enabled"]]
        return await self._install(paths)

    async def set_addon_enabled(self, enabled: bool):
        """Turn the WoW add-on on or off in every folder it's installed in."""
        results = []
        for t in await asyncio.to_thread(self._targets):
            if t["addonState"] == "missing":
                continue
            try:
                state = await asyncio.to_thread(core.set_addon_enabled, t["path"], bool(enabled))
                results.append({"path": t["path"], "ok": True, "state": state})
            except OSError as e:
                decky.logger.error(f"Could not change {t['path']}: {e}")
                results.append({"path": t["path"], "ok": False, "error": str(e)})
        return {"ok": all(r["ok"] for r in results), "results": results}

    async def set_auto_update(self, enabled: bool):
        s = self._settings()
        s.auto_update = bool(enabled)
        s.save(SETTINGS_FILE)
        return s.auto_update

    async def set_target_enabled(self, path: str, enabled: bool):
        s = self._settings()
        if enabled and path in s.disabled_targets:
            s.disabled_targets.remove(path)
        elif not enabled and path not in s.disabled_targets:
            s.disabled_targets.append(path)
        s.save(SETTINGS_FILE)
        return True

    async def add_custom_path(self, path: str):
        found = core.resolve_addons_dir(path)
        if not found:
            return {"ok": False, "error":
                    "No _retail_ or _forever_ folder found there. Point at the "
                    "World of Warcraft folder, a _retail_/_forever_ folder, or AddOns."}
        s = self._settings()
        if path not in s.custom_paths:
            s.custom_paths.append(path)
            s.save(SETTINGS_FILE)
        self._roots = None
        return {"ok": True, "error": None}

    async def remove_custom_path(self, path: str):
        s = self._settings()
        if path in s.custom_paths:
            s.custom_paths.remove(path)
            s.save(SETTINGS_FILE)
        return True

    # ---- lifecycle --------------------------------------------------------

    async def _main(self):
        decky.logger.info("Stormglass installer loaded")
        settings = self._settings()
        if not settings.auto_update:
            return
        # Wi-Fi may not be up yet right after boot, so retry a few times.
        for _ in range(5):
            await self._refresh_latest()
            if self.latest:
                break
            await asyncio.sleep(30)
        if not self.latest:
            return
        # Only update folders that already have Stormglass; fresh installs are
        # always the user's choice.
        stale = [t["path"] for t in await asyncio.to_thread(self._targets, settings)
                 if t["enabled"] and t["installed"]
                 and core.is_newer(self.latest["version"], t["installed"])]
        if stale:
            result = await self._install(stale)
            if result["ok"]:
                self.just_updated = self.latest["version"]
                await decky.emit("stormglass_updated", self.latest["version"])

    async def _unload(self):
        pass

    async def _uninstall(self):
        pass
