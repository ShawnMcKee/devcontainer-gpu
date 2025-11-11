#!/usr/bin/env python3
"""Small GPU discovery helper.

Attempts to use pynvml, falls back to torch, then nvidia-smi.
Prints a machine-readable summary for quick checks.
"""
import json
import shutil
import subprocess
import sys

def try_pynvml():
    try:
        import pynvml
    except Exception:
        return None
    try:
        pynvml.nvmlInit()
        count = pynvml.nvmlDeviceGetCount()
        gpus = []
        for i in range(count):
            h = pynvml.nvmlDeviceGetHandleByIndex(i)
            name = pynvml.nvmlDeviceGetName(h)
            if isinstance(name, bytes):
                name = name.decode('utf-8', errors='ignore')
            mem = pynvml.nvmlDeviceGetMemoryInfo(h).total
            gpus.append({'index': i, 'name': name, 'memory_total_bytes': int(mem)})
        return {'source': 'pynvml', 'count': count, 'gpus': gpus}
    except Exception:
        return None

def try_torch():
    try:
        import torch
    except Exception:
        return None
    try:
        available = torch.cuda.is_available()
        count = torch.cuda.device_count()
        gpus = []
        for i in range(count):
            try:
                gpus.append({'index': i, 'name': torch.cuda.get_device_name(i)})
            except Exception:
                gpus.append({'index': i, 'name': None})
        return {'source': 'torch', 'available': bool(available), 'count': count, 'gpus': gpus}
    except Exception:
        return None

def try_nvidia_smi():
    if not shutil.which('nvidia-smi'):
        return None
    try:
        out = subprocess.check_output(['nvidia-smi', '--query-gpu=index,name,memory.total', '--format=csv,noheader,nounits'], text=True)
        gpus = []
        for line in out.strip().splitlines():
            parts = [p.strip() for p in line.split(',')]
            if len(parts) >= 3:
                try:
                    idx = int(parts[0])
                except Exception:
                    idx = None
                try:
                    mem = int(parts[2])
                except Exception:
                    mem = None
                gpus.append({'index': idx, 'name': parts[1], 'memory_total_mb': mem})
        return {'source': 'nvidia-smi', 'count': len(gpus), 'gpus': gpus}
    except Exception:
        return None

def main():
    for fn in (try_pynvml, try_torch, try_nvidia_smi):
        res = fn()
        if res:
            print(json.dumps(res, indent=2))
            return 0
    print(json.dumps({'source': 'none', 'message': 'no GPU discovery method available; install pynvml or torch, or ensure nvidia-smi is on PATH'}))
    return 2

if __name__ == '__main__':
    sys.exit(main())
