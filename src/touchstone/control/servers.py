"""Runs on a machine and says which servers with models answer there, as JSON.

It is sent over the line and not installed, so it is plain Python of any version from 3.9. It tries
the usual ports of this machine itself, and the addresses its owner wrote down. No other machine is
looked for. Given `load` or `unload`, it tells one of them to do that.
"""

import json
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

#: Where Splash and vLLM, llama-server, Ollama, LM Studio and ComfyUI answer by themselves.
PORTS = (8000, 8080, 11434, 1234, 8188)
PATIENCE = 2
#: Nothing that is here is asked through a proxy.
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def ask(url, body=None, patience=PATIENCE):
    data = None if body is None else json.dumps(body).encode()
    asked = urllib.request.Request(url, data=data, headers={"Content-Type": "application/json"})
    with OPENER.open(asked, timeout=patience) as answer:
        return json.loads(answer.read(4_000_000) or b"{}")


def tried(url, body=None):
    try:
        return ask(url, body)
    except (OSError, ValueError):
        return None


def whole(value):
    return int(value) if isinstance(value, (int, float)) and value > 0 else 0


def model(name, state, size=0, memory=0, context=0, sees=False, speed=0):
    return {
        "name": str(name)[:200],
        "state": state,
        "size": whole(size),
        "memory": whole(memory),
        "context": whole(context),
        "sees": bool(sees),
        "speed": round(float(speed or 0), 1),
    }


def ollama(url):
    if not isinstance((tried(url + "/api/version") or {}).get("version"), str):
        return None
    loaded = {each["name"]: each for each in (tried(url + "/api/ps") or {}).get("models") or ()}
    models = []
    for each in (tried(url + "/api/tags") or {}).get("models") or ():
        now = loaded.get(each["name"])
        memory = (now.get("size_vram") or now.get("size")) if now else 0
        context = now.get("context_length") if now else 0
        models.append(
            model(each["name"], "loaded" if now else "asleep", each.get("size"), memory, context)
        )
    return {"kind": "Ollama", "models": models, "loads": True, "unloads": True}


def lm_studio(url):
    told = tried(url + "/api/v1/models")
    if not isinstance(told, dict) or not isinstance(told.get("models"), list):
        return None
    models = []
    for each in told["models"]:
        if each.get("type") != "llm":
            continue
        now = each.get("loaded_instances") or ()
        models.append(
            model(
                each["key"],
                "loaded" if now else "asleep",
                size=each.get("size_bytes"),
                context=now[0]["config"]["context_length"] if now else each["max_context_length"],
                sees=(each.get("capabilities") or {}).get("vision"),
            )
        )
    return {"kind": "LM Studio", "models": models, "loads": True, "unloads": True}


def speed_of(url):
    """Tokens in a second, which llama-server counts where it was told to."""
    try:
        with OPENER.open(url + "/metrics", timeout=PATIENCE) as answer:
            lines = answer.read(1_000_000).decode("utf-8", "replace").splitlines()
        name = "llamacpp:predicted_tokens_seconds "
        return next((float(each[len(name) :]) for each in lines if each.startswith(name)), 0)
    except (OSError, ValueError):
        return 0


def others(url):
    """Those that only speak the API of OpenAI, told apart by what they say about themselves."""
    told = tried(url + "/v1/models")
    if not isinstance(told, dict) or not isinstance(told.get("data"), list):
        return None
    about = told["data"]
    makers = {each.get("owned_by") for each in about}
    kind, state, context, speed = "OpenAI API", "loaded", 0, 0
    if "splash" in makers:
        kind = "Splash"
        if (tried(url + "/status") or {}).get("ready") is False:
            state = "loading"
    elif "vllm" in makers:
        kind = "vLLM"
    elif "llamacpp" in makers:
        kind, props = "llama.cpp", tried(url + "/props") or {}
        state = "asleep" if props.get("is_sleeping") else "loaded"
        speed = speed_of(url)
        context = (props.get("default_generation_settings") or {}).get("n_ctx") or 0
    models = []
    for each in about:
        meta = each.get("meta") or {}
        own = each.get("status") or {}
        now = {"unloaded": "asleep", "loading": "loading", "sleeping": "asleep"}
        models.append(
            model(
                each["id"],
                now.get(own.get("value"), state) if isinstance(own, dict) else state,
                size=meta.get("size"),
                context=each.get("max_model_len")
                or each.get("context_length")
                or context
                or meta.get("n_ctx_train"),
                sees=each.get("vision"),
                speed=speed,
            )
        )
    return {"kind": kind, "models": models, "loads": False, "unloads": False}


def comfy(url):
    told = tried(url + "/system_stats")
    if not isinstance(told, dict) or "comfyui_version" not in (told.get("system") or {}):
        return None
    return {"kind": "ComfyUI", "models": [], "loads": False, "unloads": False}


def look(url):
    url = url.rstrip("/")
    for each in (ollama, lm_studio, comfy, others):
        try:
            found = each(url)
        except (KeyError, TypeError, ValueError, AttributeError):
            continue
        if found:
            return dict(found, url=url)
    return None


def found(urls):
    """One line of the system for each port that is closed, so most of them cost nothing."""
    usual = [f"http://127.0.0.1:{port}" for port in PORTS]
    every = list(dict.fromkeys([*urls, *usual]))
    with ThreadPoolExecutor(max_workers=len(every)) as pool:
        return [each for each in pool.map(look, every) if each]


def change(what, url, name):
    """Brings a model into memory, or takes it out, where the server lets others do that."""
    server = look(url)
    if server is None:
        return "the server does not answer"
    if name not in {each["name"] for each in server["models"]} or not server[what + "s"]:
        return "this server does not offer that"
    try:
        if server["kind"] == "Ollama":
            keep = {} if what == "load" else {"keep_alive": 0}
            ask(url + "/api/generate", dict({"model": name}, **keep), 300)
        elif what == "load":
            ask(url + "/api/v1/models/load", {"model": name}, 300)
        else:
            listed = ask(url + "/api/v1/models")["models"]
            for each in next(one for one in listed if one["key"] == name)["loaded_instances"]:
                ask(url + "/api/v1/models/unload", {"instance_id": each["id"]}, 300)
    except (OSError, ValueError) as error:
        return f"the server refused it: {error}"
    return ""


def main(told):
    if told["what"] == "look":
        return {"servers": found(told["urls"])}
    return {"problem": change(told["what"], told["url"], told["name"])}
