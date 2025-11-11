#!/usr/bin/env bash
set -euo pipefail

# NOTE: This script is written to run as the non-root `vscode` user; see
# `.devcontainer/DEVCONTAINER.md` for details about CONDARC/CONDA_ENVS_PATH and
# other non-root conda behavior.

# This post-create script is written to be safe when executed as the non-root
# `vscode` user inside the devcontainer. It will also work when run as root but
# will chown created artifacts to the `vscode` user so subsequent non-root runs
# work.

MINIFORGE_DIR_DEFAULT="$HOME/miniforge3"
CONDA_ENV_NAME="gpuenv"
ENV_YML_PATH="/workspace/environment.yml"

# If running as root inside the container, install into the vscode home and
# ensure final ownership is vscode:vscode. Otherwise install into the current
# user's home.
if [ "$(id -u)" -eq 0 ]; then
  TARGET_USER="vscode"
  TARGET_UID=1000
  TARGET_GID=1000
  MINIFORGE_DIR="/home/${TARGET_USER}/miniforge3"
  echo ">>> Running as root: will install Miniforge to ${MINIFORGE_DIR} and chown to ${TARGET_USER}"
else
  MINIFORGE_DIR="$MINIFORGE_DIR_DEFAULT"
  TARGET_USER="$(id -un)"
  TARGET_UID="$(id -u)"
  TARGET_GID="$(id -g)"
  echo ">>> Running as user ${TARGET_USER}: installing to ${MINIFORGE_DIR}"
fi

# Make sure we use user-local XDG dirs so we don't try to write into host-owned
# locations like a bind-mounted workspace.
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_CONFIG_HOME="$HOME/.config"
export CONDA_PKGS_DIRS="$MINIFORGE_DIR/pkgs"

# Prevent conda from reading or expanding config/search paths that may point
# at the bind-mounted workspace. Point CONDARC and conda env/pkgs locations to
# the Miniforge prefix so conda won't try to stat /workspace during startup.
export CONDARC="$MINIFORGE_DIR/condarc"
export CONDA_ENVS_PATH="$MINIFORGE_DIR/envs"
export CONDA_PKGS_DIRS="$MINIFORGE_DIR/pkgs"
export CONDA_NO_PLUGINS=true
export CONDA_ALWAYS_YES=true

if [ -d "$MINIFORGE_DIR" ]; then
  echo ">>> Miniforge already present at $MINIFORGE_DIR"
else
  echo ">>> Installing Miniforge to $MINIFORGE_DIR"
  curl -fsSL -o /tmp/Miniforge3.sh https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh
  bash /tmp/Miniforge3.sh -b -p "$MINIFORGE_DIR"
  rm -f /tmp/Miniforge3.sh
  if [ "$(id -u)" -eq 0 ]; then
    echo ">>> Chowning Miniforge directory to ${TARGET_USER}:${TARGET_USER}"
    chown -R ${TARGET_UID}:${TARGET_GID} "$MINIFORGE_DIR"
  fi
fi

export PATH="$MINIFORGE_DIR/bin:$PATH"
CONDA="$MINIFORGE_DIR/bin/conda"

echo ">>> Ensuring conda is usable"
$CONDA --version

echo ">>> Creating/updating conda env '${CONDA_ENV_NAME}'"
# Run conda operations from inside the Miniforge prefix to avoid trying to
# chdir into the bind-mounted workspace (which may be host-owned and not
# writable by the container user). This prevents PermissionError from
# multiprocessing.spawn.
OLD_PWD="$(pwd)"
cd "$MINIFORGE_DIR"
if $CONDA env list | awk '{print $1}' | grep -qx "${CONDA_ENV_NAME}"; then
  echo ">>> Env ${CONDA_ENV_NAME} exists"
else
  # Prefer environment.yml in workspace if it's readable; otherwise create
  # a minimal python env. Large/deep environment.yml files can cause the
  # SAT-based solver to spend a very long time solving. Use a bounded
  # timeout and fall back to a fast path if the solver stalls or fails.
  SOLVE_TIMEOUT="${SOLVE_TIMEOUT:-900}" # seconds (default 15m)
  TIMEOUT_CMD="timeout --preserve-status --kill-after=30s ${SOLVE_TIMEOUT}s"
  DEBUG_LOG="/tmp/conda-solver-debug.log"

  # Prefer mamba (libmamba) where available - it's much faster than the
  # default conda SAT solver for typical large envs. If mamba is not
  # installed in the Miniforge prefix, try to install it locally first.
  MAMBA="$MINIFORGE_DIR/bin/mamba"
  if [ ! -x "$MAMBA" ]; then
    echo ">>> mamba not found in prefix; attempting to install mamba into ${MINIFORGE_DIR}"
    # Try to install mamba quietly; don't fail the whole script on failure.
    if $CONDA install -y -c conda-forge mamba; then
      echo ">>> mamba installed"
    else
      echo ">>> Warning: failed to install mamba; will fall back to conda if needed"
    fi
  fi

  if [ -r "$ENV_YML_PATH" ]; then
    echo ">>> Attempting declarative env create from $ENV_YML_PATH (timeout: ${SOLVE_TIMEOUT}s)"
    # First try mamba if present
    if [ -x "$MAMBA" ]; then
      echo ">>> Using mamba for env create"
      # Capture debug output for post-mortem if the solve times out or fails
      if ${TIMEOUT_CMD} "$MAMBA" env create -f "$ENV_YML_PATH" -n "$CONDA_ENV_NAME" --debug 2>&1 | tee "$DEBUG_LOG"; then
        echo ">>> Mamba env create completed successfully"
      else
        rc=${PIPESTATUS[0]:-1}
        echo ">>> Mamba env create failed or timed out (rc=$rc). Falling back to conda fast path. Log: $DEBUG_LOG"
        echo ">>> Creating minimal python env ${CONDA_ENV_NAME} (fast path)"
        $CONDA create --solver classic -n "$CONDA_ENV_NAME" python=3.9 -y
      fi
    else
      echo ">>> Mamba not available; falling back to conda env create (classic solver)"
      if ${TIMEOUT_CMD} $CONDA env create --solver classic -f "$ENV_YML_PATH" -n "$CONDA_ENV_NAME" --debug 2>&1 | tee "$DEBUG_LOG"; then
        echo ">>> Conda env create completed successfully"
      else
        rc=${PIPESTATUS[0]:-1}
        echo ">>> Conda env create failed or timed out (rc=$rc). Falling back to fast path. Log: $DEBUG_LOG"
        echo ">>> Creating minimal python env ${CONDA_ENV_NAME} (fast path)"
        $CONDA create --solver classic -n "$CONDA_ENV_NAME" python=3.9 -y
      fi
    fi

    # If we created a minimal env as a fallback, attempt to extract pip: deps
    # from environment.yml and install them into the env to approximate the
    # requested workspace environment.
    if [ -f "$DEBUG_LOG" ]; then
      echo ">>> Solver debug log available at $DEBUG_LOG"
    fi
    if command -v awk >/dev/null 2>&1 && [ -r "$ENV_YML_PATH" ]; then
      pip_packages=$(awk '/^pip:/{flag=1; next} /^[^ ]/{flag=0} flag && /^[[:space:]]+-/{gsub(/^[[:space:]]*-[[:space:]]*/,"",$0); print $0}' "$ENV_YML_PATH" | xargs || true)
      if [ -n "$pip_packages" ]; then
        echo ">>> Installing pip packages from environment.yml into ${CONDA_ENV_NAME}: $pip_packages"
        $CONDA run -n "$CONDA_ENV_NAME" python -m pip install --no-cache-dir $pip_packages || true
      fi
    fi
  else
    echo ">>> No readable environment.yml at $ENV_YML_PATH — creating minimal env"
    $CONDA create --solver classic -n "$CONDA_ENV_NAME" python=3.9 -y
  fi
fi

echo ">>> Upgrading pip inside ${CONDA_ENV_NAME} and installing PyTorch (cu129)"
${CONDA} run -n "$CONDA_ENV_NAME" python -m pip install --upgrade pip

# Install PyTorch using the cu129 index so we pick a wheel compatible with the
# host driver/CUDA runtime. Keep this step explicit (pip) because conda-forge
# may not provide the exact CUDA build we want for maximal compatibility.
${CONDA} run -n "$CONDA_ENV_NAME" python -m pip install --no-cache-dir --index-url https://download.pytorch.org/whl/cu129 torch torchvision --prefer-binary || \
  echo ">>> Warning: pip install of torch failed — you may need to rerun with network access or adjust wheel index"

echo ">>> Installing development packages (jupyterlab)"
${CONDA} run -n "$CONDA_ENV_NAME" python -m pip install --no-cache-dir jupyterlab || true

# Explicit GPU check inside the container
echo ">>> Checking NVIDIA visibility inside the container"
if command -v nvidia-smi >/dev/null 2>&1; then
  echo ">>> nvidia-smi output:" 
  nvidia-smi || true
else
  echo "*** WARNING: nvidia-smi not found inside container. Ensure the host has the NVIDIA Container Toolkit installed and that the container is started with --gpus all."
fi

echo ">>> Verifying PyTorch can see GPUs inside the container (using ${CONDA_ENV_NAME})"
${CONDA} run -n "$CONDA_ENV_NAME" python - <<'PY'
import torch,sys
print('python exe:', sys.executable)
print('torch version:', getattr(torch, '__version__', None))
print('torch.version.cuda:', getattr(torch.version,'cuda',None))
print('torch.cuda.is_available():', torch.cuda.is_available())
print('torch.cuda.device_count():', torch.cuda.device_count())
if torch.cuda.is_available():
    try:
        print('device 0 name:', torch.cuda.get_device_name(0))
    except Exception as e:
        print('could not get device name:', e)
PY

if [ "$(id -u)" -eq 0 ]; then
  echo ">>> Ensuring ownership of Miniforge and envs is ${TARGET_USER}:${TARGET_USER}"
  chown -R ${TARGET_UID}:${TARGET_GID} "$MINIFORGE_DIR"
fi

echo ">>> Devcontainer post-create finished. To use the env: export PATH=$MINIFORGE_DIR/bin:$PATH; conda activate $CONDA_ENV_NAME"
