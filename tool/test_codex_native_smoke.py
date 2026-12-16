"""Probe official Codex stdio without sign-in or model calls.

Use --daemon to drive Codex through a built BaoCode Linux server's process
RPC. This checks the daemon and child stdio, not the OpenSSH connection.
"""
import argparse
import base64
import json
import os
from pathlib import Path
import queue
import subprocess
import tempfile
import threading
import time


def clean_env(home):
    env = {
        k: v for k, v in os.environ.items()
        if not k.upper().startswith(("OPENAI_", "CODEX_", "CHATGPT_"))
    }
    env.update(HOME=str(home), CODEX_HOME=str(home / "codex"))
    return env


def encode(frame):
    return (json.dumps(frame, separators=(",", ":")) + "\n").encode()


class Pipe:
    def __init__(self, command, cwd, env):
        self.process = subprocess.Popen(
            command, cwd=cwd, env=env, stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )
        self.queue = queue.Queue(maxsize=128)
        def reader():
            for line in self.process.stdout:
                self.queue.put(line)
            self.queue.put(None)
        threading.Thread(target=reader, daemon=True).start()

    def send(self, data):
        self.process.stdin.write(data)
        self.process.stdin.flush()

    def frames(self):
        while True:
            line = self.queue.get(timeout=20)
            if line is None:
                raise RuntimeError("Process stdout closed")
            yield json.loads(line)

    def close(self):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait(timeout=5)


def request(write, frames, id_, method, params):
    write(encode({"id": id_, "method": method, "params": params}))
    end = time.monotonic() + 20
    for frame in frames:
        if time.monotonic() > end:
            raise TimeoutError(method)
        if frame.get("id") == id_ and "method" not in frame:
            if "error" in frame:
                raise RuntimeError(f"{method} rejected ({frame['error'].get('code')})")
            return frame["result"]


def inspect(write, frames, cwd):
    init = request(write, frames, 1, "initialize", {
        "clientInfo": {"name": "baocode-smoke", "version": "1.0.0"},
    })
    if not isinstance(init, dict):
        raise RuntimeError("Codex returned an invalid initialize reply")
    write(encode({"method": "initialized"}))
    account = request(write, frames, 2, "account/read", {"refreshToken": False})
    if account.get("account") is not None or account.get("requiresOpenaiAuth") is not True:
        raise RuntimeError("Smoke must run with an isolated signed-out account")

    config = request(write, frames, 3, "config/read", {
        "cwd": str(cwd), "includeLayers": False,
    }).get("config", {})
    if (config.get("model_provider") not in (None, "openai")
            or "openai_base_url" not in config or config["openai_base_url"] is not None
            or config.get("chatgpt_base_url") != "https://chatgpt.com/backend-api/"):
        raise RuntimeError("Smoke could not verify the stock ChatGPT endpoint")
    providers = request(write, frames, 4, "modelProvider/list", {})
    openai = [row for row in providers.get("data", []) if row.get("id") == "openai"]
    if (providers.get("defaultProviderId") != "openai" or len(openai) != 1
            or openai[0].get("baseUrl") is not None
            or openai[0].get("settings", {}).get("type") != "openai"):
        raise RuntimeError("Smoke could not verify the stock OpenAI provider")


def inspect_through_daemon(pipe, frames, codex, cwd, home):
    hello = request(pipe.send, frames, 1, "initialize", {})
    if hello.get("protocol") != 14:
        raise RuntimeError("Expected the preview's daemon protocol 14")
    started = request(pipe.send, frames, 2, "process/start", {
        "executable": str(codex), "arguments": ["app-server", "--listen", "stdio://"],
        "cwd": str(cwd), "login": False, "environment": {"CODEX_HOME": str(home / "codex")},
    })
    child = started["id"]
    next_write = 100

    def write(data):
        nonlocal next_write
        next_write += 1
        pipe.send(encode({"id": next_write, "method": "process/write", "params": {
            "id": child, "data": base64.b64encode(data).decode("ascii"),
        }}))

    def child_frames():
        pending = bytearray()
        for frame in frames:
            if frame.get("id", 0) >= 101 and "error" in frame:
                raise RuntimeError("Daemon failed to forward child's input")
            args = frame.get("params") or {}
            if args.get("id") != child:
                continue
            if frame.get("method") == "process/exit":
                raise RuntimeError("Codex exited before answering")
            if frame.get("method") == "process/output" and args.get("fd") == 1:
                pending.extend(base64.b64decode(args["data"], validate=True))
                while b"\n" in pending:
                    line, remaining = pending.split(b"\n", 1)
                    pending = remaining
                    yield json.loads(line)

    inspect(write, child_frames(), cwd)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--codex", required=True, type=Path)
    parser.add_argument("--daemon", type=Path)
    args = parser.parse_args()
    codex = args.codex.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="baocode-codex-smoke-") as tmp:
        root = Path(tmp)
        home, cwd = root / "home", root / "project"
        home.mkdir()
        cwd.mkdir()
        (home / "codex").mkdir()
        if args.daemon:
            cmd = [str(args.daemon.resolve(strict=True)), "--data", str(root / "daemon")]
        else:
            cmd = [str(codex), "app-server", "--listen", "stdio://"]
        pipe = Pipe(cmd, cwd, clean_env(home))
        try:
            if args.daemon:
                inspect_through_daemon(pipe, pipe.frames(), codex, cwd, home)
            else:
                inspect(pipe.send, pipe.frames(), cwd)
        finally:
            pipe.close()
    print("PASS initialize, signed-out account and stock endpoint/provider; no login or model calls")


if __name__ == "__main__":
    main()
