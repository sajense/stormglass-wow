#!/usr/bin/env python3
"""Check that every WoW API Stormglass uses exists in a given game client.

Sources, both from github.com/Gethe/wow-ui-source (one branch per flavor):
  * Blizzard_APIDocumentationGenerated - the C API: global and namespaced
    functions, widget methods and events
  * Blizzard's own UI code (--ui-dir) - Lua-side API such as the Settings
    panel, mixins and named frames, which the generated docs don't cover

Checks:
  * globals listed in .luacheckrc's read_globals for the add-on. luacheck
    already fails if the code uses a global that isn't listed, so together
    the two guarantee every global exists in the client.
  * dotted calls on those globals, e.g. C_CVar.GetCVar or Settings.CreateSlider
  * method calls, e.g. frame:SetPoint or container:GetData
  * event names passed to RegisterEvent / SG:On
  * frame templates passed to CreateFrame (needs --ui-dir)
  * optionally, that the TOC lists the client's interface number

Code that only exists in WoW Forever (and is guarded in the add-on) is
marked with a "sg:forever-only" comment, on the line in the add-on or next
to the global in .luacheckrc, and is only checked against Forever.

Usage:
  python3 tools/check_api.py <api-docs-dir> [--ui-dir <Interface/AddOns>]
                             [--flavor NAME] [--client-version 1.60.1]
"""

import argparse
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADDON_DIR = os.path.join(ROOT, "addon", "Stormglass")
LUACHECKRC = os.path.join(ROOT, ".luacheckrc")

# Engine globals that exist in every client but appear in neither source.
CORE_GLOBALS = {"CreateFrame", "UIParent", "SlashCmdList", "Enum", "Constants"}

# Method calls on Stormglass's own tables, not WoW objects.
OWN_METHOD_RECEIVERS = {"SG", "M", "I", "O", "S", "T", "W", "module", "self"}

# Engine widget methods that the docs and UI source only ever call, never define.
ENGINE_METHODS = {"AddDoubleLine"}

# Lua string methods ("abc"):lower() etc.
STRING_METHODS = {"byte", "find", "format", "gmatch", "gsub", "len", "lower",
                  "match", "rep", "reverse", "sub", "upper"}


# --------------------------------------------------------------------------
# Reading Blizzard's sources
# --------------------------------------------------------------------------

def parse_docs(docs_dir):
    globals_, namespaced, methods, events = set(), set(), set(), set()
    for name in os.listdir(docs_dir):
        if not name.endswith(".lua"):
            continue
        with open(os.path.join(docs_dir, name), encoding="utf-8", errors="replace") as f:
            text = f.read()
        ns = re.search(r'^\s*Namespace\s*=\s*"([\w.]+)"', text, re.M)
        is_object = re.search(r'^\s*Type\s*=\s*"ScriptObject"', text, re.M)
        for fn in re.findall(r'Name\s*=\s*"(\w+)",\s*Type\s*=\s*"Function"', text):
            if ns:
                namespaced.add(f"{ns.group(1)}.{fn}")
            elif is_object:
                methods.add(fn)
            else:
                globals_.add(fn)
        events.update(re.findall(r'Type\s*=\s*"Event",\s*LiteralName\s*=\s*"(\w+)"', text))
    return globals_, namespaced, methods, events


def parse_ui(ui_dir):
    """Collect what Blizzard's Lua/XML UI code defines or calls."""
    ui = {"globals": set(), "dotted": set(), "methods": set()}
    if not ui_dir:
        return ui
    for dirpath, _, files in os.walk(ui_dir):
        if "APIDocumentationGenerated" in dirpath:
            continue
        for fname in files:
            path = os.path.join(dirpath, fname)
            if fname.endswith(".lua"):
                with open(path, encoding="utf-8", errors="replace") as f:
                    text = f.read()
                # top-level definitions: Foo = ..., function Foo(...)
                ui["globals"].update(re.findall(r"^(?:function\s+)?([A-Za-z_]\w*)\s*[=(]", text, re.M))
                # globals Blizzard calls bare (some C API is documented only
                # under a namespace but also exposed as a plain global)
                ui["globals"].update(re.findall(r"(?<![\w.:])([A-Z]\w*)\s*\(", text))
                # Foo.Bar = ..., function Foo.Bar(
                for a, b in re.findall(r"^\s*(?:function\s+)?([A-Za-z_]\w*)\.(\w+)\s*[=(]", text, re.M):
                    ui["dotted"].add(f"{a}.{b}")
                # mixin methods: function Mixin:Method(
                ui["methods"].update(re.findall(r"function\s+[\w.]+:(\w+)\s*\(", text))
                # methods added as fields: Foo.Bar = function(self
                ui["methods"].update(re.findall(r"\.(\w+)\s*=\s*function\s*\(\s*self\b", text))
                # tooltip setters generated from an accessor table
                # (TooltipDataHandler: SetSpellByID = "GetSpellByID", ...)
                # menu description methods generated from MenuUtil's
                # inserter table (root:CreateRadio(...), CreateButton, ...)
                if fname == "MenuUtil.lua":
                    ui["methods"].update(re.findall(r"^\s*(Create\w+)\s*=\s*MenuUtil\.", text, re.M))
                if "TooltipDataHandler" in fname:
                    ui["methods"].update(re.findall(r"^\s*(Set\w+)\s*=\s*\"Get\w+\"", text, re.M))
            elif fname.endswith(".xml"):
                with open(path, encoding="utf-8", errors="replace") as f:
                    ui["globals"].update(re.findall(r'\bname="([A-Za-z_]\w*)"', f.read()))
    return ui


FOREVER_ONLY = "sg:forever-only"


def read_globals_from_luacheckrc(flavor="forever"):
    with open(LUACHECKRC, encoding="utf-8") as f:
        text = f.read()
    block = re.search(r'files\["addon/Stormglass"\]\s*=\s*\{(.*?)\n\}', text, re.S)
    if not block:
        sys.exit("Could not find the addon/Stormglass section in .luacheckrc")
    rg = re.search(r"read_globals\s*=\s*\{(.*?)\}", block.group(1), re.S)
    names = []
    for line in (rg.group(1).splitlines() if rg else []):
        if FOREVER_ONLY in line and flavor != "forever":
            continue
        names += re.findall(r'"(\w+)"', line)
    return names


# --------------------------------------------------------------------------
# Reading Stormglass
# --------------------------------------------------------------------------

def strip_lua_comments(src):
    src = re.sub(r"--\[\[.*?\]\]", "", src, flags=re.S)
    return re.sub(r"--[^\n]*", "", src)


def scan_addon(api_globals, flavor="forever"):
    dotted, methods, events, own_methods = [], [], [], set()
    templates = []
    for name in sorted(os.listdir(ADDON_DIR)):
        if not name.endswith(".lua"):
            continue
        with open(os.path.join(ADDON_DIR, name), encoding="utf-8") as f:
            raw = f.read()
        own_methods.update(re.findall(r"function\s+[\w.]+:(\w+)", raw))
        if flavor != "forever":
            raw = "\n".join("" if FOREVER_ONLY in line else line for line in raw.splitlines())
        code = strip_lua_comments(raw)
        no_strings = re.sub(r'"(?:\\.|[^"\\])*"', '""', code)
        for lineno, line in enumerate(no_strings.splitlines(), 1):
            for g, fn in re.findall(r"(?<![\w.:])([A-Za-z_]\w*)\.(\w+)\s*\(", line):
                if g in api_globals:
                    dotted.append((f"{g}.{fn}", name, lineno))
            for recv, meth in re.findall(r"([\w.\]\)]+)\s*:\s*(\w+)\s*\(", line):
                if recv in OWN_METHOD_RECEIVERS:
                    continue
                methods.append((meth, recv, name, lineno))
        for lineno, line in enumerate(code.splitlines(), 1):
            for ev in re.findall(r'(?:RegisterEvent|:On)\(\s*"([A-Z0-9_]+)"', line):
                events.append((ev, name, lineno))
            # CreateFrame(type, name, parent, "Template")
            m = re.search(r'CreateFrame\(([^()]*(?:\([^()]*\))?[^()]*)\)', line)
            if m:
                args = [a.strip() for a in m.group(1).split(",")]
                if len(args) >= 4 and re.fullmatch(r'"\w+"', args[3]):
                    templates.append((args[3].strip('"'), name, lineno))
    return dotted, methods, events, own_methods, templates


# --------------------------------------------------------------------------
# TOC interface number
# --------------------------------------------------------------------------

def interface_number(version):
    """1.60.1 -> 16001, 12.1.7 -> 120107 (WoW's TOC numbering)."""
    m = re.search(r"(\d+)\.(\d+)\.(\d+)", version)
    if not m:
        return None
    major, minor, patch = map(int, m.groups())
    return major * 10000 + minor * 100 + patch


def check_toc_interface(version, flavor):
    wanted = interface_number(version)
    if wanted is None:
        print(f"warning: could not read a version from '{version}', skipping TOC check")
        return None
    with open(os.path.join(ADDON_DIR, "Stormglass.toc"), encoding="utf-8") as f:
        m = re.search(r"^## Interface:\s*(.+)$", f.read(), re.M)
    listed = {int(x) for x in re.findall(r"\d+", m.group(1))} if m else set()
    if wanted not in listed:
        return (f"Stormglass.toc ## Interface lists {sorted(listed)}, but {flavor} is now "
                f"{version} ({wanted}). Add {wanted} or WoW will mark Stormglass out of date.")
    return None


# --------------------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("docs_dir")
    ap.add_argument("--ui-dir")
    ap.add_argument("--flavor", default="client")
    ap.add_argument("--client-version",
                    help="Game version like 1.60.1; checks the TOC lists its interface number")
    args = ap.parse_args()

    doc_globals, namespaced, doc_methods, events = parse_docs(args.docs_dir)
    if not namespaced:
        sys.exit(f"No API docs found in {args.docs_dir}")
    namespaces = {n.split(".")[0] for n in namespaced}
    ui = parse_ui(args.ui_dir)

    problems = []
    flavor = args.flavor

    read_globals = read_globals_from_luacheckrc(flavor)
    for g in read_globals:
        if not (g in CORE_GLOBALS or g in doc_globals or g in namespaces or g in ui["globals"]):
            problems.append(f".luacheckrc read_global '{g}' not found in {flavor}")

    dotted, methods, used_events, own_methods, templates = scan_addon(set(read_globals), flavor)
    for full, file, line in dotted:
        if full not in namespaced and full not in ui["dotted"]:
            problems.append(f"{file}:{line}: {full}() not found in {flavor}")

    known_methods = doc_methods | ui["methods"] | own_methods | STRING_METHODS | ENGINE_METHODS
    for meth, recv, file, line in methods:
        if meth not in known_methods:
            problems.append(f"{file}:{line}: method {recv}:{meth}() not found in {flavor}")

    for ev, file, line in used_events:
        if ev not in events:
            problems.append(f"{file}:{line}: event {ev} not found in {flavor}")

    if args.ui_dir:
        for tpl, file, line in templates:
            if tpl not in ui["globals"]:
                problems.append(f"{file}:{line}: template {tpl} not found in {flavor}")

    if args.client_version:
        problem = check_toc_interface(args.client_version, flavor)
        if problem:
            problems.append(problem)

    checked = (len(read_globals) + len(dotted) + len(methods) + len(used_events)
               + (len(templates) if args.ui_dir else 0))
    if problems:
        print(f"{flavor}: {len(problems)} problem(s)")
        for p in problems:
            print("  " + p)
        sys.exit(1)
    print(f"{flavor}: all {checked} API uses found")


if __name__ == "__main__":
    main()
