#!/bin/bash
set -e

source dev-container-features-test-lib

check "Databricks CLI version matches 1.31.0" bash -c \
  'databricks --version | grep -Eq "^Databricks CLI v1\.31\.0\b"'
check "databricks-mcp-proxy version matches 0.1.0" bash -c \
  'databricks-mcp-proxy version | grep -Eq "^databricks-mcp-proxy v?0\.1\.0\b"'

reportResults
