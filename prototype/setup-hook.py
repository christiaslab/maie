"""Install or remove project-local Maie hooks without changing unrelated settings."""
import argparse
import copy
import json
import os
from pathlib import Path
import shlex
import tempfile

HELPER = Path(__file__).resolve().parent / ".build" / "maie-hook"
MAX_SETTINGS_BYTES = 1_000_000


def _read_settings(project):
    project = Path(project).expanduser().resolve()
    if not project.is_dir():
        raise ValueError("The target project must be an existing directory.")
    folder = project / ".claude"
    settings = folder / "settings.local.json"
    if folder.is_symlink() or settings.is_symlink():
        raise ValueError("Refusing to replace linked Claude settings.")
    if settings.exists() and not settings.is_file():
        raise ValueError("Claude settings must be a regular JSON file.")
    original = None
    if settings.exists():
        with settings.open("rb") as handle:
            original = handle.read(MAX_SETTINGS_BYTES + 1)
        if len(original) > MAX_SETTINGS_BYTES:
            raise ValueError("Claude settings exceed the setup size limit.")
    data = {} if original is None else json.loads(original)
    if not isinstance(data, dict):
        raise ValueError("Claude settings must contain a JSON object.")
    return project, folder, settings, original, data


def _write_settings(folder, settings, original, data):
    if len((json.dumps(data, indent=2, ensure_ascii=True) + "\n").encode()) > MAX_SETTINGS_BYTES:
        raise ValueError("The updated settings would exceed the setup size limit.")
    folder.mkdir(mode=0o700, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=folder,
                                         prefix=".maie-settings-", delete=False) as handle:
            temporary = Path(handle.name)
            json.dump(data, handle, indent=2, ensure_ascii=True)
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        if folder.is_symlink() or settings.is_symlink():
            raise ValueError("Claude settings changed during setup; retry after reviewing them.")
        current = settings.read_bytes() if settings.exists() else None
        if current != original:
            raise ValueError("Claude settings changed during setup; retry after reviewing them.")
        temporary.replace(settings)
    finally:
        if temporary is not None and temporary.exists():
            temporary.unlink()


def configure(project, helper=HELPER, apply=False):
    helper = Path(helper).resolve()
    if not helper.is_file() or not os.access(helper, os.X_OK):
        raise ValueError("Build Maie first; the executable hook helper is missing.")
    _, folder, settings, original, data = _read_settings(project)
    before = copy.deepcopy(data)
    hooks = data.setdefault("hooks", {})
    if not isinstance(hooks, dict):
        raise ValueError("The hooks setting must be an object.")
    handlers = hooks.setdefault("PreToolUse", [])
    if not isinstance(handlers, list):
        raise ValueError("PreToolUse must be a list.")
    command = shlex.quote(str(helper))
    matches = []
    for handler in handlers:
        if not isinstance(handler, dict) or not isinstance(handler.get("hooks", []), list):
            raise ValueError("Unexpected hook structure; settings were not changed.")
        for hook in handler.get("hooks", []):
            if not isinstance(hook, dict):
                raise ValueError("Unexpected hook structure; settings were not changed.")
            candidate = hook.get("command", "")
            if not isinstance(candidate, str):
                raise ValueError("Unexpected hook command; settings were not changed.")
            if candidate in (str(helper), command):
                if handler.get("matcher") != "AskUserQuestion":
                    raise ValueError("An existing Maie helper has a different matcher. Review it manually.")
                matches.append(hook)
            else:
                try:
                    words = shlex.split(candidate)
                except ValueError:
                    words = []
                if words and Path(words[0]).name == "maie-hook":
                    raise ValueError("Another Maie installation is configured. Review that hook before installing.")
    if len(matches) > 1:
        raise ValueError("Duplicate Maie hooks found. Review them before installing.")
    desired = {"type": "command", "command": command, "timeout": 1830, "onFailure": "block"}
    if matches:
        if matches[0].get("async") or matches[0].get("asyncRewake") or matches[0].get("if") or matches[0].get("once"):
            raise ValueError("Maie needs a synchronous hook for every matching question. Review the existing hook.")
        matches[0].update(desired)
    else:
        handlers.append({"matcher": "AskUserQuestion", "hooks": [desired]})
    if data == before:
        return False
    if len((json.dumps(data, indent=2, ensure_ascii=True) + "\n").encode()) > MAX_SETTINGS_BYTES:
        raise ValueError("The updated settings would exceed the setup size limit.")
    if apply:
        _write_settings(folder, settings, original, data)
    return True


def remove(project, apply=False):
    """Remove Maie AskUserQuestion hooks while preserving all unrelated settings."""
    _, folder, settings, original, data = _read_settings(project)
    if original is None:
        return False
    before = copy.deepcopy(data)
    hooks = data.get("hooks")
    if hooks is None:
        return False
    if not isinstance(hooks, dict):
        raise ValueError("The hooks setting must be an object.")
    handlers = hooks.get("PreToolUse")
    if handlers is None:
        return False
    if not isinstance(handlers, list):
        raise ValueError("PreToolUse must be a list.")
    kept_handlers = []
    for handler in handlers:
        if not isinstance(handler, dict) or not isinstance(handler.get("hooks", []), list):
            raise ValueError("Unexpected hook structure; settings were not changed.")
        kept_hooks = []
        for hook in handler.get("hooks", []):
            if not isinstance(hook, dict):
                raise ValueError("Unexpected hook structure; settings were not changed.")
            candidate = hook.get("command", "")
            if not isinstance(candidate, str):
                raise ValueError("Unexpected hook command; settings were not changed.")
            try:
                words = shlex.split(candidate)
            except ValueError:
                words = []
            if words and Path(words[0]).name == "maie-hook":
                continue
            kept_hooks.append(hook)
        if kept_hooks:
            updated_handler = dict(handler)
            updated_handler["hooks"] = kept_hooks
            kept_handlers.append(updated_handler)
    if kept_handlers:
        hooks["PreToolUse"] = kept_handlers
    else:
        hooks.pop("PreToolUse", None)
    if not hooks:
        data.pop("hooks", None)
    if data == before:
        return False
    if apply:
        _write_settings(folder, settings, original, data)
    return True


def configure_herdr(project, helper=HELPER, apply=False, uninstall=False):
    """Manage only the two passive lifecycle events. Never install question handling here."""
    helper = Path(helper).resolve()
    if not uninstall and (not helper.is_file() or not os.access(helper, os.X_OK)):
        raise ValueError("Build Maie first; the executable hook helper is missing.")
    _, folder, settings, original, data = _read_settings(project)
    before = copy.deepcopy(data)
    if uninstall and "hooks" not in data:
        return False
    hooks = data.setdefault("hooks", {})
    if not isinstance(hooks, dict):
        raise ValueError("The hooks setting must be an object.")
    command = "exec " + shlex.quote(str(helper)) + " --session"
    desired = {"type": "command", "command": command, "timeout": 5}
    for event in ("SessionStart", "SessionEnd"):
        handlers = hooks.get(event, [])
        if not isinstance(handlers, list):
            raise ValueError(f"{event} must be a list.")
        found = False
        for handler in list(handlers):
            if not isinstance(handler, dict) or not isinstance(handler.get("hooks"), list):
                raise ValueError("Unexpected lifecycle hook structure.")
            for hook in list(handler["hooks"]):
                if not isinstance(hook, dict) or not isinstance(hook.get("command", ""), str):
                    raise ValueError("Unexpected lifecycle hook command.")
                words = shlex.split(hook.get("command", ""))
                if words and words[0] == "exec":
                    words = words[1:]
                if not words or Path(words[0]).name != "maie-hook":
                    continue
                if found or hook != desired or set(handler) != {"hooks"}:
                    raise ValueError(f"Review the existing Maie {event} hook before changing it.")
                found = True
                if uninstall:
                    handler["hooks"].remove(hook)
                    if not handler["hooks"]:
                        handlers.remove(handler)
        if not found and not uninstall:
            hooks.setdefault(event, []).append({"hooks": [desired.copy()]})
        if uninstall and found and not handlers:
            hooks.pop(event)
    if uninstall and not hooks and before["hooks"]:
        data.pop("hooks")
    if data == before:
        return False
    if len((json.dumps(data, indent=2, ensure_ascii=True) + "\n").encode()) > MAX_SETTINGS_BYTES:
        raise ValueError("The updated settings would exceed the setup size limit.")
    if apply:
        _write_settings(folder, settings, original, data)
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", required=True, type=Path, help="The Claude Code project directory")
    parser.add_argument("--helper", type=Path, default=HELPER, help="Path to the maie-hook executable")
    parser.add_argument("--herdr", action="store_true", help="Manage session identity only, independently of AskUserQuestion")
    parser.add_argument("--remove", action="store_true", help="Remove the Maie hook instead of installing it")
    parser.add_argument("--apply", action="store_true", help="Write settings; otherwise preview only")
    args = parser.parse_args()
    try:
        if args.herdr:
            changed = configure_herdr(args.project, args.helper, args.apply, args.remove)
            if not changed:
                print("No changes to Maie session hooks.")
            elif args.apply:
                print("Maie session hooks updated. Restart Claude in the linked project.")
            else:
                action = "remove" if args.remove else "install"
                print(f"Would {action} Maie SessionStart and SessionEnd hooks. Add --apply to write.")
            return
        if args.remove:
            changed = remove(args.project, apply=args.apply)
        else:
            changed = configure(args.project, helper=args.helper, apply=args.apply)
    except (OSError, ValueError) as error:
        parser.exit(1, f"Setup stopped: {error}\n")
    if args.remove:
        if not changed:
            print("No Maie hook is configured in this project.")
        elif args.apply:
            print("Maie hook removed. Start a fresh local Claude Code session.")
        else:
            print("Would remove the Maie AskUserQuestion hook while preserving unrelated settings. Add --apply to write.")
    elif not changed:
        print("This Maie hook is already configured.")
    elif args.apply:
        print("Maie hook installed. Keep Maie open and start a fresh local Claude Code session.")
    else:
        print("Would install one AskUserQuestion hook with a 1,830-second timeout and onFailure=block.")
        print("Unrelated settings are preserved. Add --apply to write the project-local configuration.")


if __name__ == "__main__":
    main()
