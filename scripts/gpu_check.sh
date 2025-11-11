#!/usr/bin/env bash
# Quick GPU check wrapper: prints nvidia-smi and runs the discovery python script.
set -euo pipefail

echo "== nvidia-smi =="
if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi
else
  echo "nvidia-smi not found on PATH"
fi

echo
echo "== python GPU discovery (scripts/gpu_discovery.py) =="
if command -v python3 >/dev/null 2>&1; then
  python3 scripts/gpu_discovery.py || true
else
  echo "python3 not found"
fi

echo
echo "== torch quick check =="
python3 - <<'PY'
import sys
try:
    import torch
    print('torch:', torch.__version__)
    try:
        print('cuda_available:', torch.cuda.is_available())
        print('device_count:', torch.cuda.device_count())
        if torch.cuda.device_count() > 0:
            print('device0_name:', torch.cuda.get_device_name(0))
    except Exception as e:
        print('torch cuda check failed:', e)
except Exception as e:
    print('import torch failed:', e)
    sys.exit(2)
PY
