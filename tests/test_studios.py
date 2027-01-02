"""Where pictures are made, against servers that answer as ComfyUI, fal.ai and LiteLLM do."""

import base64
import json
import os
import struct
import threading
import time
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pytest
from starlette.applications import Starlette
from starlette.testclient import TestClient

from touchstone.config import ConfigError
from touchstone.control import drawing
from touchstone.control.local import Local
from touchstone.control.routes import Control
from touchstone.control.settings import Machine, Settings
from touchstone.gate import Gate
from touchstone.studios import gateway, sizes
from touchstone.studios.antigravity import Antigravity
from touchstone.studios.comfy import Comfy, title
from touchstone.studios.fal import Fal
from touchstone.studios.gateway import Gateway
from touchstone.studios.keys import Keys
from touchstone.studios.kinds import Wish
from touchstone.studios.places import Again, Given, Places
from touchstone.studios.shelf import Shelf
from touchstone.studios.templates import Template, size_for

KEY = "made-up-key-123"


def png(width=4, height=2):
    def part(kind, data):
        whole = kind + data
        return struct.pack(">I", len(data)) + whole + struct.pack(">I", zlib.crc32(whole))

    rows = b"".join(b"\0" + b"\x80\x40\x20" * width for _ in range(height))
    head = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + part(b"IHDR", head)
        + part(b"IDAT", zlib.compress(rows))
        + part(b"IEND", b"")
    )


class Server:
    """Answers each way with what is kept for it, and writes down what it was asked."""

    def __init__(self):
        self.answers, self.seen = {}, []
        outer = self

        class Handler(BaseHTTPRequestHandler):
            def do(self):
                length = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(length)
                outer.seen.append((self.command, self.path, dict(self.headers), body))
                found = outer.answers.get(f"{self.command} {self.path.partition('?')[0]}")
                if found is None and "/object_info/" in self.path:
                    # ComfyUI says it this way of a node that it does not have.
                    found = {}
                found = found(body) if callable(found) else found
                code, kind, data = 200, "application/json", found
                if isinstance(found, int):
                    code, data = found, b"{}"
                elif found is None:
                    code, data = 404, b"{}"
                elif isinstance(found, bytes):
                    kind = "image/png"
                else:
                    data = json.dumps(found).encode()
                self.send_response(code)
                self.send_header("Content-Type", kind)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            do_GET = do_POST = do_PUT = do

            def log_message(self, *_):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.server.server_port}"

    def sent(self, way):
        return [json.loads(body) for verb, path, _, body in self.seen if f"{verb} {path}" == way]


@pytest.fixture
def server():
    made = Server()
    yield made
    made.server.shutdown()


@pytest.fixture
def shelf(tmp_path):
    return Shelf(tmp_path / "pictures")


@pytest.fixture
def keys(tmp_path):
    return Keys(tmp_path / "keys", in_keychain=False)


def until(ask):
    for _ in range(200):
        if found := ask():
            return found
        time.sleep(0.02)
    raise AssertionError("it did not happen")


# ComfyUI

GRAPH = {
    "u": {"class_type": "UNETLoader", "inputs": {"unet_name": "krea2_turbo-Q5_K_M.gguf"}},
    "p": {"class_type": "CLIPTextEncode", "inputs": {"text": "a red kite", "clip": ["c", 0]}},
    "k": {"class_type": "KSampler", "inputs": {"seed": 7}},
}
ASKED = {"create_time": 1798782149538, "touchstone": {"project": "shop", "session": "s-1"}}
FILM = {"u": {"class_type": "UNETLoader", "inputs": {"unet_name": "Wan2.2-I2V-HighNoise.gguf"}}}


def past(id_, nodes, file):
    return {
        "prompt": [0, id_, nodes, {}, []],
        "outputs": {"s": {"images": [{"filename": file, "subfolder": "", "type": "output"}]}},
        "status": {
            "status_str": "success",
            "messages": [["execution_success", {"timestamp": 1798782186162}]],
        },
    }


@pytest.fixture
def comfy(server, shelf):
    server.answers |= {
        "GET /queue": {
            "queue_running": [[1, "now", GRAPH, ASKED, []]],
            "queue_pending": [[3, "second", GRAPH, {}, []], [2, "first", GRAPH, {}, []]],
        },
        "GET /history": {"old": past("old", GRAPH, "a.png"), "film": past("film", FILM, "b.png")},
        "GET /system_stats": {"devices": [{"vram_total": 12e9, "vram_free": 9e9}]},
        "GET /models/diffusion_models": ["nested/z_image_turbo_int8.safetensors"],
        "GET /view": png(),
        "POST /queue": {},
        "POST /interrupt": {},
        "POST /prompt": {"prompt_id": "new"},
    }
    made = Comfy("den", "Den", lambda: server.url, shelf)
    until(lambda: not made.told().problem)
    return made


def test_it_tells_what_comfy_does_and_who_asked(comfy):
    told = comfy.told()
    now, first, second, *_ = told.works
    assert (now.state, now.model, now.words) == ("running", "krea2 turbo", "a red kite")
    assert (now.project, now.session, now.seed) == ("shop", "s-1", "7")
    assert [first.id, second.id] == ["first", "second"]
    assert {each.id: each.use for each in told.works if each.state == "done"} == {
        "old": "image",
        "film": "video",
    }
    assert told.models[0].name == "z image turbo"
    # No workflow fits, as the nodes it needs are not there.
    assert told.models[0].problem


def test_what_was_made_outlives_its_queue(comfy, server, shelf):
    until(lambda: shelf.has_small("den", "old", 0))
    server.answers["GET /view"] = None
    assert sizes.size(comfy.file("old", 0)[0]) == (4, 2)
    assert {each["id"] for each in shelf.made()} == {"old", "film"}
    with pytest.raises(ConfigError, match="no such picture"):
        comfy.file("old", 1)


def test_only_the_one_that_is_meant_is_stopped(comfy, server):
    comfy.stop("first")
    comfy.stop("now")
    assert server.sent("POST /queue") == [{"delete": ["first"]}]
    assert server.sent("POST /interrupt") == [{"prompt_id": "now"}]
    with pytest.raises(ConfigError):
        comfy.stop("old")


def test_one_is_moved_to_the_front_under_its_own_name(comfy, server):
    comfy.front("second")
    sent = server.sent("POST /prompt")[0]
    assert (sent["prompt_id"], sent["number"]) == ("second", 1)
    assert sent["prompt"] == GRAPH


def test_again_draws_from_the_same_seed_or_from_another(comfy, server):
    comfy.again("old", same=True)
    comfy.again("old", same=False)
    first, second = server.sent("POST /prompt")
    assert first["prompt"]["k"]["inputs"]["seed"] == 7
    assert second["prompt"]["k"]["inputs"]["seed"] != 7


def test_comfy_that_is_away_says_so(shelf):
    made = Comfy("den", "Den", lambda: "http://127.0.0.1:9", shelf)
    made.told()
    assert until(lambda: made.told().problem == "ComfyUI does not answer")
    with pytest.raises(ConfigError, match="does not answer"):
        made.stop("x")


def test_a_workflow_takes_the_words_the_size_and_the_seed():
    made = Template(
        "own",
        {
            "u": {"class_type": "UNETLoader", "inputs": {"unet_name": "{{file: krea2 turbo}}"}},
            "p": {"class_type": "CLIPTextEncode", "inputs": {"text": "{{words}}, sharp"}},
            "l": {"class_type": "EmptyLatentImage", "inputs": {"width": 1024, "height": 1024}},
            "k": {"class_type": "KSampler", "inputs": {"seed": 0}},
        },
    )
    there = ("krea2-base.gguf", "krea2_turbo-Q5.gguf")
    graph = made.fitted(lambda *_: there).filled("a lantern", 5, size_for("3:2", None), "")
    assert graph["u"]["inputs"]["unet_name"] == "krea2_turbo-Q5.gguf"
    assert graph["p"]["inputs"]["text"] == "a lantern, sharp"
    assert graph["l"]["inputs"] == {"width": 1216, "height": 832}
    assert graph["k"]["inputs"]["seed"] == 5


def test_names():
    assert title("nested/z_image_turbo_int8_convrot.safetensors") == "z image turbo"


# fal.ai


def listed(id_, category, **inputs):
    given = {"properties": {"prompt": {}} | inputs, "required": ["prompt"]}
    reference = {"$ref": "#/components/schemas/Input"}
    body = {"content": {"application/json": {"schema": reference}}}
    return {
        "endpoint_id": id_,
        "metadata": {"display_name": id_.title(), "category": category},
        "openapi": {
            "paths": {f"/{id_}": {"post": {"requestBody": body}}},
            "components": {"schemas": {"Input": given}},
        },
    }


@pytest.fixture
def fal(server, shelf, keys):
    base = f"{server.url}/q/draw/fast"
    models = [
        listed("draw/fast", "text-to-image", image_size={}, seed={}, num_images={}),
        listed("film/fast", "text-to-video", duration={"default": "8s"}),
    ]
    prices = [
        {"endpoint_id": "draw/fast", "unit_price": 0.03, "unit": "megapixels", "currency": "USD"},
        {"endpoint_id": "film/fast", "unit_price": 0.1, "unit": "seconds", "currency": "USD"},
    ]
    server.answers |= {
        "GET /p/models": {"models": models},
        "GET /p/models/pricing": {"prices": prices},
        "POST /q/draw/fast": {
            "status_url": f"{base}/1/status",
            "response_url": f"{base}/1",
            "cancel_url": f"{base}/1/cancel",
        },
        "GET /q/draw/fast/1/status": {"status": "COMPLETED"},
        "GET /q/draw/fast/1": {"images": [{"url": f"{server.url}/file.png"}]},
        "GET /file.png": png(),
        "PUT /q/draw/fast/1/cancel": {},
    }
    keys.put("fal", KEY)
    made = Fal(shelf, keys, f"{server.url}/q", f"{server.url}/p")
    until(lambda: made.told().models)
    return made


def test_fal_says_what_one_costs(fal):
    draw, film = fal.told().models
    assert (draw.price.each, film.price.each) == (0.03, 0.8)
    assert (draw.seeds, len(draw.shapes), film.use) == (True, 5, "video")


def test_fal_makes_one_and_keeps_it(fal, server, shelf):
    (id_,) = fal.draw(Wish(model="draw/fast", words="a lantern", shape="1:1", seed=3), None)
    done = until(lambda: next((e for e in fal.told().works if e.state == "done"), None))
    assert (done.id, done.width, done.cost) == (id_, 4, 0.03)
    assert server.sent("POST /q/draw/fast") == [
        {
            "prompt": "a lantern",
            "image_size": {"width": 992, "height": 992},
            "num_images": 1,
            "seed": 3,
        }
    ]
    assert shelf.spent("fal", done.at[:7]) == 0.03
    # The key goes to the provider, and not to where the file lies.
    ways = {path: headers.get("Authorization") for _, path, headers, _ in server.seen}
    assert ways["/q/draw/fast"] == f"Key {KEY}"
    assert ways["/file.png"] is None


def test_the_key_follows_nobody(fal, server):
    elsewhere = {
        f"{name}_url": "https://example.com/1" for name in ("status", "response", "cancel")
    }
    server.answers["POST /q/draw/fast"] = elsewhere
    with pytest.raises(ConfigError, match="not its own"):
        fal.draw(Wish(model="draw/fast", words="a lantern"), None)
    assert not fal.told().works


def test_one_that_waits_at_fal_can_be_stopped(fal, server, shelf):
    server.answers["GET /q/draw/fast/1/status"] = {"status": "IN_QUEUE"}
    (id_,) = fal.draw(Wish(model="draw/fast", words="a lantern"), None)
    fal.stop(id_)
    done = until(lambda: next((e for e in fal.told().works if e.state == "failed"), None))
    assert done.problem == "it was stopped"
    assert shelf.spent("fal", done.at[:7]) == 0


def test_fal_goes_on_after_a_restart(fal, server, shelf, keys):
    server.answers["GET /q/draw/fast/1/status"] = {"status": "IN_QUEUE"}
    fal.draw(Wish(model="draw/fast", words="a lantern"), None)
    after = Fal(shelf, keys, f"{server.url}/q", f"{server.url}/p")
    server.answers["GET /q/draw/fast/1/status"] = {"status": "COMPLETED"}
    assert until(lambda: any(each.state == "done" for each in after.told().works))
    assert len(server.sent("POST /q/draw/fast")) == 1


# LiteLLM


@pytest.fixture
def litellm(server, shelf, keys):
    info = {"mode": "image_generation", "output_cost_per_image": 0.04}
    server.answers |= {
        "GET /v1/model/info": {
            "data": [
                {"model_name": "painter", "model_info": info},
                {"model_name": "talker", "model_info": {"mode": "chat"}},
            ]
        },
        "POST /v1/images/generations": {"data": [{"b64_json": base64.b64encode(png()).decode()}]},
    }
    keys.put("litellm", KEY)
    keys.place("litellm", server.url)
    made = Gateway(shelf, keys)
    until(lambda: made.told().models)
    return made


def test_a_gateway_draws_and_tells_its_models(litellm, server):
    assert litellm.talkers == ("talker",)
    litellm.draw(Wish(model="painter", words="a lantern", shape="16:9", number=2), None)
    until(lambda: sum(each.state == "done" for each in litellm.told().works) == 2)
    assert server.sent("POST /v1/images/generations")[0]["size"] == "1344x768"


def test_what_a_gateway_had_begun_is_not_paid_for_twice(litellm, server, shelf, keys):
    began = threading.Event()

    def slow(_):
        began.set()
        time.sleep(1)
        return 500

    server.answers["POST /v1/images/generations"] = slow
    litellm.draw(Wish(model="painter", words="a lantern"), None)
    began.wait(5)
    after = Gateway(shelf, keys)
    done = until(lambda: next((e for e in after.told().works if e.state == "failed"), None))
    assert "the service ended" in done.problem
    assert len(server.sent("POST /v1/images/generations")) == 1


@pytest.mark.parametrize(
    "address", ["http://models.example.com", "ftp://x", "https://a b", "http://100.1.2.3"]
)
def test_an_address_where_the_key_would_be_open(address):
    with pytest.raises(ConfigError):
        gateway.plain(address)


def test_addresses():
    assert gateway.plain(" http://workshop:4000/v1/ ") == "http://workshop:4000"
    assert gateway.plain("http://100.100.2.3:4000") == "http://100.100.2.3:4000"
    assert gateway.plain("https://models.example.com") == "https://models.example.com"


# Antigravity


def test_antigravity_gives_what_is_new_in_its_folder(tmp_path, shelf):
    brain = tmp_path / ".gemini/antigravity-cli/brain/talk"
    brain.mkdir(parents=True)
    (brain / "before.png").write_bytes(png(9, 9))
    os.utime(brain / "before.png", (1, 1))
    (tmp_path / "new.png").write_bytes(png())
    program = tmp_path / "agy"
    program.write_text(f"#!/bin/sh\ncp '{tmp_path}/new.png' '{brain}/made.png'\necho '{{}}'\n")
    program.chmod(0o755)
    made = Antigravity(shelf, str(program), tmp_path)
    until(lambda: made.told().models)
    made.draw(Wish(model="nano-banana", words="a lantern"), None)
    done = until(lambda: next((e for e in made.told().works if e.state == "done"), None))
    assert (done.width, done.height, done.cost) == (4, 2, None)


# Keys


def test_a_key_is_for_this_account_alone(tmp_path, keys):
    keys.put("fal", KEY)
    keys.place("litellm", "http://workshop:4000")
    path = tmp_path / "keys/fal.key"
    assert path.stat().st_mode & 0o777 == 0o600
    assert Keys(tmp_path / "keys", in_keychain=False).of("fal") == KEY
    keys.remove("fal")
    assert not path.exists() and not keys.of("fal")
    assert keys.address("litellm")


@pytest.mark.parametrize("key", ["", "short", 'with "quotes" in it', "two\nlines-of-it"])
def test_what_is_no_key(keys, key):
    with pytest.raises(ConfigError):
        keys.put("fal", key)


def test_the_keychain_gets_a_key_on_its_input(tmp_path, monkeypatch):
    kept, calls = {}, []

    def run(argv, *, cwd, timeout, stdin=""):
        from touchstone.command import Result

        calls.append(argv)
        if argv[1] == "-i":
            words = stdin.split()
            kept[words[words.index("-a") + 1]] = words[-1].strip('"')
            return Result(0, "", "")
        name = argv[argv.index("-a") + 1]
        return Result(0, kept[name] + "\n", "") if name in kept else Result(44, "", "")

    monkeypatch.setattr("touchstone.studios.keys.run", run)
    keys = Keys(tmp_path, in_keychain=True)
    keys.put("fal", KEY)
    assert keys.of("fal") == KEY
    assert not any(KEY in part for argv in calls for part in argv)


# All together


@pytest.fixture
def places(tmp_path, server, shelf, fal, keys, monkeypatch):
    monkeypatch.setattr("touchstone.studios.antigravity.shutil.which", lambda _: None)
    monkeypatch.setenv("HOME", str(tmp_path))
    machines = {"den": Machine(name="Den", pictures=server.url), "bare": Machine(name="Bare")}
    shells = dict.fromkeys(machines, lambda _: ["/usr/bin/false"])
    made = Places(machines, Local(machines, shells), lambda *_: [], tmp_path / "pictures", keys)
    made._clouds["@fal"] = made._fal = fal
    made._shelf = shelf
    return made


def nobody(_):
    raise AssertionError("no file was sent")


def test_nothing_is_made_for_money_that_was_not_agreed(places, server):
    wish = Wish(model="draw/fast", words="a lantern", number=2)
    for each in (
        wish,
        wish.model_copy(update={"agreed": True}),
        wish.model_copy(update={"agreed": True, "cost": 0.03}),
        wish.model_copy(update={"cost": 0.06}),
    ):
        with pytest.raises(ConfigError):
            places.draw("@fal", each, nobody)
    assert not server.sent("POST /q/draw/fast")
    made = places.draw("@fal", wish.model_copy(update={"agreed": True, "cost": 0.06}), nobody)
    assert len(made) == 2
    with pytest.raises(ConfigError, match="nobody agreed"):
        places.again("@fal", made[0], Again())
    assert len(places.again("@fal", made[0], Again(agreed=True, cost=0.03))) == 1


def test_only_what_is_there_is_told(places):
    assert [each.id for each in places.told()] == ["den", "@fal"]


def test_setups_say_everything_but_the_key(places):
    told = json.dumps([each.model_dump() for each in places.setups()])
    assert KEY not in told
    assert {each.id: each.is_set for each in places.setups()} == {"fal": True, "litellm": False}


def test_a_key_that_is_refused_is_not_kept(places, server, keys):
    server.answers["GET /p/models/pricing"] = 401
    with pytest.raises(ConfigError, match="does not accept this key"):
        places.set_up("fal", Given(key="another-key-1"))
    assert keys.of("fal") == KEY
    places.take_away("fal")
    assert [each.id for each in places.told()] == ["den"]


# Over HTTP


@pytest.fixture
def control(tmp_path, places):
    made = Control(Settings(machines={"den": Machine(name="Den")}), tmp_path / "control.sqlite")
    made.pictures = places
    return made


def client(control, gate):
    return TestClient(Starlette(routes=drawing.routes(control, gate)), base_url="http://localhost")


def test_everything_that_changes_something_is_noted_without_the_key(control, server, tmp_path):
    app = client(control, Gate((), local=True))
    wish = {"model": "draw/fast", "words": "a lantern", "agreed": True, "cost": 0.03}
    made = app.post("/v1/pictures/@fal", json=wish)
    assert made.status_code == 201
    (id_,) = made.json()["works"]
    until(lambda: any(each["id"] == id_ for each in app.get("/v1/gallery").json()["works"]))
    small = app.get(f"/v1/pictures/@fal/{id_}/0?small=1")
    assert small.headers["content-type"].startswith("image/")
    assert "immutable" in small.headers["cache-control"]
    assert app.post("/v1/setups/fal", json={"key": KEY}).status_code == 204
    gone = app.request("DELETE", "/v1/setups/fal", json={})
    assert gone.status_code == 204
    noted = (tmp_path / "control.sqlite").read_bytes()
    noted += b"".join(each.read_bytes() for each in tmp_path.glob("control.sqlite-wal"))
    assert b"picture asked for" in noted and b"provider set up" in noted
    assert KEY.encode() not in noted
    assert KEY not in app.get("/v1/setups").text


def test_nobody_else_gets_in(control, server):
    app = client(control, Gate(("owner@example.com",), local=False))
    assert app.post("/v1/pictures/@fal", json={}).status_code == 401
    assert app.post("/v1/setups/fal", json={"key": KEY}).status_code == 401
    assert app.get("/v1/gallery").status_code == 401
