#!/usr/bin/env bash
set -euo pipefail

STD_PATH="/usr/local/bin:/usr/bin:/bin"
DATABRICKS_CLI_VERSION="${DATABRICKSCLIVERSION:-latest}"
UV_VERSION="${UVVERSION:-latest}"
PREINSTALL_UC_MCP_PROXY="$(printf '%s' "${PREINSTALLUCMCPPROXY:-false}" | tr '[:upper:]' '[:lower:]')"

if [ "${PREINSTALL_UC_MCP_PROXY}" != "true" ] && [ "${PREINSTALL_UC_MCP_PROXY}" != "false" ]; then
    echo "ERROR: Invalid preinstallUcMcpProxy value '${PREINSTALLUCMCPPROXY:-}'. Expected 'true' or 'false'." >&2
    exit 1
fi

# Detect target architecture (linux/amd64 and linux/arm64)
ARCH="$(uname -m)"
case "${ARCH}" in
    x86_64|amd64)
        DBX_ARCH="amd64"
        UV_ARCH="x86_64"
        ;;
    aarch64|arm64)
        DBX_ARCH="arm64"
        UV_ARCH="aarch64"
        ;;
    *)
        echo "ERROR: Unsupported architecture '${ARCH}'. Supported architectures are linux/amd64 (x86_64) and linux/arm64 (aarch64)." >&2
        exit 1
        ;;
esac

# Detect libc flavor for uv release archive (glibc vs musl/Alpine)
if [ -f /etc/alpine-release ] || { command -v ldd >/dev/null 2>&1 && (ldd --version 2>&1 || true) | grep -qi musl; }; then
    UV_LIBC="musl"
else
    UV_LIBC="gnu"
fi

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

resolve_latest_databricks_version() {
    local effective_url tag
    if ! effective_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/databricks/cli/releases/latest")"; then
        echo "ERROR: Failed to resolve latest Databricks CLI release from GitHub." >&2
        exit 1
    fi

    tag="${effective_url##*/}"
    if [ -z "${tag}" ] || [ "${tag}" = "latest" ] || [ "${tag}" = "releases" ]; then
        echo "ERROR: Unable to parse latest Databricks CLI version from redirect URL '${effective_url}'." >&2
        exit 1
    fi

    printf '%s\n' "${tag#v}"
}

validate_databricks_go_version() {
    local version="$1"
    local major minor

    if ! printf '%s\n' "${version}" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$'; then
        echo "ERROR: Invalid databricksCliVersion '${version}'. Expected 'latest' or a semantic version >= 0.200.0 (e.g., '1.31.0')." >&2
        exit 1
    fi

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

uv_is_installed() {
    local version_output installed_version requested_version

    if ! PATH="${STD_PATH}" command -v uv >/dev/null 2>&1; then
        return 1
    fi
    if ! PATH="${STD_PATH}" command -v uvx >/dev/null 2>&1; then
        return 1
    fi

    version_output="$(PATH="${STD_PATH}" uv --version 2>/dev/null || true)"
    if [ -z "${version_output}" ] || ! PATH="${STD_PATH}" uvx --version >/dev/null 2>&1; then
        return 1
    fi

    if [ "${UV_VERSION}" = "latest" ]; then
        return 0
    fi

    requested_version="${UV_VERSION#v}"
    installed_version="$(printf '%s\n' "${version_output}" | awk '{print $2}')"

    [ "${installed_version}" = "${requested_version}" ]
}

uc_mcp_proxy_is_installed() {
    local target_user="${_REMOTE_USER:-root}"

    if [ "${target_user}" != "root" ] && id "${target_user}" >/dev/null 2>&1; then
        su -s /bin/sh "${target_user}" -c \
            "PATH=${STD_PATH} uc-mcp-proxy --help >/dev/null 2>&1"
    else
        PATH="${STD_PATH}" uc-mcp-proxy --help >/dev/null 2>&1
    fi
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
        resolved_version="$(resolve_latest_databricks_version)"
        validate_databricks_go_version "${resolved_version}"
    else
        resolved_version="${DATABRICKS_CLI_VERSION#v}"
    fi

    archive_name="databricks_cli_${resolved_version}_linux_${DBX_ARCH}.zip"
    download_url="https://github.com/databricks/cli/releases/download/v${resolved_version}/${archive_name}"

    echo "Installing Databricks CLI v${resolved_version} (linux/${DBX_ARCH})..."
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

install_uv() {
    local tmp_dir="$1"
    local archive_name download_url uv_norm_version uv_bin uvx_bin

    if uv_is_installed; then
        return 0
    fi

    ensure_prerequisites curl tar ca-certificates

    archive_name="uv-${UV_ARCH}-unknown-linux-${UV_LIBC}.tar.gz"
    if [ "${UV_VERSION}" = "latest" ]; then
        download_url="https://github.com/astral-sh/uv/releases/latest/download/${archive_name}"
        echo "Installing latest uv/uvx (${UV_ARCH}-unknown-linux-${UV_LIBC})..."
    else
        uv_norm_version="${UV_VERSION#v}"
        download_url="https://github.com/astral-sh/uv/releases/download/${uv_norm_version}/${archive_name}"
        echo "Installing uv/uvx ${uv_norm_version} (${UV_ARCH}-unknown-linux-${UV_LIBC})..."
    fi

    if ! curl -fsSL "${download_url}" -o "${tmp_dir}/${archive_name}"; then
        echo "ERROR: Failed to download uv from ${download_url}" >&2
        exit 1
    fi

    mkdir -p "${tmp_dir}/uv"
    tar -xzf "${tmp_dir}/${archive_name}" -C "${tmp_dir}/uv"

    uv_bin="$(find "${tmp_dir}/uv" -type f -name 'uv' | head -n 1 || true)"
    uvx_bin="$(find "${tmp_dir}/uv" -type f -name 'uvx' | head -n 1 || true)"

    if [ -z "${uv_bin}" ] || [ -z "${uvx_bin}" ]; then
        echo "ERROR: Expected 'uv' and 'uvx' binaries were not found in ${archive_name}." >&2
        exit 1
    fi

    rm -f /usr/local/bin/uv /usr/local/bin/uvx
    install -m 0755 "${uv_bin}" /usr/local/bin/uv
    install -m 0755 "${uvx_bin}" /usr/local/bin/uvx

    echo "✓ $(/usr/local/bin/uv --version) installed at /usr/local/bin/uv"
    echo "✓ $(/usr/local/bin/uvx --version) installed at /usr/local/bin/uvx"
}

ensure_owned_dir() {
    local dir_path="$1"
    local owner="$2"
    local group="$3"

    if [ ! -d "${dir_path}" ]; then
        mkdir -p "${dir_path}"
        chown "${owner}:${group}" "${dir_path}"
    fi
}

preinstall_uc_mcp_proxy() {
    local target_user="${_REMOTE_USER:-root}"
    local target_home=""
    local target_group=""
    local uv_cmd uvx_cmd
    local uv_tool_dir uv_python_dir uv_cache_dir

    if uc_mcp_proxy_is_installed; then
        return 0
    fi

    ensure_prerequisites ca-certificates

    uv_cmd="$(PATH="${STD_PATH}" command -v uv)"
    uvx_cmd="$(PATH="${STD_PATH}" command -v uvx)"

    if [ -n "${_REMOTE_USER_HOME:-}" ]; then
        target_home="${_REMOTE_USER_HOME}"
    elif [ "${target_user}" = "root" ]; then
        target_home="/root"
    else
        target_home="$(getent passwd "${target_user}" | cut -d: -f6 || true)"
        target_home="${target_home:-/home/${target_user}}"
    fi

    echo "Pre-installing uc-mcp-proxy via uv (target user: ${target_user})..."

    if [ "${target_user}" != "root" ] && id "${target_user}" >/dev/null 2>&1; then
        target_group="$(id -gn "${target_user}")"

        ensure_owned_dir "${target_home}" "${target_user}" "${target_group}"
        ensure_owned_dir "${target_home}/.local" "${target_user}" "${target_group}"
        ensure_owned_dir "${target_home}/.local/share" "${target_user}" "${target_group}"
        ensure_owned_dir "${target_home}/.cache" "${target_user}" "${target_group}"

        uv_tool_dir="${target_home}/.local/share/uv/tools"
        uv_python_dir="${target_home}/.local/share/uv/python"
        uv_cache_dir="${target_home}/.cache/uv"

        mkdir -p "${uv_tool_dir}" "${uv_python_dir}" "${uv_cache_dir}"

        HOME="${target_home}" \
        UV_TOOL_DIR="${uv_tool_dir}" \
        UV_TOOL_BIN_DIR="/usr/local/bin" \
        UV_PYTHON_INSTALL_DIR="${uv_python_dir}" \
        UV_CACHE_DIR="${uv_cache_dir}" \
            "${uv_cmd}" tool install --no-progress --force uc-mcp-proxy

        # Warm uvx ephemeral tool cache so 'uvx uc-mcp-proxy' starts immediately
        HOME="${target_home}" \
        UV_PYTHON_INSTALL_DIR="${uv_python_dir}" \
        UV_CACHE_DIR="${uv_cache_dir}" \
            "${uvx_cmd}" --no-progress uc-mcp-proxy --help >/dev/null

        chown -R "${target_user}:${target_group}" \
            "${target_home}/.local/share/uv" \
            "${target_home}/.cache/uv"

        su -s /bin/sh "${target_user}" -c \
            "PATH=${STD_PATH} uc-mcp-proxy --help >/dev/null"
    else
        # Keep shared tool/Python artifacts outside /root (mode 0700) so any user can run uc-mcp-proxy
        uv_tool_dir="/usr/local/share/uv/tools"
        uv_python_dir="/usr/local/share/uv/python"
        uv_cache_dir="/root/.cache/uv"

        mkdir -p "${uv_tool_dir}" "${uv_python_dir}" "${uv_cache_dir}"

        UV_TOOL_DIR="${uv_tool_dir}" \
        UV_TOOL_BIN_DIR="/usr/local/bin" \
        UV_PYTHON_INSTALL_DIR="${uv_python_dir}" \
        UV_CACHE_DIR="${uv_cache_dir}" \
            "${uv_cmd}" tool install --no-progress --force uc-mcp-proxy

        UV_PYTHON_INSTALL_DIR="${uv_python_dir}" \
        UV_CACHE_DIR="${uv_cache_dir}" \
            "${uvx_cmd}" --no-progress uc-mcp-proxy --help >/dev/null

        chmod -R a+rX /usr/local/share/uv
        /usr/local/bin/uc-mcp-proxy --help >/dev/null
    fi

    echo "✓ uc-mcp-proxy pre-installed at /usr/local/bin/uc-mcp-proxy"
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

install_databricks_cli "${TMP_DIR}"
install_uv "${TMP_DIR}"

if [ "${PREINSTALL_UC_MCP_PROXY}" = "true" ]; then
    preinstall_uc_mcp_proxy
fi

echo "✓ Databricks MCP feature installation completed"
