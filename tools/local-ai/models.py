"""Model downloads are explicit. Inference uses only local files."""
import os
from pathlib import Path

ROOT = Path(os.getenv("XDG_DATA_HOME", Path.home() / ".local/share")) / "local-ai"
MODELS = {
    "voice": ("OpenVINO/whisper-base-int8-ov", "0606293f0511136ada21755a265492f623a934b8"),
    "search": ("sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2",
               "e8f8c211226b894fcb81acc59f3b34ba3efd5f42"),
    "chat": ("OpenVINO/Qwen2.5-1.5B-Instruct-int4-ov", "4d14c299e35d8b74e3471f9e92bd1377fae50736"),
}

if __name__ == "__main__":
    from huggingface_hub import snapshot_download
    for name, (repo, revision) in MODELS.items():
        print(f"Downloading {name} from {repo}", flush=True)
        patterns = (["openvino/openvino_model_qint8_quantized.*", "tokenizer.json"]
                    if name == "search" else ["*.bin", "*.xml", "*.json", "merges.txt"])
        snapshot_download(repo, revision=revision, local_dir=ROOT/name, allow_patterns=patterns)
