#!/bin/bash
set -e

source dev-container-features-test-lib

check "Databricks CLI version matches 1.31.0" bash -c \
  'databricks --version | grep -Eq "^Databricks CLI v1\.31\.0\b"'
check "uv version matches 0.13.17" bash -c \
  'uv --version | grep -Eq "^uv 0\.13\.17\b"'
check "uvx version matches 0.13.17" bash -c \
  'uvx --version | grep -Eq "^uvx 0\.13\.17\b"'
check "uc-mcp-proxy is not preinstalled when disabled" bash -c \
  '! command -v uc-mcp-proxy >/dev/null 2>&1'

reportResults

