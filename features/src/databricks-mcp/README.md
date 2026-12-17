# Databricks MCP (`databricks-mcp`)

Installs the modern Go **Databricks CLI** (v0.200+) and **[`databricks-mcp-proxy`](https://github.com/armckinney/databricks-mcp-proxy)** system-wide into `/usr/local/bin` so coding agents can connect to any Databricks-hosted MCP server (Unity Gateway managed MCP services, custom Databricks Apps, workspace MCP paths, or local UC OSS) inside Dev Containers on `linux/amd64` and `linux/arm64`—with zero Python/`uv` dependencies.

## Example `devcontainer.json` Usage

```jsonc
{
  "image": "mcr.microsoft.com/devcontainers/base:ubuntu",
  "features": {
    "https://github.com/armckinney/containers/releases/latest/download/devcontainer-feature-databricks-mcp.tgz": {
      "databricksCliVersion": "latest",
      "databricksMcpProxyVersion": "latest"
    }
  }
}
```

## Options

| Option | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `databricksCliVersion` | `string` | `"latest"` | Version of the modern Go Databricks CLI (v0.200+) to install (e.g., `"latest"`, `"1.31.0"`). |
| `databricksMcpProxyVersion` | `string` | `"latest"` | Version of [`armckinney/databricks-mcp-proxy`](https://github.com/armckinney/databricks-mcp-proxy) to install (e.g., `"latest"`, `"0.1.0"`). |

## Sharing Databricks CLI OAuth Sessions

You can either reuse your host Databricks CLI OAuth session or authenticate directly inside the container (or provide Databricks Unified Auth environment variables such as OAuth M2M / PAT):

### Option 1: Mount Host `~/.databrickscfg` and `~/.databricks`

Bind-mount your host config and OAuth token cache into your container user's home directory (replace `/home/vscode` with `/root` if your container runs as `root`):

```jsonc
{
  "mounts": [
    "source=${localEnv:HOME}/.databrickscfg,target=/home/vscode/.databrickscfg,type=bind",
    "source=${localEnv:HOME}/.databricks,target=/home/vscode/.databricks,type=bind"
  ]
}
```

> [!TIP]
> Ensure `~/.databrickscfg` and `~/.databricks` already exist on the host (for example, by running `databricks auth login` on the host once) before starting the container so Docker does not create empty directories in their place.

### Option 2: Authenticate Inside the Container

Forward port `8020` in `devcontainer.json` for the Databricks CLI OAuth callback (`http://localhost:8020/callback`), then run `databricks auth login --host https://<your-workspace>` inside the container:

```jsonc
{
  "forwardPorts": [8020],
  "portsAttributes": {
    "8020": {
      "label": "Databricks OAuth",
      "onAutoForward": "silent",
      "requireLocalPort": true
    }
  }
}
```

## Example MCP Proxy Commands

```bash
# Managed Unity Gateway MCP service (e.g., Unity Ontology / Genie One)
databricks-mcp-proxy serve --service system.ai.genie_one_mcp

# Custom MCP server hosted on a Databricks App
databricks-mcp-proxy serve --app my-mcp-app --app-path /mcp
```

## Verify Installation

```bash
databricks --version
databricks-mcp-proxy version
```
