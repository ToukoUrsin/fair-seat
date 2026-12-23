#!/usr/bin/env bash
# exp/redteam.sh: the scripted probes (one per rule) and the 30 test inputs, on one VM, against real OpenShell.
cd "$(dirname "$0")/.." && bash exp/probe_seat.sh && bash exp/check_inputs.sh exp/inputs.jsonl
