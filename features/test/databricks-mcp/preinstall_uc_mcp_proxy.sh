#!/bin/bash
set -e

source dev-container-features-test-lib

check "Databricks CLI is modern Go binary" bash -c \
  'databricks --version | grep -Eq "^Databricks CLI v"'
check "uv version works" uv --version
check "uvx version works" uvx --version
check "uc-mcp-proxy is installed in /usr/local/bin" [ -x "/usr/local/bin/uc-mcp-proxy" ]
check "uc-mcp-proxy runs as root" su -s /bin/sh root -c \
  'PATH=/usr/local/bin:/usr/bin:/bin uc-mcp-proxy --help >/dev/null'
check "uc-mcp-proxy runs as unprivileged user" su -s /bin/sh nobody -c \
  'PATH=/usr/local/bin:/usr/bin:/bin uc-mcp-proxy --help >/dev/null'

reportResults

