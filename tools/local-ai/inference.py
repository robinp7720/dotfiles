"""Small bindings to the OpenVINO Python APIs, shared by CLI and benchmarks."""
import os
import socket
import subprocess
import sys
import time
from pathlib import Path

import numpy as np
import openvino as ov

from models import ROOT


def load(kind, device):
    path = ROOT / kind
    cache = str(ROOT / "cache" / device)
    if kind == "search":
        from tokenizers import Tokenizer
        tokenizer = Tokenizer.from_file(str(path / "tokenizer.json"))
        tokenizer.enable_truncation(max_length=128, stride=16)
        tokenizer.enable_padding(length=128, pad_id=1, pad_token="<pad>")
        core = ov.Core()
        model = core.read_model(path / "openvino/openvino_model_qint8_quantized.xml")
        model.reshape({port: [1, 128] for port in model.inputs})
        compiled = core.compile_model(model, device, {"CACHE_DIR": cache})

        def embed(text):
            first = tokenizer.encode(text)
            vectors = []
            for part in [first, *first.overflowing]:
                x = {"input_ids": [part.ids], "attention_mask": [part.attention_mask],
                     "token_type_ids": [part.type_ids]}
                hidden = compiled({k: np.array(v, dtype=np.int64) for k, v in x.items()})[0]
                pooled = hidden[0, :sum(part.attention_mask)].mean(axis=0)
                vectors.append((pooled / np.linalg.norm(pooled)).tolist())
            return vectors

        return embed

    import openvino_genai as genai
    if kind == "voice":
        pipe = genai.WhisperPipeline(str(path), device, CACHE_DIR=cache)

        def transcribe(audio):
            if len(audio) < 4000 or np.max(np.abs(audio)) < 0.003:
                return ""
            return pipe.generate(audio, task="transcribe").texts[0].strip()

        return transcribe

    pipe = genai.LLMPipeline(str(path), device, CACHE_DIR=cache)

    def chat(messages, limit=128):
        history = genai.ChatHistory()
        history.set_messages(messages)
        result = pipe.generate(history, max_new_tokens=limit, do_sample=False)
        limited = result.finish_reasons[0] == genai.GenerationFinishReason.LENGTH
        return result.texts[0].strip(), "length" if limited else "stop"

    return chat


def pipeline(kind):
    device = os.getenv("LOCAL_AI_DEVICE", "auto").upper()
    if device != "AUTO":
        return load(kind, device)
    devices = ov.Core().available_devices
    for candidate in (("GPU", "NPU") if kind == "chat" else ("NPU",)):
        if candidate in devices:
            try:
                return load(kind, candidate)
            except RuntimeError as err:
                print(f"{candidate} load failed. {err}", file=sys.stderr)
    return load(kind, "CPU")


def transcribe_pcm(transcribe, samples):
    audio = np.frombuffer(samples, dtype="<i2").astype(np.float32) / 32768
    return transcribe(audio)


def whisper_worker(listener, idle_seconds=90):
    # The first connection activates the worker while pw-record captures speech.
    # A cancelled recording closes the socket without sending any samples.
    transcribe = pipeline("voice")
    listener.settimeout(idle_seconds)
    while True:
        try:
            client, _ = listener.accept()
        except TimeoutError:
            return
        with client:
            client.settimeout(40)
            try:
                with client.makefile("rb") as stream:
                    samples = stream.read(16000 * 2 * 29 + 1)
                if samples and len(samples) % 2 == 0:
                    text = transcribe_pcm(transcribe, samples)
                    client.sendall(text.encode() + b"\n")
                    del text
            except (OSError, RuntimeError, ValueError):
                # Disconnects during inference are normal cancellations.
                pass
            finally:
                samples = None


def read_audio(path):
    data = subprocess.check_output(["ffmpeg", "-v", "error", "-i", path, "-ac", "1",
                                    "-ar", "16000", "-f", "f32le", "-"])
    return np.frombuffer(data, dtype=np.float32)


def battery():
    bat = Path("/sys/class/power_supply/BAT0")
    try:
        if (bat / "status").read_text().strip() == "Discharging":
            return int((bat / "power_now").read_text()) / 1e6
    except OSError:
        pass
    return None


def benchmark(seconds):
    audio = read_audio("/usr/share/sounds/alsa/Front_Center.wav")
    workloads = {"voice": (audio,), "search": ("How do I charge my laptop?",),
                 "chat": ([{"role": "user", "content": "Count from one to twenty in words."}], 24)}
    for kind, args in workloads.items():
        for device in ov.Core().available_devices:
            run = load(kind, device)
            run(*args)
            watts = []
            start = sample = time.monotonic()
            count = 0
            while time.monotonic() - start < seconds or not count:
                run(*args)
                count += 1
                now = time.monotonic()
                if now - sample >= 1:
                    sample = now
                    if now - start > 2 and (w := battery()) is not None:
                        watts.append(w)
            ms = (now - start) * 1000 / count
            power = f"{np.mean(watts):5.1f} W whole laptop" if watts else "power unavailable"
            print(f"{kind:6} {device:6} {ms:8.1f} ms/request   {count:5} runs   {power}", flush=True)
            del run


if __name__ == "__main__":
    match sys.argv[1:]:
        case ["whisper-worker"]:
            with socket.socket(fileno=3) as listener:
                whisper_worker(listener)
        case ["dictate"]:
            print(transcribe_pcm(pipeline("voice"), sys.stdin.buffer.read()))
        case ["transcribe", path]:
            print(pipeline("voice")(read_audio(path)))
        case ["chat", prompt]:
            print(pipeline("chat")([{"role": "user", "content": prompt}])[0])
        case ["benchmark", seconds]:
            benchmark(int(seconds))
        case ["serve", port]:
            from api import serve
            serve(pipeline("chat"), int(port))
        case _:
            sys.exit("Use local-ai --help")
