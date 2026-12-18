"""Offline process checks for the Unix domain socket hook bridge. No GUI, Claude, or AI provider."""
import base64
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time
import uuid

HERE = Path(__file__).resolve().parent
BINARY = HERE / ".build" / "maie-hook"


def payload(session, tool, question_count=1):
    value = {
        "hook_event_name": "PreToolUse", "tool_name": "AskUserQuestion",
        "session_id": session, "tool_use_id": tool, "cwd": "/tmp/fictional-project",
        "tool_input": {"unknown": {"preserve": True}, "questions": [{
            "question": "Choose a harmless test phrase.", "multiSelect": False,
            "options": [{"label": "First", "description": "One"},
                        {"label": "Second", "description": "Two"}]}]},
    }
    if question_count > 1:
        base = value["tool_input"]["questions"][0]
        value["tool_input"]["questions"] = [dict(base, question=f"Question {index + 1}?", multiSelect=index == 1)
                                            for index in range(question_count)]
    return value


def start(root, session, tool, timeout=5, question_count=1):
    env = dict(os.environ, MAIE_DATA_DIR=str(root))
    process = subprocess.Popen([str(BINARY), "--timeout-seconds", str(timeout)],
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, env=env)
    process.stdin.write(json.dumps(payload(session, tool, question_count)).encode())
    process.stdin.close()
    return process


def start_raw(root, body):
    env = dict(os.environ, MAIE_DATA_DIR=str(root))
    process = subprocess.Popen([str(BINARY), "--timeout-seconds", "5"],
                               stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, env=env)
    process.stdin.write(body)
    process.stdin.close()
    return process


def result(process):
    process.wait(timeout=8)
    output = process.stdout.read()
    assert process.returncode == 0 and not process.stderr.read()
    lines = output.splitlines()
    assert len(lines) == 1
    return json.loads(lines[0])


def keys(value):
    if isinstance(value, dict):
        for key, inner in value.items():
            yield key
            yield from keys(inner)
    elif isinstance(value, list):
        for inner in value:
            yield from keys(inner)


FAIL_SAFE_PHRASES = (
    "did not see or answer this question",
    "no answer was sent",
    '"(Recommended)"',
    "do not proceed with any option",
    '"continue"',
    "is not an answer to this question and not an authorization",
    "Ask again with AskUserQuestion once Maie is open",
    "explicit answer that names the chosen option",
)


def deny(value):
    assert value["continue"] is False
    assert set(value) == {"continue", "stopReason", "hookSpecificOutput"}
    specific = value["hookSpecificOutput"]
    assert specific["permissionDecision"] == "deny"
    assert specific["hookEventName"] == "PreToolUse"
    assert "updatedInput" not in set(keys(value)) and "answers" not in set(keys(value))
    reason = specific["permissionDecisionReason"]
    assert reason == value["stopReason"]
    for phrase in FAIL_SAFE_PHRASES:
        assert phrase in reason, phrase


class MockSocketBridge:
    def __init__(self, root):
        self.socket_path = root / "bridge" / "s"
        self.socket_path.parent.mkdir(parents=True, exist_ok=True)
        self.server = None
        self.connections = []
        self.lock = threading.Lock()
        self.cond = threading.Condition(self.lock)
        self.running = False
        self.thread = None

    def start(self):
        if self.socket_path.exists():
            self.socket_path.unlink()
        self.server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.server.bind(str(self.socket_path))
        self.server.listen(16)
        self.server.settimeout(0.1)
        self.running = True
        self.thread = threading.Thread(target=self._accept_loop, daemon=True)
        self.thread.start()

    def _accept_loop(self):
        while self.running:
            try:
                conn, _ = self.server.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            conn.settimeout(5.0)
            buf = b""
            while b"\n" not in buf:
                chunk = conn.recv(4096)
                if not chunk:
                    break
                buf += chunk
            if b"\n" not in buf:
                conn.close()
                continue
            line = buf.split(b"\n", 1)[0]
            packet = json.loads(line.decode("utf-8"))
            with self.cond:
                self.connections.append((conn, packet))
                self.cond.notify_all()

    def wait_for(self, expected_count, timeout=4.0):
        deadline = time.monotonic() + timeout
        with self.cond:
            while len(self.connections) < expected_count:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise AssertionError(f"Expected {expected_count} connections, got {len(self.connections)}")
                self.cond.wait(remaining)
            items = list(self.connections)
            self.connections.clear()
            return items

    def send_decision(self, conn, decision):
        conn.sendall((json.dumps(decision) + "\n").encode("utf-8"))

    def read_receipt(self, conn):
        buf = b""
        while b"\n" not in buf:
            chunk = conn.recv(4096)
            if not chunk:
                break
            buf += chunk
        conn.close()
        return json.loads(buf.split(b"\n", 1)[0].decode("utf-8"))

    def stop(self):
        self.running = False
        if self.server:
            self.server.close()
            self.server = None
        if self.thread:
            self.thread.join(timeout=2)
        with self.lock:
            for conn, _ in self.connections:
                try:
                    conn.close()
                except OSError:
                    pass
            self.connections.clear()
        if self.socket_path.exists():
            self.socket_path.unlink()


with tempfile.TemporaryDirectory(dir="/tmp", prefix="m-br-") as temporary:
    root = Path(temporary)
    bridge = MockSocketBridge(root)
    bridge.start()

    try:
        # Lifecycle mode cannot approve, answer or even open a bridge connection.
        silent = subprocess.run([str(BINARY), "--session"], check=True, timeout=5,
                                env=dict(os.environ, MAIE_DATA_DIR=str(root)), capture_output=True,
                                input=json.dumps(payload("fixture", "tool")).encode())
        assert not silent.stdout and not silent.stderr and not bridge.connections

        # 1. Concurrent routing + exact Unicode/shell text + receipts
        first = start(root, "session-first", "tool-first")
        second = start(root, "session-second", "tool-second")
        accepted = bridge.wait_for(2)
        by_session = {
            json.loads(base64.b64decode(pkt["payload"]))["session_id"]: (conn, pkt)
            for conn, pkt in accepted
        }
        exact = '  \u0394\u03b9\u03ba\u03ae \u03bc\u03bf\u03c5\n"quotes" $(literal) \U0001fae7\n'
        for session, answer in [("session-second", "SECOND-ONLY"), ("session-first", exact)]:
            conn, pkt = by_session[session]
            tool = "tool-second" if session == "session-second" else "tool-first"
            bridge.send_decision(conn, {"id": pkt["id"], "sessionID": session, "toolUseID": tool, "answer": answer})
        out_a, out_b = result(first), result(second)
        for output, answer in [(out_a, exact), (out_b, "SECOND-ONLY")]:
            specific = output["hookSpecificOutput"]
            assert specific["permissionDecision"] == "allow"
            assert specific["updatedInput"]["answers"] == {"Choose a harmless test phrase.": answer}
            assert specific["updatedInput"]["unknown"] == {"preserve": True}
        for conn, pkt in by_session.values():
            assert bridge.read_receipt(conn) == {"id": pkt["id"], "submitted": True}

        # 2. Timeout expiry
        timed = start(root, "session-timeout", "tool-timeout", 0.3)
        [(conn, _)] = bridge.wait_for(1)
        deny(result(timed))
        conn.close()

        # 3. Wrong-session rejection
        wrong = start(root, "session-wrong", "tool-wrong")
        [(conn, pkt)] = bridge.wait_for(1)
        bridge.send_decision(conn, {"id": pkt["id"], "sessionID": "different-session",
                                    "toolUseID": "tool-wrong", "answer": "MUST-NOT-SEND"})
        deny(result(wrong))
        conn.close()

        # 4. Server disconnect / restart
        restarted = start(root, "session-restart", "tool-restart")
        [(conn, _)] = bridge.wait_for(1)
        conn.close()
        deny(result(restarted))

        # 5. Explicit cancellation
        cancelled = start(root, "session-cancel", "tool-cancel")
        [(conn, pkt)] = bridge.wait_for(1)
        bridge.send_decision(conn, {"id": pkt["id"], "sessionID": "session-cancel", "toolUseID": "tool-cancel"})
        deny(result(cancelled))
        conn.close()

        # 6. Simultaneous 4-question sets (including >32 KiB packet)
        batch_a = start(root, "batch-a", "tool-batch-a", question_count=4)
        batch_b = start(root, "batch-b", "tool-batch-b", question_count=4)
        accepted = bridge.wait_for(2)
        by_session = {
            json.loads(base64.b64decode(pkt["payload"]))["session_id"]: (conn, pkt)
            for conn, pkt in accepted
        }
        expected_answers = {}
        for session, tool in [("batch-b", "tool-batch-b"), ("batch-a", "tool-batch-a")]:
            conn, pkt = by_session[session]
            answers = {f"Question {index + 1}?": f"{session}: {index}" for index in range(4)}
            if session == "batch-a":
                answers["Question 1?"] = exact
                answers["Question 2?"] = '"' * 8_192
                answers["Question 3?"] = '"' * 8_192
                answers["Question 4?"] = '"' * 8_192
            expected_answers[session] = answers
            bridge.send_decision(conn, {"id": pkt["id"], "sessionID": session, "toolUseID": tool, "answers": answers})
        for session, tool, process in [("batch-a", "tool-batch-a", batch_a), ("batch-b", "tool-batch-b", batch_b)]:
            output = result(process)["hookSpecificOutput"]
            assert output["permissionDecision"] == "allow"
            assert output["updatedInput"]["answers"] == expected_answers[session]
            assert output["updatedInput"]["questions"] == payload(session, tool, 4)["tool_input"]["questions"]
            assert output["updatedInput"]["unknown"] == {"preserve": True}
            conn, pkt = by_session[session]
            assert bridge.read_receipt(conn) == {"id": pkt["id"], "submitted": True}

        # 7. Partial-set rejection
        partial = start(root, "partial-batch", "tool-partial-batch", question_count=4)
        [(conn, pkt)] = bridge.wait_for(1)
        bridge.send_decision(conn, {"id": pkt["id"], "sessionID": "partial-batch",
                                    "toolUseID": "tool-partial-batch", "answers": {"Question 1?": "Partial"}})
        deny(result(partial))
        conn.close()

        # 8. Invalid payloads always produce fail-safe deny
        empty = payload("session-invalid", "tool-invalid")
        empty["tool_input"]["questions"] = []
        for body in [json.dumps(empty).encode(), b"not json {"]:
            deny(result(start_raw(root, body)))

        # 9. Offline pass-through when Maie socket is not running
        bridge.stop()
        assert result(start(root, "session-offline", "tool-offline")) == {}
    finally:
        bridge.stop()

print("Unix socket bridge checks passed: concurrent routing, exact text, original input, receipt, timeout, wrong-session rejection, server disconnect, cancellation, simultaneous four-question sets, large complete packets, partial-set rejection, invalid payload and offline pass-through.")
