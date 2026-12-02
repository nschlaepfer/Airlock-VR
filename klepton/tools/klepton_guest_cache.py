#!/usr/bin/env python3
"""Cache one guest-build stage by explicit inputs/options and output integrity.

State belongs outside framework bundles. This is not a hermetic toolchain or a
transaction across an entire multi-library build; callers supply dependencies
and must serialize builds that share a packaging destination.
"""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile


def fingerprint(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return {"sha256": digest.hexdigest(), "mode": stat.S_IMODE(Path(path).stat().st_mode)}


def ensure(source, output, state, tools, env_keys, context, command, auxiliary=(), force=False):
    source, output, state = (Path(p).resolve() for p in (source, output, state))
    tools = [Path(p).resolve() for p in tools]
    suffixes = [""] + list(auxiliary)
    if command.count("{output}") != 1:
        raise ValueError("Command must contain exactly one {output} argument")
    if any(not s.startswith(".") or "/" in s for s in auxiliary) or len(set(suffixes)) != len(suffixes):
        raise ValueError("Auxiliary outputs must have distinct simple suffixes")
    destinations = [Path(str(output) + s) for s in suffixes]
    protected = {source, *tools, Path(__file__).resolve()}
    if any(p in protected for p in destinations) or state in protected or state in destinations:
        raise ValueError("Cache outputs/state must not replace inputs or tools")
    if not command:
        raise ValueError("Missing command")

    def profile():
        def identity(path):
            return {"path": str(path), **fingerprint(path)}
        return {"schema": 1, "cache_implementation": identity(Path(__file__).resolve()),
                "input": identity(source), "tools": [identity(p) for p in tools],
                "output": str(output), "cwd": os.getcwd(), "command": list(command),
                "environment": {k: os.environ.get(k) for k in env_keys},
                "context": list(context), "auxiliary": list(auxiliary)}

    output.parent.mkdir(parents=True, exist_ok=True)
    state.parent.mkdir(parents=True, exist_ok=True)
    if output.parent.stat().st_dev != state.parent.stat().st_dev:
        raise ValueError("Cache state/scratch must share the output filesystem for atomic publication")
    with Path(str(state) + ".lock").open("a+b") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        key = profile()
        try:
            saved = json.loads(state.read_text())
            if not force and saved["profile"] == key and set(saved["artifacts"]) == set(suffixes) and all(
                    fingerprint(path) == saved["artifacts"][suffix]
                    for path, suffix in zip(destinations, suffixes)):
                return False
        except (OSError, ValueError, KeyError, TypeError):
            pass

        # Preserve the old complete artifact if the tool fails or its inputs
        # change. A same-filesystem rename publishes only a complete new file.
        # Scratch stays beside private cache state, never inside a framework.
        # Even a killed build must not leave temporary files to be packaged.
        with tempfile.TemporaryDirectory(prefix="." + output.name + "-build-", dir=state.parent) as folder:
            temporary = Path(folder) / output.name
            argv = [str(temporary) if value == "{output}" else value for value in command]
            subprocess.run(argv, check=True)
            artifacts = {s: fingerprint(Path(str(temporary) + s)) for s in suffixes}
            if profile() != key:
                raise RuntimeError("Guest-build inputs changed while the command was running")
            for destination, suffix in zip(destinations, suffixes):
                os.replace(Path(str(temporary) + suffix), destination)
            # A missing/torn state cannot authorize reuse. Verify output hashes
            # on every hit, including recovery after an interrupted state write.
            with tempfile.NamedTemporaryFile(mode="w", dir=state.parent, delete=False) as stream:
                pending = Path(stream.name)
                json.dump({"profile": key, "artifacts": artifacts}, stream, sort_keys=True)
                stream.write("\n")
            try:
                os.replace(pending, state)
            finally:
                pending.unlink(missing_ok=True)
        return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--state", required=True)
    parser.add_argument("--tool", action="append", default=[])
    parser.add_argument("--env", action="append", default=[])
    parser.add_argument("--context", action="append", default=[])
    parser.add_argument("--aux", action="append", default=[])
    parser.add_argument("--force", action="store_true", help="Run even on a hit, for requested diagnostic side effects")
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    ensure(args.input, args.output, args.state, args.tool, args.env, args.context, command, args.aux, args.force)


if __name__ == "__main__":
    main()
