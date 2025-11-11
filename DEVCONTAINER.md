## Devcontainer for GPU development (A100)

This repository includes a GPU-capable devcontainer that lets developers open the project inside a Docker container with access to host NVIDIA GPUs and an isolated conda-based Python environment.

### Purpose
- Provide a reproducible development environment with access to the host NVIDIA GPUs (A100 80GB in this host).
- Install Miniforge and create an isolated conda environment (`gpuenv`) with a GPU-enabled PyTorch build.
- Expose a ready-to-use environment for VS Code (Python + JupyterLab + common dev tooling).

### Where the files are
- `.devcontainer/devcontainer.json` — VS Code devcontainer configuration.
- `.devcontainer/Dockerfile` — image build instructions (uses an NVIDIA CUDA base image).
- `.devcontainer/devcontainer-post-create.sh` — post-create script that installs Miniforge, creates `gpuenv`, installs PyTorch and Jupyter, and runs verification.
- `DEVCONTAINER.md` — this file (how-to + troubleshooting).

### How it is used (recommended)
1. Open the project in VS Code.
2. Ensure you have the "Dev Containers" (Remote - Containers) extension installed locally.
3. Command Palette → "Dev Containers: Reopen in Container" (or use the green remote indicator → Reopen in Container).
4. VS Code will build the image from `.devcontainer/Dockerfile` and run the container. The `postCreateCommand` runs after container start to set up the conda env and packages.

Notes:
- The devcontainer configuration requests GPU access via `runArgs: ["--gpus","all"]`. The Docker host must have the NVIDIA Container Toolkit installed and the NVIDIA drivers present (this host is already configured).
- The workspace inside the container is mounted at `/workspace`.

### How the image is built
- Dockerfile builds a minimal development image on top of an NVIDIA CUDA base (so CUDA libraries are available inside the container).
- `devcontainer-post-create.sh` is copied into the image and executed after the container starts (via `postCreateCommand`) to perform heavier installs (Miniforge, conda env, pip wheels). Keeping heavy installs in the post-create step speeds iterative image rebuilds.

### What the post-create script does
- Installs Miniforge to `/home/vscode/miniforge3` (container user home) if missing.
- Creates a conda environment named `gpuenv` (Python 3.9 by default).
- Installs PyTorch wheels and supporting NVIDIA runtime wheels appropriate for the host (the script currently uses cu129-compatible pip wheel index as used during validation).
- Installs JupyterLab.
- Runs `nvidia-smi` and a short Python verification script to confirm `torch.cuda.is_available()` and `torch.cuda.device_count()`.

### Common commands (copyable)
Build the Docker image locally (manual build):
```bash
docker build -t devcontainer-gpu -f .devcontainer/Dockerfile .
```
Run the post-create script manually inside a container (non-root):
```bash
docker run --rm --gpus all -v "$PWD":/workspace -w /workspace devcontainer-gpu \
  /bin/bash -lc "/tmp/devcontainer-post-create.sh"
```
If the post-create fails due to host mount permissions, run as root once then chown created files:
```bash
docker run --rm --gpus all --user 0 -v "$PWD":/workspace -w /workspace devcontainer-gpu \
  /bin/bash -lc "/tmp/devcontainer-post-create.sh"
# Then fix miniforge ownership so vscode user can use it later
docker run --rm --gpus all --user 0 -v "$PWD":/workspace -w /workspace devcontainer-gpu \
  /bin/bash -lc "chown -R 1000:1000 /home/vscode/miniforge3"
```
Verify GPU from inside the installed conda env:
```bash
/home/vscode/miniforge3/envs/gpuenv/bin/python -c "import torch; print('cuda available:', torch.cuda.is_available()); print('count:', torch.cuda.device_count()); print(torch.cuda.get_device_name(0) if torch.cuda.is_available() else '')"
```
Host verification commands:
```bash
nvidia-smi
nvidia-container-cli info
docker --version
```

### Permission and ownership notes
- A common failure mode is permission errors when creating conda environments or writing to `$XDG_CONFIG_HOME/conda` because the workspace is a host bind-mount owned by a different UID/GID than the container `vscode` user (UID 1000).
- Solutions:
  1. If acceptable, change host ownership of the workspace to UID/GID 1000:
     ```bash
     sudo chown -R 1000:1000 /path/to/workspace
     ```
     (This makes the container `vscode` user able to write to the bind mount.)
  2. Preferable when you cannot chown the host workspace: update the post-create script to avoid writing to host-owned locations, install Miniforge only into `/home/vscode` and avoid workspace writes, or run the post-create once as root then chown created artifacts to `vscode`.

### Troubleshooting
- Devcontainer build fails with a `chmod` or `copy` error: ensure `COPY` and `chmod` steps in `Dockerfile` run as `root` (before switching to the non-root user) so file ownership/permission modifications succeed.
- Post-create fails with `PermissionError` on `/workspace` or conda config: see the Permission notes above.
- Container cannot see GPUs: verify host `nvidia-container-toolkit` is installed and Docker is configured to allow `--gpus`. On the host run `nvidia-container-cli info` and `nvidia-smi` to confirm.
- Copilot or other VS Code extension errors after UID/GID changes: ensure `~/.vscode-server` ownership and permissions are correct on the host (chown back to your user and set directories to 755/files to 644 as needed).

### Updating packages and reproducibility
- For deterministic Python environments consider adding an `environment.yml` (for conda) or `requirements.txt` and using it in the post-create script or in the Docker build so dependency installation is reproducible.
- To update OS-level packages, edit `.devcontainer/Dockerfile` and rebuild the image:
```bash
docker build -t devcontainer-gpu -f .devcontainer/Dockerfile .
```
- To force VS Code to re-run the `postCreateCommand`, in VS Code open the Command Palette and choose "Dev Containers: Rebuild Container".

### Security notes
- The post-create script downloads and runs installers (Miniforge, pip wheels). Review and pin downloads when used in production or shared images.
- Avoid running the post-create script repeatedly as `root` unless necessary — prefer to chown artifacts and use `vscode` (non-root) for normal development.

### Next steps / recommendations
- Consider adding an `environment.yml` to the repo to pin conda dependencies.
- Consider making `devcontainer-post-create.sh` fully non-root-safe: detect writable paths, avoid writing to host-owned directories, and gracefully skip steps that need privileged access.
- Optionally add TensorFlow GPU install if needed (note: TF wheel compatibility must match driver/CUDA versions).
