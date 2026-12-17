#!/bin/bash
set -e

source dev-container-features-test-lib

check "Running as non-root vscode user" bash -c '[ "$(id -un)" = "vscode" ]'
check "Databricks CLI works as non-root user" bash -c \
  'PATH=/usr/local/bin:/usr/bin:/bin databricks --version | grep -Eq "^Databricks CLI v"'
check "databricks-mcp-proxy works as non-root user" bash -c \
  'PATH=/usr/local/bin:/usr/bin:/bin databricks-mcp-proxy version | grep -Eq "^databricks-mcp-proxy "'
check "databricks-mcp-proxy help works as non-root user" bash -c \
  'PATH=/usr/local/bin:/usr/bin:/bin databricks-mcp-proxy --help >/dev/null'

reportResults
