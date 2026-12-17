#!/usr/bin/env bash
set -euo pipefail

STD_PATH="/usr/local/bin:/usr/bin:/bin"
DATABRICKS_CLI_VERSION="${DATABRICKSCLIVERSION:-latest}"
DATABRICKS_MCP_PROXY_VERSION="${DATABRICKSMCPPROXYVERSION:-latest}"
DATABRICKS_MCP_PROXY_REPO="armckinney/databricks-mcp-proxy"

# Detect target architecture (linux/amd64 and linux/arm64)
ARCH="$(uname -m)"
case "${ARCH}" in
    x86_64|amd64)
        TARGET_ARCH="amd64"
        ;;
    aarch64|arm64)
        TARGET_ARCH="arm64"
        ;;
    *)
        echo "ERROR: Unsupported architecture '${ARCH}'. Supported architectures are linux/amd64 (x86_64) and linux/arm64 (aarch64)." >&2
        exit 1
        ;;
esac

# Install only missing prerequisites from the requested list and clean caches afterward
ensure_prerequisites() {
    local req
    local missing_pkgs=()

    for req in "$@"; do
        case "${req}" in
            ca-certificates)
                if [ ! -f /etc/ssl/certs/ca-certificates.crt ]; then
                    missing_pkgs+=("ca-certificates")
                fi
                ;;
            *)
                if ! command -v "${req}" >/dev/null 2>&1; then
                    missing_pkgs+=("${req}")
                fi
                ;;
        esac
    done

    if [ "${#missing_pkgs[@]}" -eq 0 ]; then
        return 0
    fi

    echo "Installing missing prerequisites: ${missing_pkgs[*]}..."
    if command -v apt-get >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update
        apt-get install -y --no-install-recommends "${missing_pkgs[@]}"
        rm -rf /var/lib/apt/lists/*
    elif command -v apk >/dev/null 2>&1; then
        apk add --no-cache "${missing_pkgs[@]}"
    else
        echo "ERROR: Missing required tools (${missing_pkgs[*]}) and no supported package manager (apt-get or apk) was found." >&2
        exit 1
    fi
}

resolve_latest_github_version() {
    local repo="$1"
    local effective_url tag
    if ! effective_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/${repo}/releases/latest")"; then
        echo "ERROR: Failed to resolve latest release for ${repo} from GitHub." >&2
        exit 1
    fi

    tag="${effective_url##*/}"
    if [ -z "${tag}" ] || [ "${tag}" = "latest" ] || [ "${tag}" = "releases" ]; then
        echo "ERROR: Unable to parse latest ${repo} version from redirect URL '${effective_url}'." >&2
        exit 1
    fi

    printf '%s\n' "${tag#v}"
}

validate_semver() {
    local label="$1"
    local version="$2"
    if ! printf '%s\n' "${version}" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$'; then
        echo "ERROR: Invalid ${label} '${version}'. Expected 'latest' or a semantic version (e.g., '0.1.0')." >&2
        exit 1
    fi
}

validate_databricks_go_version() {
    local version="$1"
    local major minor

    validate_semver "databricksCliVersion" "${version}"

    major="${version%%.*}"
    minor="${version#*.}"
    minor="${minor%%.*}"

    if [ "${major}" -eq 0 ] && [ "${minor}" -lt 200 ]; then
        echo "ERROR: databricksCliVersion '${version}' is a legacy Python CLI version. Only the modern Go Databricks CLI (v0.200+) is supported." >&2
        exit 1
    fi
}

databricks_is_installed() {
    local version_output installed_version requested_version

    if ! PATH="${STD_PATH}" command -v databricks >/dev/null 2>&1; then
        return 1
    fi

    version_output="$(PATH="${STD_PATH}" databricks --version 2>/dev/null || true)"
    # Must be the modern Go CLI (v0.200+), never the legacy Python CLI
    if ! printf '%s\n' "${version_output}" | grep -Eq '^Databricks CLI v([1-9][0-9]*\.|0\.([2-9][0-9]{2}|[1-9][0-9]{3,})\.)'; then
        return 1
    fi

    if [ "${DATABRICKS_CLI_VERSION}" = "latest" ]; then
        return 0
    fi

    requested_version="${DATABRICKS_CLI_VERSION#v}"
    installed_version="$(printf '%s\n' "${version_output}" | awk '{print $3}')"
    installed_version="${installed_version#v}"

    [ "${installed_version}" = "${requested_version}" ]
}

databricks_mcp_proxy_is_installed() {
    local version_output installed_version requested_version

    if ! PATH="${STD_PATH}" command -v databricks-mcp-proxy >/dev/null 2>&1; then
        return 1
    fi

    version_output="$(PATH="${STD_PATH}" databricks-mcp-proxy version 2>/dev/null || true)"
    if ! printf '%s\n' "${version_output}" | grep -Eq '^databricks-mcp-proxy '; then
        return 1
    fi

    if [ "${DATABRICKS_MCP_PROXY_VERSION}" = "latest" ]; then
        return 0
    fi

    requested_version="${DATABRICKS_MCP_PROXY_VERSION#v}"
    installed_version="$(printf '%s\n' "${version_output}" | awk '{print $2}')"
    installed_version="${installed_version#v}"

    [ "${installed_version}" = "${requested_version}" ]
}

install_databricks_cli() {
    local tmp_dir="$1"
    local resolved_version archive_name download_url

    if [ "${DATABRICKS_CLI_VERSION}" != "latest" ]; then
        validate_databricks_go_version "${DATABRICKS_CLI_VERSION#v}"
    fi

    if databricks_is_installed; then
        return 0
    fi

    ensure_prerequisites curl unzip ca-certificates

    if [ "${DATABRICKS_CLI_VERSION}" = "latest" ]; then
        echo "Resolving latest Databricks CLI release..."
        resolved_version="$(resolve_latest_github_version "databricks/cli")"
        validate_databricks_go_version "${resolved_version}"
    else
        resolved_version="${DATABRICKS_CLI_VERSION#v}"
    fi

    archive_name="databricks_cli_${resolved_version}_linux_${TARGET_ARCH}.zip"
    download_url="https://github.com/databricks/cli/releases/download/v${resolved_version}/${archive_name}"

    echo "Installing Databricks CLI v${resolved_version} (linux/${TARGET_ARCH})..."
    if ! curl -fsSL "${download_url}" -o "${tmp_dir}/${archive_name}"; then
        echo "ERROR: Failed to download Databricks CLI from ${download_url}" >&2
        exit 1
    fi

    mkdir -p "${tmp_dir}/databricks"
    unzip -q -o "${tmp_dir}/${archive_name}" -d "${tmp_dir}/databricks"

    if [ ! -f "${tmp_dir}/databricks/databricks" ]; then
        echo "ERROR: 'databricks' binary not found in archive ${archive_name}." >&2
        exit 1
    fi

    rm -f /usr/local/bin/databricks
    install -m 0755 "${tmp_dir}/databricks/databricks" /usr/local/bin/databricks

    local version_output
    if ! version_output="$(/usr/local/bin/databricks --version)"; then
        echo "ERROR: Installed /usr/local/bin/databricks failed to execute." >&2
        exit 1
    fi

    if ! printf '%s\n' "${version_output}" | grep -Eq '^Databricks CLI v'; then
        echo "ERROR: Expected modern Go Databricks CLI output ('Databricks CLI v...'), got: ${version_output}" >&2
        exit 1
    fi

    echo "✓ ${version_output} installed at /usr/local/bin/databricks"
}

verify_sha256() {
    local archive_path="$1"
    local checksums_path="$2"
    local archive_name expected actual

    archive_name="$(basename "${archive_path}")"
    expected="$(awk -v f="${archive_name}" '$2 == f {print $1}' "${checksums_path}")"
    if [ -z "${expected}" ]; then
        echo "ERROR: Checksum entry for ${archive_name} not found in checksums.txt." >&2
        exit 1
    fi

    if command -v sha256sum >/dev/null 2>&1; then
        actual="$(sha256sum "${archive_path}" | awk '{print $1}')"
    elif command -v shasum >/dev/null 2>&1; then
        actual="$(shasum -a 256 "${archive_path}" | awk '{print $1}')"
    else
        echo "WARNING: Neither sha256sum nor shasum found; skipping checksum verification." >&2
        return 0
    fi

    if [ "${actual}" != "${expected}" ]; then
        echo "ERROR: SHA256 mismatch for ${archive_name} (expected ${expected}, got ${actual})." >&2
        exit 1
    fi
}

install_databricks_mcp_proxy() {
    local tmp_dir="$1"
    local resolved_version archive_name base_url

    if [ "${DATABRICKS_MCP_PROXY_VERSION}" != "latest" ]; then
        validate_semver "databricksMcpProxyVersion" "${DATABRICKS_MCP_PROXY_VERSION#v}"
    fi

    if databricks_mcp_proxy_is_installed; then
        return 0
    fi

    ensure_prerequisites curl tar ca-certificates

    if [ "${DATABRICKS_MCP_PROXY_VERSION}" = "latest" ]; then
        echo "Resolving latest databricks-mcp-proxy release..."
        resolved_version="$(resolve_latest_github_version "${DATABRICKS_MCP_PROXY_REPO}")"
        validate_semver "databricksMcpProxyVersion" "${resolved_version}"
    else
        resolved_version="${DATABRICKS_MCP_PROXY_VERSION#v}"
    fi

    archive_name="databricks-mcp-proxy_${resolved_version}_linux_${TARGET_ARCH}.tar.gz"
    base_url="https://github.com/${DATABRICKS_MCP_PROXY_REPO}/releases/download/v${resolved_version}"

    echo "Installing databricks-mcp-proxy v${resolved_version} (linux/${TARGET_ARCH})..."
    if ! curl -fsSL "${base_url}/${archive_name}" -o "${tmp_dir}/${archive_name}"; then
        echo "ERROR: Failed to download databricks-mcp-proxy from ${base_url}/${archive_name}" >&2
        exit 1
    fi
    if ! curl -fsSL "${base_url}/checksums.txt" -o "${tmp_dir}/checksums.txt"; then
        echo "ERROR: Failed to download checksums.txt from ${base_url}/checksums.txt" >&2
        exit 1
    fi

    verify_sha256 "${tmp_dir}/${archive_name}" "${tmp_dir}/checksums.txt"

    mkdir -p "${tmp_dir}/databricks-mcp-proxy"
    tar -xzf "${tmp_dir}/${archive_name}" -C "${tmp_dir}/databricks-mcp-proxy"

    if [ ! -f "${tmp_dir}/databricks-mcp-proxy/databricks-mcp-proxy" ]; then
        echo "ERROR: 'databricks-mcp-proxy' binary not found in archive ${archive_name}." >&2
        exit 1
    fi

    rm -f /usr/local/bin/databricks-mcp-proxy
    install -m 0755 "${tmp_dir}/databricks-mcp-proxy/databricks-mcp-proxy" /usr/local/bin/databricks-mcp-proxy

    local version_output
    if ! version_output="$(/usr/local/bin/databricks-mcp-proxy version)"; then
        echo "ERROR: Installed /usr/local/bin/databricks-mcp-proxy failed to execute." >&2
        exit 1
    fi

    echo "✓ ${version_output} installed at /usr/local/bin/databricks-mcp-proxy"
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

install_databricks_cli "${TMP_DIR}"
install_databricks_mcp_proxy "${TMP_DIR}"

echo "✓ Databricks MCP feature installation completed"
