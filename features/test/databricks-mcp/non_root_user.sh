#!/bin/bash
set -e

source dev-container-features-test-lib

check "Running as non-root vscode user" bash -c '[ "$(id -un)" = "vscode" ]'
check "Databricks CLI works as non-root user" bash -c \
  'PATH=/usr/local/bin:/usr/bin:/bin databricks --version | grep -Eq "^Databricks CLI v"'
check "uv works as non-root user" bash -c \
  'PATH=/usr/local/bin:/usr/bin:/bin uv --version'
check "uvx works as non-root user" bash -c \
  'PATH=/usr/local/bin:/usr/bin:/bin uvx --version'
check "uc-mcp-proxy works as non-root user" bash -c \
  'PATH=/usr/local/bin:/usr/bin:/bin uc-mcp-proxy --help >/dev/null'
check "uv tool list includes uc-mcp-proxy" bash -c \
  'uv tool list | grep -Fq "uc-mcp-proxy"'
check "uvx runs uc-mcp-proxy from warm cache offline" bash -c \
  'uvx --offline uc-mcp-proxy --help >/dev/null'
check "uv tool and cache directories are owned by vscode" bash -c \
  '[ -z "$(find "$HOME/.local/share/uv" "$HOME/.cache/uv" ! -user vscode -print -quit)" ]'

reportResults

