"""Runs in the Python that has `mlx-audio`, apart from Touchstone: hears speech with a local model.

A line of JSON comes in with a piece of sound, as 16-bit samples at 16 kHz in base64, and one goes
out with its words. Nothing is kept.
"""

import base64
import json
import os
import sys

os.environ["HF_HUB_OFFLINE"] = "1"


def main(path):
    # What the libraries print must not come between the answers.
    out, sys.stdout = sys.stdout, sys.stderr

    import mlx.core as mx
    import numpy as np
    from mlx_audio.stt import load

    model = load(path)
    # The first time takes longer, and nobody should wait for it in the middle of a word.
    model.generate(mx.zeros(16_000))
    print(json.dumps({"is_ready": True}), file=out, flush=True)
    for line in sys.stdin:
        asked = json.loads(line)
        sound = np.frombuffer(base64.b64decode(asked["sound"]), dtype=np.int16)
        told = model.generate(
            mx.array(sound.astype(np.float32) / 32768), hotwords=asked["names"] or None
        )
        print(json.dumps({"text": told.text.strip()}), file=out, flush=True)


if __name__ == "__main__":
    main(sys.argv[1])
