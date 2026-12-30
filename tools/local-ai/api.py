"""A single local model with a non-streaming chat completions endpoint."""
import json
import time
import uuid
from http.server import BaseHTTPRequestHandler, HTTPServer

MODEL = "Qwen2.5-1.5B-Instruct"


def parse_request(data):
    if not isinstance(data, dict) or data.get("model", MODEL) != MODEL:
        raise ValueError("Unknown model")
    if data.get("stream") or data.get("tools"):
        raise ValueError("Streaming and tools are unsupported")
    messages = data.get("messages")
    if not isinstance(messages, list) or not messages:
        raise ValueError("Expected messages")
    for item in messages:
        if (not isinstance(item, dict) or item.get("role") not in ("system", "user", "assistant")
                or not isinstance(item.get("content"), str)):
            raise ValueError("Expected text messages")
    limit = data.get("max_completion_tokens", data.get("max_tokens", 128))
    if type(limit) is not int or not 1 <= limit <= 512:
        raise ValueError("Expected 1 to 512 output tokens")
    return messages, limit


class Handler(BaseHTTPRequestHandler):
    timeout = 10

    def reply(self, body, code=200):
        encoded = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)

    def permitted(self):
        host = self.headers.get("Host", "").split(":")[0]
        if host not in ("127.0.0.1", "localhost") or "Origin" in self.headers:
            self.reply({"error": {"message": "Local CLI clients only"}}, 403)
            return False
        return True

    def do_GET(self):
        if not self.permitted():
            return
        if self.path != "/v1/models":
            return self.send_error(404)
        self.reply({"object": "list", "data": [{"id": MODEL, "object": "model",
                                               "created": 0, "owned_by": "local"}]})

    def do_POST(self):
        if not self.permitted():
            return
        if self.path != "/v1/chat/completions":
            return self.send_error(404)
        try:
            n = int(self.headers.get("Content-Length", 0))
            if self.headers.get_content_type() != "application/json" or not 0 < n <= 65536:
                raise ValueError("Expected JSON up to 64 KiB")
            messages, limit = parse_request(json.loads(self.rfile.read(n)))
        except (ValueError, RecursionError) as err:
            return self.reply({"error": {"message": str(err)}}, 400)
        try:
            answer, reason = self.server.chat(messages, limit)
        except (RuntimeError, ValueError):
            return self.reply({"error": {"message": "Generation failed. Try a shorter prompt."}}, 422)
        self.reply({"id": "chatcmpl-" + uuid.uuid4().hex, "object": "chat.completion",
                    "created": int(time.time()), "model": MODEL, "choices": [{
                        "index": 0, "message": {"role": "assistant", "content": answer},
                        "finish_reason": reason}]})


def serve(chat, port):
    with HTTPServer(("127.0.0.1", port), Handler) as server:
        server.chat = chat
        print(f"Serving {MODEL} at http://127.0.0.1:{port}/v1", flush=True)
        server.serve_forever()
