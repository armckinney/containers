# Databricks MCP (`databricks-mcp`)

Installs the modern Go **Databricks CLI** (v0.200+) and **`uv` / `uvx`** system-wide into `/usr/local/bin` so AI agents and Databricks MCP proxies such as `uc-mcp-proxy` work out of the box inside Dev Containers on `linux/amd64` and `linux/arm64` (for both `root` and non-root `_REMOTE_USER`).

## Example `devcontainer.json` Usage

```jsonc
{
  "image": "mcr.microsoft.com/devcontainers/base:ubuntu",
  "features": {
    "https://github.com/armckinney/containers/releases/latest/download/devcontainer-feature-databricks-mcp.tgz": {
      "databricksCliVersion": "latest",
      "uvVersion": "latest",
      "preinstallUcMcpProxy": true
    }
  }
}
```

## Options

| Option | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `databricksCliVersion` | `string` | `"latest"` | Version of the modern Go Databricks CLI (v0.200+) to install (e.g., `"latest"`, `"1.31.0"`). |
| `uvVersion` | `string` | `"latest"` | Version of `uv` / `uvx` to install (e.g., `"latest"`, `"0.13.17"`). |
| `preinstallUcMcpProxy` | `boolean` | `false` | When `true`, pre-installs `uc-mcp-proxy` via `uv tool install` and warms the `uv` cache for `_REMOTE_USER` so first MCP startup is instant. |

## Sharing Databricks CLI OAuth Sessions

You can either reuse your host Databricks CLI OAuth session or authenticate directly inside the container:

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

## Example MCP Proxy Command

With `uc-mcp-proxy` via `uvx` (or directly via `uc-mcp-proxy` when `preinstallUcMcpProxy` is `true`):

```bash
uvx uc-mcp-proxy --url https://<your-workspace>/api/2.0/mcp/functions/<catalog>/<schema> --profile <profile>
```

## Verify Installation

```bash
databricks --version
uv --version
uvx --version
# When preinstallUcMcpProxy is true:
uc-mcp-proxy --help
```

