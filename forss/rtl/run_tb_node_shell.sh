#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

iverilog -g2012 -Wall -o /tmp/tb_node_shell \
  node_shell.v \
  personality_loopback.v \
  tb_node_shell.v

vvp /tmp/tb_node_shell
