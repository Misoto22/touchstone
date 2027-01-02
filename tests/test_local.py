"""The servers with language models on a machine, and sessions that work with one of them."""

import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pytest

from touchstone.config import ConfigError
from touchstone.control import host, servers, there
from touchstone.control.local import Change, Local
from touchstone.control.sessions import Begin
from touchstone.control.settings import Machine


@pytest.fixture
def serve(monkeypatch):
    """Starts one that answers these paths, and finds no other on this machine."""
    monkeypatch.setattr(servers, "PORTS", ())
    started = []

    def start(answers, seen=None):
        class Handler(BaseHTTPRequestHandler):
            def do(self):
                body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
                if seen is not None and self.command == "POST":
                    seen.append((self.path, json.loads(body)))
                found = answers.get(self.path)
                self.send_response(404 if found is None else 200)
                self.end_headers()
                self.wfile.write(json.dumps(found or {}).encode())

            do_GET = do_POST = do

            def log_message(self, *_):
                pass

        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        started.append(server)
        return f"http://127.0.0.1:{server.server_port}"

    yield start
    for each in started:
        each.shutdown()


OLLAMA = {
    "/api/version": {"version": "1"},
    "/api/tags": {"models": [{"name": "tiny:3b", "size": 2e9}, {"name": "big", "size": 9e9}]},
    "/api/ps": {"models": [{"name": "tiny:3b", "size_vram": 3e9, "context_length": 8192}]},
    "/api/generate": {},
}
LLAMA = {
    "/v1/models": {"data": [{"id": "coder", "owned_by": "llamacpp", "meta": {"size": 4e9}}]},
    "/props": {"default_generation_settings": {"n_ctx": 32768}},
}


def test_each_server_is_known_by_what_it_says(serve):
    urls = [serve(OLLAMA), serve(LLAMA), serve({"/v1/models": {"data": "nonsense"}})]
    told = servers.main({"what": "look", "urls": urls})["servers"]
    assert [each["kind"] for each in told] == ["Ollama", "llama.cpp"]
    tiny, big = told[0]["models"]
    assert (tiny["state"], tiny["memory"], tiny["context"]) == ("loaded", 3e9, 8192)
    assert (big["state"], big["size"]) == ("asleep", 9e9)
    assert (told[1]["models"][0]["context"], told[1]["loads"]) == (32768, False)


def test_only_a_server_that_offers_it_loads_a_model(serve):
    seen = []
    ollama, llama = serve(OLLAMA, seen), serve(LLAMA)
    assert servers.main({"what": "unload", "url": ollama, "name": "tiny:3b"}) == {"problem": ""}
    assert seen == [("/api/generate", {"model": "tiny:3b", "keep_alive": 0})]
    assert servers.main({"what": "load", "url": llama, "name": "coder"})["problem"]
    assert servers.main({"what": "load", "url": ollama, "name": "other"})["problem"]


def local(url):
    machines = {"den": Machine(name="Den", models=(url,))}
    return Local(machines, {"den": lambda _: [sys.executable, "-"]})


def asked(made):
    made.told()
    for _ in range(300):
        if made.told()[0].at or made.told()[0].problem:
            return made.told()[0]
        time.sleep(0.02)
    raise AssertionError("nothing was told")


def test_a_model_is_found_on_its_machine(serve):
    url = serve(LLAMA)
    made = local(url)
    found = next(each for each in asked(made).servers if each.url == url)
    assert found.models[0].name == "coder"
    assert made.holds("den", "coder").url == url
    with pytest.raises(ConfigError, match="has other"):
        made.holds("den", "other")
    with pytest.raises(ConfigError, match="does not offer that"):
        made.change("den", Change(url=url, model="coder", load=False))
    with pytest.raises(ConfigError, match="no such model"):
        made.change("den", Change(url="http://127.0.0.1:1", model="coder", load=True))


# Sessions

LOCAL = {"url": "http://127.0.0.1:8000", "model": "tiny:3b", "context": 8192}


def test_a_local_server_never_gets_a_login(monkeypatch):
    for name in ("ANTHROPIC_API_KEY", "CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_CUSTOM_HEADERS"):
        monkeypatch.setenv(name, "a secret")
    monkeypatch.setenv("CLAUDE_CODE_SDK_HAS_HOST_AUTH_REFRESH", "1")
    monkeypatch.setenv("KEPT", "yes")
    found = host.surrounded({"env": there.alone(LOCAL), "without": there.LOGINS})
    assert "a secret" not in found.values()
    assert "CLAUDE_CODE_SDK_HAS_HOST_AUTH_REFRESH" not in found
    assert (found["ANTHROPIC_AUTH_TOKEN"], found["KEPT"]) == ("local", "yes")
    assert found["ANTHROPIC_BASE_URL"] == LOCAL["url"]


def test_others_keep_their_environment(monkeypatch):
    monkeypatch.setenv("ANTHROPIC_LOG", "debug")
    assert host.surrounded({"env": {"A": "b"}})["ANTHROPIC_LOG"] == "debug"


@pytest.fixture
def begun(serve, monkeypatch, tmp_path):
    """Begins a session, and gives what its program would have been started with."""
    url = serve({"/v1/messages": {}})
    specs = []
    monkeypatch.setattr(there, "OURS", tmp_path / "ours")
    monkeypatch.setattr(there.shutil, "which", lambda name: name)
    monkeypatch.setattr(there, "cloned", lambda *_: tmp_path)
    monkeypatch.setattr(there, "host_of", lambda id_, text, spec: specs.append(spec))

    def begin(**given):
        there.begin("claude", "hello", "edits", {"": ""}, **given)
        return specs[-1]

    return begin, url


def test_a_session_with_a_local_model(begun):
    begin, url = begun
    spec = begin(local=LOCAL | {"url": url}, name="claude-other")
    command = spec["command"]
    assert command[command.index("--model") + 1] == "tiny:3b"
    settings = json.loads(command[command.index("--settings") + 1])
    assert settings["env"]["ANTHROPIC_AUTH_TOKEN"] == "local"
    assert spec["without"] == there.LOGINS
    assert spec["kept"]["local"]["url"] == url
    assert "without" not in begin()


def test_one_that_cannot_be_talked_to_is_refused(begun, serve):
    begin, _ = begun
    with pytest.raises(there.Refused, match="does not speak"):
        begin(local=LOCAL | {"url": serve({})})
    with pytest.raises(there.Refused, match="does not answer"):
        begin(local=LOCAL | {"url": "http://127.0.0.1:9"})


def test_it_stays_with_its_server_when_it_goes_on(begun, monkeypatch, tmp_path):
    begin, url = begun
    kept = {"provider": "claude", "local": LOCAL | {"url": url}, "pid": 0}
    monkeypatch.setattr(there, "ours", lambda: {"old": kept})
    monkeypatch.setattr(there, "find", lambda *_: (tmp_path / "old.jsonl", ""))
    monkeypatch.setattr(there, "within_home", lambda _: tmp_path)
    told = {"folder": "", "is_running": False, "is_elsewhere": False, "is_ours": True}
    monkeypatch.setattr(there, "told_of", lambda *_: told | {"model": "", "effort": ""})
    for given in ({}, {"copy": True}):
        spec = begin(id="old", name="claude-other", effort="high", **given)
        assert spec["command"][spec["command"].index("--model") + 1] == "tiny:3b"
        assert "--effort" not in spec["command"]
        assert spec["env"]["ANTHROPIC_BASE_URL"] == url


def test_only_claude_code_works_with_one():
    assert Begin(text="x", local="org/model:3b").local == "org/model:3b"
    with pytest.raises(ValueError, match="only Claude Code"):
        Begin(text="x", local="tiny", provider="codex")
