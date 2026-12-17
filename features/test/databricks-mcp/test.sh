#!/bin/bash
set -e

# Import test library
source dev-container-features-test-lib

# Verify Databricks Go CLI (v0.200+) is installed system-wide
check "Databricks CLI is installed in /usr/local/bin" [ -x "/usr/local/bin/databricks" ]
check "Databricks CLI is modern Go binary (v0.200+)" bash -c \
  'databricks --version | grep -Eq "^Databricks CLI v([1-9][0-9]*\.|0\.([2-9][0-9]{2}|[1-9][0-9]{3,})\.)"'

# Verify databricks-mcp-proxy is installed system-wide
check "databricks-mcp-proxy is installed in /usr/local/bin" [ -x "/usr/local/bin/databricks-mcp-proxy" ]
check "databricks-mcp-proxy version works" bash -c \
  'databricks-mcp-proxy version | grep -Eq "^databricks-mcp-proxy "'

# Verify all binaries work under root and an unprivileged user without shell rc files
check "Databricks CLI works as root with standard PATH" su -s /bin/sh root -c \
  'PATH=/usr/local/bin:/usr/bin:/bin databricks --version'
check "Databricks CLI works as unprivileged user with standard PATH" su -s /bin/sh nobody -c \
  'PATH=/usr/local/bin:/usr/bin:/bin databricks --version'
check "databricks-mcp-proxy works as root with standard PATH" su -s /bin/sh root -c \
  'PATH=/usr/local/bin:/usr/bin:/bin databricks-mcp-proxy version'
check "databricks-mcp-proxy works as unprivileged user with standard PATH" su -s /bin/sh nobody -c \
  'PATH=/usr/local/bin:/usr/bin:/bin databricks-mcp-proxy version'

# Report results
reportResults
