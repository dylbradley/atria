#!/usr/bin/env python3
"""Finds actors that can wait for something in a handler, which holds up every actor on their worker.

Blood already refuses a handler that sleeps, reads a clock or uses the network. It doesn't track waiting on
a raw std.sync.Channel and the like, so this looks for that. Run it in your own workspace too. It follows
calls by name, so a wait hidden behind a closure or a trait can still get past it.
"""
import json, subprocess, sys

WAITS = """Channel.recv Channel.recv_timeout Channel.send Receiver.recv Receiver.recv_timeout Sink.send
Latch.wait Latch.wait_timeout Latch.arrive_and_wait Barrier.wait Semaphore.acquire Semaphore.acquire_timeout
Semaphore.with_permit WaitFlag.wait_timeout WaitFlag.wait_cancel SingleFlight.run_shared
SingleFlight.run_cloned""".split()

def callers(names, *flags):
    """Which impls call each of these."""
    out = subprocess.run(["blood", "show", "--callers", "--json", *flags, *names], capture_output=True, text=True).stdout
    answer = json.loads(out)
    # One name is answered by itself, several in a list.
    found = answer.get("items", [answer])
    if len(found) != len(names) or not all("callers" in f for f in found): sys.exit("blood show: " + out[:500])
    return [{(c["file"], c["line"]) for c in f["callers"] if c["kind"] == "impl"} for f in found]

[actors] = callers(["atria.Actor"], "--kind", "impls")
if not actors: sys.exit("no actors here")
waiting = callers(["std.sync." + wait for wait in WAITS], "--all", "--kind", "calls")
bad = sorted((file, line, wait) for wait, who in zip(WAITS, waiting) for file, line in who & actors)
for file, line, wait in bad: print(f"{file}:{line}: this actor can wait in std.sync.{wait}, and its whole worker with it. Use Context.start for that")
if bad: sys.exit(1)
print(f"no handler of these {len(actors)} actors waits for anything")
