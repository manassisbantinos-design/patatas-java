#!/usr/bin/env python3
"""Classify a phone CPU for Patatas Java artifact selection.

Audit: docs/LSE-ARMV82-AUDIT.md. Reads /proc/cpuinfo text (file
argument, or stdin) and prints one word:

  baseline   ARMv8.0 or unknown: the single safe artifact
             (-march=armv8-a+crc -moutline-atomics). HotSpot
             still auto-detects LSE for JIT code via UseLSE.
  lse        cpuinfo Features advertises `atomics` (LSE,
             ARMv8.1+): eligible for a future variant artifact
             IF one is ever built and benchmark-gated.

Fails closed: missing/garbled Features, non-aarch64, or any
parse problem prints `baseline`. This script is not wired into
the build or the app; it is the tested decision rule for if/when
a variant artifact exists. Never use it to force -XX:+UseLSE.
"""
import sys


def classify(cpuinfo_text):
    # One Features line per core/cluster in /proc/cpuinfo. A
    # thread can migrate between clusters, so the variant is
    # safe only if EVERY Features line advertises LSE; checking
    # just the first line misclassifies mixed big.LITTLE SoCs
    # whose first-listed cluster has LSE and the other does not.
    feature_sets = []
    for line in cpuinfo_text.splitlines():
        if line.lower().startswith("features"):
            _, _, rest = line.partition(":")
            feature_sets.append(set(rest.split()))
    if not feature_sets:
        return "baseline"
    # LSE shows up as `atomics` in aarch64 cpuinfo Features.
    # Require the base v8 features too, so a stray token in a
    # non-ARM cpuinfo cannot select the variant.
    if all("atomics" in f and "asimd" in f for f in feature_sets):
        return "lse"
    return "baseline"


def main(argv):
    if len(argv) > 2:
        print("usage: arm-variant.py [cpuinfo-file]", file=sys.stderr)
        return 2
    try:
        if len(argv) == 2:
            with open(argv[1], encoding="utf-8", errors="ignore") as f:
                text = f.read()
        else:
            text = sys.stdin.read()
    except OSError:
        print("baseline")
        return 0
    print(classify(text))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
