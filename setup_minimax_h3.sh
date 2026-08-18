#!/usr/bin/env bash
set -Eeuo pipefail

echo "=================================================="
echo " MiniMax H3 / ComfyUI 5090 Setup"
echo "=================================================="

WORKSPACE="${WORKSPACE:-/workspace}"
COMFYUI_DIR="${WORKSPACE}/ComfyUI"
CUSTOM_NODES="${COMFYUI_DIR}/custom_nodes"

# 네가 실제로 사용했던 MiniMaxH3-Cache 커밋
MINIMAX_CACHE_COMMIT="8a45e096a2a05c140dd4d909eb74e4279b673819"

# 네가 사용하던 SageAttention 버전
SAGE_VERSION="2.2.0"

echo
echo "[0/6] Checking environment..."

if [[ ! -d "${COMFYUI_DIR}" ]]; then
    echo "[ERROR] ComfyUI not found: ${COMFYUI_DIR}"
    exit 1
fi

if [[ ! -d "/venv/main" ]]; then
    echo "[ERROR] /venv/main not found"
    exit 1
fi

source /venv/main/bin/activate

mkdir -p "${CUSTOM_NODES}"

echo
echo "Python:"
python --version

echo
echo "PyTorch / CUDA / GPU:"
python - <<'PY'
import sys
import torch

print("Python :", sys.version.split()[0])
print("Torch  :", torch.__version__)
print("CUDA   :", torch.version.cuda)

if torch.cuda.is_available():
    print("GPU    :", torch.cuda.get_device_name(0))
    print("VRAM   :", round(torch.cuda.get_device_properties(0).total_memory / 1024**3, 2), "GiB")
else:
    print("GPU    : CUDA NOT AVAILABLE")
PY

# --------------------------------------------------
# 1. ComfyUI requirements
# --------------------------------------------------

echo
echo "[1/6] Updating ComfyUI requirements..."

cd "${COMFYUI_DIR}"

if [[ -f "requirements.txt" ]]; then
    uv pip install --no-cache-dir -r requirements.txt
fi

# --------------------------------------------------
# 2. KJNodes
# --------------------------------------------------

echo
echo "[2/6] Installing ComfyUI-KJNodes..."

KJ_DIR="${CUSTOM_NODES}/ComfyUI-KJNodes"

if [[ ! -d "${KJ_DIR}/.git" ]]; then
    git clone https://github.com/kijai/ComfyUI-KJNodes.git "${KJ_DIR}"
else
    echo "KJNodes already exists."
fi

if [[ -f "${KJ_DIR}/requirements.txt" ]]; then
    uv pip install \
        --no-cache-dir \
        -r "${KJ_DIR}/requirements.txt"
fi

# --------------------------------------------------
# 3. MiniMax H3 Cache
# --------------------------------------------------

echo
echo "[3/6] Installing ComfyUI-MiniMaxH3-Cache..."

CACHE_DIR="${CUSTOM_NODES}/ComfyUI-MiniMaxH3-Cache"

if [[ ! -d "${CACHE_DIR}/.git" ]]; then
    git clone \
        https://github.com/lihaoyun6/ComfyUI-MiniMaxH3-Cache.git \
        "${CACHE_DIR}"
fi

cd "${CACHE_DIR}"

git fetch --all --tags

git checkout "${MINIMAX_CACHE_COMMIT}"

echo "MiniMaxH3-Cache commit:"
git rev-parse HEAD

# --------------------------------------------------
# 4. Apply your MiniMax H3 compatibility patch
# --------------------------------------------------

echo
echo "[4/6] Applying MiniMaxH3-Cache compatibility patch..."

CACHE_INIT="${CACHE_DIR}/__init__.py"
CACHE_BACKUP="${CACHE_DIR}/__init__.py.original"

if [[ ! -f "${CACHE_INIT}" ]]; then
    echo "[ERROR] ${CACHE_INIT} not found"
    exit 1
fi

if [[ ! -f "${CACHE_BACKUP}" ]]; then
    cp "${CACHE_INIT}" "${CACHE_BACKUP}"
fi

python - <<PY
from pathlib import Path

p = Path("${CACHE_INIT}")
s = p.read_text()

old = """        slope_a = minimax_model.time_shift_slope(sigma_v, shift_v, shift_a).to(audio_out.dtype)
        return [-video_out.to(video_x.dtype), (-slope_a) * audio_out.to(audio_x.dtype)]
"""

new = """        return [-video_out.to(video_x.dtype), -audio_out.to(audio_x.dtype)]
"""

if new in s:
    print("Cache patch already applied.")
elif old in s:
    p.write_text(s.replace(old, new))
    print("Cache patch applied successfully.")
else:
    raise SystemExit(
        "Expected MiniMaxH3-Cache code block was not found. "
        "No modification was made."
    )
PY

# --------------------------------------------------
# 5. SageAttention 2.2.0
# --------------------------------------------------

echo
echo "[5/6] Installing SageAttention ${SAGE_VERSION}..."

if python - <<'PY'
try:
    import sageattention
    print("SageAttention already installed.")
    print("Version:", getattr(sageattention, "__version__", "unknown"))
except Exception:
    raise SystemExit(1)
PY
then
    echo "Keeping existing SageAttention installation."
else
    # RTX 5090 / Blackwell requires CUDA >= 12.8.
    export MAX_JOBS="${MAX_JOBS:-8}"
    export NVCC_APPEND_FLAGS="${NVCC_APPEND_FLAGS:---threads 8}"

    uv pip install \
        --no-cache-dir \
        --no-build-isolation \
        "sageattention==${SAGE_VERSION}"
fi

# --------------------------------------------------
# 6. Final verification
# --------------------------------------------------

echo
echo "[6/6] Final verification..."

python - <<'PY'
import sys
import torch

print("==================================================")
print(" Python / Torch")
print("==================================================")
print("Python :", sys.version.split()[0])
print("Torch  :", torch.__version__)
print("CUDA   :", torch.version.cuda)

if torch.cuda.is_available():
    print("GPU    :", torch.cuda.get_device_name(0))
    props = torch.cuda.get_device_properties(0)
    print("VRAM   :", round(props.total_memory / 1024**3, 2), "GiB")
else:
    raise SystemExit("CUDA is not available.")

print()
print("==================================================")
print(" SageAttention")
print("==================================================")

try:
    import sageattention
    print("Status : OK")
    print("Version:", getattr(sageattention, "__version__", "unknown"))
except Exception as e:
    raise SystemExit(f"SageAttention import failed: {e}")
PY

echo
echo "=================================================="
echo " Installed custom nodes"
echo "=================================================="

ls -ld \
    "${CUSTOM_NODES}/ComfyUI-KJNodes" \
    "${CUSTOM_NODES}/ComfyUI-MiniMaxH3-Cache"

echo
echo "=================================================="
echo " MiniMax H3 setup complete"
echo "=================================================="
echo
echo "Recommended COMFYUI_ARGS:"
echo
echo '--disable-auto-launch --disable-xformers --use-sage-attention --port 18188 --enable-cors-header'
echo
