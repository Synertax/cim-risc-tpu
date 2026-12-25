#!/usr/bin/env python3
"""Start a command as soon as enough memory is left for it.

usage: with_memory.py <GB> <command> [arguments]

The first argument is the most memory the command will need, in steps of 0.5. All commands together stay below MEMORY_GB
(default 10), so "make -j" can start many steps and a computer with 16 GB still does not run out of memory.
A command that needs more than 4 GB, such as detailed routing or the extraction, collects memory as others give it back, so
it does not have to wait until all of it is free at once. It starts to collect only when its memory and that of the large
commands before it fit into MEMORY_GB together. The small ones run beside them, first come first served. The locks belong
to this process and are free again when it ends for any reason.
"""
import fcntl
import math
import os
import resource
import subprocess
import sys
import time

FOLDER = os.environ.get("MEMORY_LOCKS", "/tmp/cim_soc_top_memory")
MEMORY_GB = float(os.environ.get("MEMORY_GB", "10"))
LARGE_GB = 4


def lock(name, wait):
    """The locked file, or None if somebody has it and we do not wait."""
    f = open(os.path.join(FOLDER, name), "w")
    try:
        fcntl.flock(f, fcntl.LOCK_EX | (0 if wait else fcntl.LOCK_NB))
        return f
    except BlockingIOError:
        f.close()
        return None


def take(kind, parts):
    """Up to this many of the free parts, each 0.5 GB."""
    held = []
    for i in range(int(MEMORY_GB * 2)):
        if len(held) == parts:
            break
        f = lock(f"{kind}_{i}", False)
        if f:
            held.append(f)
    return held


def collect(kind, parts):
    """This many parts, taken as they become free."""
    held = take(kind, parts)
    while len(held) < parts:
        time.sleep(0.2)
        held += take(kind, parts - len(held))
    return held


def reserve(need):
    """Wait for the memory. The returned files keep it reserved."""
    parts = math.ceil(need * 2)
    if need > MEMORY_GB:
        sys.exit(f"MEMORY: {need:g} GB needed, but MEMORY_GB is {MEMORY_GB:g}")
    if need > LARGE_GB:
        with lock("next_large", True):
            room = collect("large", parts)
        return room + collect("part", parts)
    with lock("next_small", True):  # one after the other, so that a step with a larger need gets its turn
        while True:
            held = take("part", parts)
            if len(held) == parts:
                return held
            for f in held:
                f.close()
            time.sleep(1)


def main():
    need, command = float(sys.argv[1]), sys.argv[2:]
    os.makedirs(FOLDER, exist_ok=True)
    start = time.time()
    held = reserve(need) if need else []
    begin = time.time()
    code = subprocess.run(command).returncode
    end = time.time()
    largest = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1024
    print(f"MEMORY: waited {begin - start:.0f} s, ran {end - begin:.0f} s, "
          f"largest process {largest:.0f} MB, reserved {need:g} GB", flush=True)
    for f in held:
        f.close()
    sys.exit(code if code >= 0 else 128 - code)


if __name__ == "__main__":
    main()
