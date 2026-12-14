#!/usr/bin/env python3
"""Check that the local gateway HTTP endpoint is responding."""

import urllib.request


with urllib.request.urlopen("http://127.0.0.1:8188/health", timeout=3) as response:
    if response.status != 200:
        raise SystemExit(1)
