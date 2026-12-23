#!/usr/bin/env python3
"""Add the tmux tab hooks to Claude Code's settings (docs/configs.md, tmux): each event runs tmux-claude.sh (.cmd on
Windows), which marks the tab. Other hooks and settings stay; running it again changes nothing.
Usage: claude-tmux-hooks.py [settings.json ...]   (default ~/.claude/settings.json)"""
import json
import os
import shutil
import sys

HOOKS = os.path.join(os.path.expanduser("~"), ".claude", "hooks")
EVENTS = [  # event, matcher, state
    ("UserPromptSubmit", None, "working"),
    ("PostToolUse", None, "working"),
    ("PreToolUse", "AskUserQuestion|ExitPlanMode", "waiting"),
    ("PermissionRequest", None, "waiting"),
    ("StopFailure", None, "waiting"),
    ("Notification", "idle_prompt", "done"),
    ("Stop", None, "done"),
    ("SessionStart", "startup|resume|clear", "clear"),
    ("SessionEnd", None, "clear"),
]


def group(event, matcher, state):
    if os.name == "nt":
        run = {"command": "cmd", "args": ["/d", "/c", os.path.join(HOOKS, "tmux-claude.cmd"), state]}
    else:
        run = {"command": os.path.join(HOOKS, "tmux-claude.sh"), "args": [state]}
    hook = {"type": "command", **run, "timeout": 5}
    if event == "PostToolUse":
        hook["async"] = True  # runs after every tool: never make Claude wait for it
    return {**({"matcher": matcher} if matcher else {}), "hooks": [hook]}


def update(path):
    path = os.path.realpath(os.path.expanduser(path))  # a linked settings file stays a link
    settings = {}
    if os.path.exists(path):
        with open(path, encoding="utf-8-sig") as f:
            settings = json.load(f)
    before = json.dumps(settings)
    hooks = settings.setdefault("hooks", {})
    for event, matcher, state in EVENTS:
        kept = [g for g in hooks.get(event, []) if "tmux-claude" not in json.dumps(g)]
        hooks[event] = [*kept, group(event, matcher, state)]
    if json.dumps(settings) == before:
        print("unchanged", path)
        return
    os.makedirs(os.path.dirname(path), exist_ok=True)
    new = path + ".new"
    with open(new, "w", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(settings, indent=2, ensure_ascii=False) + "\n")
    if os.path.exists(path):
        shutil.copy2(path, path + ".bak-tmux-claude")
        shutil.copymode(path, new)
    os.replace(new, path)
    print("updated", path)


for p in sys.argv[1:] or ["~/.claude/settings.json"]:
    update(p)
