#!/usr/bin/env bash
########################################################### {COPYRIGHT-TOP} ####
# Licensed Materials - Property of IBM
# 5900-AEO
#
# Copyright IBM Corp. 2020, 2026. All Rights Reserved.
#
# US Government Users Restricted Rights - Use, duplication, or
# disclosure restricted by GSA ADP Schedule Contract with IBM Corp.
########################################################### {COPYRIGHT-END} ####
#
# healthcheck_cluster.sh
#
# Health-checks the data collected by gather_cluster.sh.
# Operates entirely offline against the files already gathered — no cluster
# connection is required.
#
# Usage:
#   ./healthcheck_cluster.sh -d <cluster-data-dir> [-o <report-dir>] [-h]
#
#   -d|--data   Path to the "cluster" subdirectory produced by gather_cluster.sh
#               (e.g. must-gather-20240101120000/cluster)
#   -o|--output Directory to write the health-check report (default: current dir)
#   -h|--help   Show this help message

VERSION="2.0.0"
SCRIPT_NAME="$(basename "${0}")"

# ── colour helpers ────────────────────────────────────────────────────────────
TPUT_PRESENCE=$(command -v tput > /dev/null 2>&1; echo ${?})
_red()    { [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 1; echo "${@}"; [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0; }
_green()  { [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 2; echo "${@}"; [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0; }
_yellow() { [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 3; echo "${@}"; [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0; }

# ── env_info helper ───────────────────────────────────────────────────────────
# env_info <message> [category] [object_dir]
#   Registers an environmental metadata item to the shared buffer (orchestrated)
#   or a local buffer (standalone).  Silent if both buffers are unavailable.
env_info() {
    local msg="${1}"
    local category="${2:-General}"
    local obj_dir="${3:-${_JSONL_OBJECT_DIR:-}}"
    local mod="${MODULE_NAME:-${SCRIPT_NAME}}"
    local ns="${JSONL_NS:-"-"}"

    echo "  [ENV] ${msg}"

    if [[ -n "${HC_ENV_INFO_FILE:-}" ]]; then
        printf "%s\t%s\t%s\t%s\t%s\n" "${mod}" "${category}" "${msg}" "${obj_dir}" "${ns}" >> "${HC_ENV_INFO_FILE}"
    elif [[ -n "${HTML_FILE:-}" ]]; then
        printf "%s\t%s\t%s\t%s\t%s\n" "${mod}" "${category}" "${msg}" "${obj_dir}" "${ns}" >> "${HTML_FILE}.env"
    fi
}

# ── counters ──────────────────────────────────────────────────────────────────
PASS=0
WARN=0
FAIL=0

# Track if section has output
SECTION_HAS_OUTPUT=false

pass()  { PASS=$((PASS+1)); }

# SVG file icon — used by _html_finding when object_dir is set
_FILE_SVG='<svg viewBox="0 0 32 32" aria-hidden="true"><path d="M11.17 6L14 8.83V9h9v14H9V6h2.17M12 4H9a2 2 0 00-2 2v18a2 2 0 002 2h14a2 2 0 002-2V9l-5-5h-6z"/><path d="M21 11H11v2h10zm0 4H11v2h10zm-4 4H11v2h6z"/></svg>'

_html_finding() {
    local sev="${1}" prefix="${2}" msg="${3}"
    if [[ -n "${_JSONL_OBJECT_DIR}" ]]; then
        local rel_path="../${_JSONL_OBJECT_DIR}"
        cat >> "${HTML_FILE}.sec" << HEOF
<details class="finding-detail ${sev}">
  <summary>
    <span class="file-toggle" title="Show source path">${_FILE_SVG}</span>
    <span class="finding-text">${prefix}${msg}</span>
  </summary>
  <div class="source-path">
    <a class="path-link" href="${rel_path}" target="_blank">${_JSONL_OBJECT_DIR}</a>
  </div>
</details>
HEOF
    else
        cat >> "${HTML_FILE}.sec" << HEOF
<div class="finding-row ${sev}">
    <div class="icon-spacer"></div>
    <span class="finding-text">${prefix}${msg}</span>
</div>
HEOF
    fi
    SECTION_HAS_OUTPUT=true
}

warn()  { _yellow "  [WARN] ${*}";  WARN=$((WARN+1));  _emit_jsonl "WARN"  "${*}"; _html_finding "warn"  "[WARN] "  "${*}"; }
fail()  { _red    "  [FAIL] ${*}";  FAIL=$((FAIL+1));  _emit_jsonl "FAIL"  "${*}"; _html_finding "fail"  "[FAIL] "  "${*}"; }
info()  { echo    "  [INFO] ${*}";                     _emit_jsonl "INFO"  "${*}"; _html_finding "info"  ""         "${*}"; }

# ── JSONL context (set before each check loop; cleared after) ─────────────────
_JSONL_KIND=""
_JSONL_NAME=""
_JSONL_OBJECT_DIR=""
_JSONL_KIND_LOG=""

# _emit_jsonl <severity> <message>
_emit_jsonl() {
    local severity="${1}"
    local msg="${2}"
    msg="${msg//\\/\\\\}"
    msg="${msg//\"/\\\"}"
    msg="${msg//$'\t'/\\t}"
    msg="${msg//$'\n'/\\n}"
    msg="${msg//$'\r'/}"
    local section="${CURRENT_SECTION//\\/\\\\}"
    section="${section//\"/\\\"}"
    local line
    line="{\"run_id\":\"${RUN_ID}\""
    line+=",\"severity\":\"${severity}\""
    line+=",\"module\":\"${MODULE_NAME}\""
    line+=",\"namespace\":\"${JSONL_NS}\""
    line+=",\"section\":\"${section}\""
    line+=",\"kind\":\"${_JSONL_KIND}\""
    line+=",\"name\":\"${_JSONL_NAME}\""
    line+=",\"message\":\"${msg}\""
    [[ -n "${_JSONL_OBJECT_DIR}" ]] && line+=",\"object_dir\":\"${_JSONL_OBJECT_DIR}\""
    [[ -n "${_JSONL_KIND_LOG}"   ]] && line+=",\"kind_log\":\"${_JSONL_KIND_LOG}\""
    line+="}"
    echo "${line}" >> "${JSONL_FILE}"
}

section() {
    SECTION_HAS_OUTPUT=false
    CURRENT_SECTION="${*}"
    # Reset per-section HTML buffer
    > "${HTML_FILE}.sec"
}

section_end() {
    if [[ "${SECTION_HAS_OUTPUT}" == "true" ]]; then
        # Print section header to console
        echo ""
        echo "══════════════════════════════════════════════════════"
        echo "  ${CURRENT_SECTION}"
        echo "══════════════════════════════════════════════════════"

        {
            echo "<div class='section'>"
            echo "<h2>${CURRENT_SECTION}</h2>"
            cat "${HTML_FILE}.sec"
            echo "</div>"
        } >> "${HTML_FILE}.tmp"
    fi
    # Clear per-section HTML buffer
    > "${HTML_FILE}.sec"
}

# ── usage ─────────────────────────────────────────────────────────────────────
usage() {
    echo "
${SCRIPT_NAME} v${VERSION}

Health-check the data collected by gather_cluster.sh.

Usage:
  ${SCRIPT_NAME} -d <cluster-data-dir> [-o <report-dir>] [-h]

Options:
  -d|--data    Path to the 'cluster' subdirectory from a must-gather collection
  -o|--output  Directory to write the health-check report (default: current dir)
  -h|--help    Show this help message

Example:
  ${SCRIPT_NAME} -d ./must-gather-20240101120000/cluster
  ${SCRIPT_NAME} -d ./must-gather-20240101120000/cluster -o ./reports
"
}

# ── argument parsing ──────────────────────────────────────────────────────────
DATA_DIR=""
OUTPUT_DIR="."

while [[ "${#}" -gt 0 ]]; do
    case "${1}" in
        -d|--data)    DATA_DIR="${2}";   shift 2 ;;
        -o|--output)  OUTPUT_DIR="${2}"; shift 2 ;;
        -h|--help)    usage; exit 0 ;;
        *) echo "Unknown option: ${1}"; usage; exit 1 ;;
    esac
done

if [[ -z "${DATA_DIR}" ]]; then
    echo "ERROR: -d|--data is required"
    usage
    exit 1
fi

if [[ ! -d "${DATA_DIR}" ]]; then
    echo "ERROR: Data directory not found: ${DATA_DIR}"
    exit 1
fi

# Relative display path: ./must-gather-<timestamp>/cluster
DATA_DIR_DISPLAY="./$(basename "${DATA_DIR%/cluster}")/cluster"

# ── module identity ───────────────────────────────────────────────────────────
MODULE_NAME="cluster"
JSONL_NS="-"
RUN_ID=""
JSONL_FILE=""

# ── file setup ────────────────────────────────────────────────────────────────
# When called from the parent healthcheck script, HC_JSONL_FILE and HC_HTML_FILE
# are exported so all modules share single report files. Otherwise create standalone files.
if [[ -n "${HC_JSONL_FILE}" && -n "${HC_HTML_FILE}" ]]; then
    JSONL_FILE="${HC_JSONL_FILE}"
    RUN_ID="${HC_RUN_ID}"
    HTML_FILE="${HC_HTML_FILE}"
    STANDALONE=false
else
    mkdir -p "${OUTPUT_DIR}"
    TIMESTAMP=$(date '+%Y%m%d%H%M%S')
    RUN_ID="${TIMESTAMP}"
    JSONL_FILE="${OUTPUT_DIR}/healthcheck_cluster_${TIMESTAMP}.jsonl"
    > "${JSONL_FILE}"
    HTML_FILE="${OUTPUT_DIR}/healthcheck_cluster_${TIMESTAMP}.html"
    STANDALONE=true

    # Standalone: write the full HTML document skeleton and report header
    cat > "${HTML_FILE}" << 'HTMLEOF'
<!DOCTYPE html>
<html lang="en" data-carbon-theme="g100" id="html-root">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Cluster Health Check Report</title>
    <link rel="preconnect" href="https://1.www.s81c.com">
    <link rel="stylesheet" href="https://1.www.s81c.com/common/carbon/web-components/tag/v2/latest/plex.css">
    <style>
        :root {
            --cds-background: #161616; --cds-layer-01: #262626; --cds-layer-02: #393939;
            --cds-layer-03: #525252;
            --cds-border-subtle-01: #393939; --cds-border-strong-01: #525252;
            --cds-text-primary: #f4f4f4; --cds-text-secondary: #c6c6c6;
            --cds-text-placeholder: #6f6f6f;
            --cds-interactive: #4589ff; --cds-link-primary: #78a9ff; --cds-link-primary-hover: #a6c8ff;
            --cds-support-success: #42be65; --cds-support-warning: #f1c21b;
            --cds-support-error: #fa4d56; --cds-support-info: #4589ff;
            --cds-tag-green-background: #071908; --cds-tag-green-color: #42be65;
            --cds-tag-yellow-background: #302400; --cds-tag-yellow-color: #f1c21b;
            --cds-tag-red-background: #2d0709; --cds-tag-red-color: #ff8389;
            --toggle-track: #6f6f6f; --toggle-thumb: #f4f4f4;
            --cds-spacing-01:2px; --cds-spacing-02:4px; --cds-spacing-03:8px;
            --cds-spacing-04:12px; --cds-spacing-05:16px; --cds-spacing-06:24px;
            --cds-spacing-07:32px;
        }
        [data-carbon-theme="g10"] {
            --cds-background: #f4f4f4; --cds-layer-01: #ffffff; --cds-layer-02: #f4f4f4;
            --cds-layer-03: #e0e0e0;
            --cds-border-subtle-01: #e0e0e0; --cds-border-strong-01: #8d8d8d;
            --cds-text-primary: #161616; --cds-text-secondary: #525252;
            --cds-text-placeholder: #a8a8a8;
            --cds-interactive: #0f62fe; --cds-link-primary: #0f62fe; --cds-link-primary-hover: #0043ce;
            --cds-support-success: #198038; --cds-support-warning: #b28600;
            --cds-support-error: #da1e28; --cds-support-info: #0f62fe;
            --cds-tag-green-background: #defbe6; --cds-tag-green-color: #0e6027;
            --cds-tag-yellow-background: #fcf4d6; --cds-tag-yellow-color: #684e00;
            --cds-tag-red-background: #fff1f1; --cds-tag-red-color: #a2191f;
            --toggle-track: #8d8d8d; --toggle-thumb: #ffffff;
        }
        *, *::before, *::after { box-sizing: border-box; }
        body { font-family: 'IBM Plex Sans','Helvetica Neue',Arial,sans-serif; background-color: var(--cds-background); color: var(--cds-text-primary); font-size: 14px; line-height: 1.42857; padding: var(--cds-spacing-06); max-width: 1056px; margin: 0 auto; transition: background-color 0.2s ease, color 0.2s ease; }
        code, pre { font-family: 'IBM Plex Mono','Menlo','Courier New',monospace; font-size: 12px; }
        .report-header-details { background-color: var(--cds-layer-01); border-left: 4px solid var(--cds-interactive); margin-bottom: var(--cds-spacing-06); }
        .report-header-summary { display: flex; align-items: center; gap: var(--cds-spacing-03); padding: var(--cds-spacing-04) var(--cds-spacing-07); cursor: pointer; list-style: none; user-select: none; }
        .report-header-summary::-webkit-details-marker { display: none; }
        .report-header-summary::before { content: "▶"; font-size: 10px; color: var(--cds-text-secondary); flex-shrink: 0; }
        details.report-header-details[open] .report-header-summary::before { content: "▼"; }
        .report-header-summary h1 { font-size: 20px; font-weight: 400; margin: 0; color: var(--cds-text-primary); }
        .report-header-body { padding: 0 var(--cds-spacing-07) var(--cds-spacing-06); }
        .report-header-body div { font-size: 12px; color: var(--cds-text-secondary); margin: var(--cds-spacing-01) 0; font-family: 'IBM Plex Mono',monospace; }
        details.module-detail { background-color: var(--cds-layer-01); border-left: 4px solid var(--cds-interactive); margin-bottom: var(--cds-spacing-05); }
        details.module-detail.status-pass { border-left-color: var(--cds-support-success); }
        details.module-detail.status-warn { border-left-color: var(--cds-support-warning); }
        details.module-detail.status-fail { border-left-color: var(--cds-support-error); }
        .module-summary { padding: var(--cds-spacing-04) var(--cds-spacing-06); cursor: pointer; user-select: none; list-style: none; display: flex; align-items: center; gap: var(--cds-spacing-03); }
        .module-summary::-webkit-details-marker { display: none; }
        .module-summary-chevron { font-size: 10px; color: var(--cds-text-secondary); flex-shrink: 0; width: 12px; }
        details.module-detail[open] .module-summary-chevron::before { content: "▼"; }
        details.module-detail:not([open]) .module-summary-chevron::before { content: "▶"; }
        .module-summary-title { display: flex; align-items: center; gap: var(--cds-spacing-03); flex: 1 1 auto; font-size: 16px; font-weight: 600; color: var(--cds-text-primary); }
        .ns-label { white-space: nowrap; flex-shrink: 0; }
        .ns-label strong { color: var(--cds-tag-blue-color); }
        .cluster-status-badge { display: inline-flex; align-items: center; height: 24px; padding: 0 var(--cds-spacing-04); font-size: 12px; font-weight: 600; letter-spacing: 0.32px; white-space: nowrap; margin-left: auto; }
        .badge-pass { background-color: var(--cds-tag-green-background); color: var(--cds-tag-green-color); }
        .badge-warn { background-color: var(--cds-tag-yellow-background); color: var(--cds-tag-yellow-color); }
        .badge-fail { background-color: var(--cds-tag-red-background); color: var(--cds-tag-red-color); }
        .module-body { padding: 0 var(--cds-spacing-06) var(--cds-spacing-05); }
        .module-meta { display: flex; flex-wrap: wrap; gap: var(--cds-spacing-06); font-size: 12px; color: var(--cds-text-secondary); margin-bottom: var(--cds-spacing-04); font-family: 'IBM Plex Mono',monospace; }
        .module-meta code { color: var(--cds-link-primary); background: transparent; }
        .module-stats { display: flex; gap: var(--cds-spacing-03); flex-wrap: wrap; margin-bottom: var(--cds-spacing-05); }
        .stat { display: inline-flex; align-items: center; gap: var(--cds-spacing-02); padding: var(--cds-spacing-02) var(--cds-spacing-04); background-color: var(--cds-layer-02); font-size: 12px; }
        .stat strong { font-weight: 600; }
        .stat-pass strong { color: var(--cds-support-success); }
        .stat-warn strong { color: var(--cds-support-warning); }
        .stat-fail strong { color: var(--cds-support-error); }
        .section { background-color: var(--cds-layer-02); padding: var(--cds-spacing-04) var(--cds-spacing-05); margin-bottom: var(--cds-spacing-03); border-left: 3px solid var(--cds-border-subtle-01); }
        .section h2 { margin: 0 0 var(--cds-spacing-03) 0; font-size: 12px; font-weight: 600; letter-spacing: 0.32px; text-transform: uppercase; color: var(--cds-text-secondary); border-bottom: 1px solid var(--cds-border-subtle-01); padding-bottom: var(--cds-spacing-03); }
        .pass  { color: var(--cds-support-success); padding: var(--cds-spacing-01) 0; font-family: 'IBM Plex Mono',monospace; font-size: 12px; }
        .warn  { color: var(--cds-support-warning); padding: var(--cds-spacing-01) 0; font-family: 'IBM Plex Mono',monospace; font-size: 12px; }
        .fail  { color: var(--cds-support-error);   padding: var(--cds-spacing-01) 0; font-family: 'IBM Plex Mono',monospace; font-size: 12px; }
        .info  { color: var(--cds-text-secondary);  padding: var(--cds-spacing-01) 0; font-family: 'IBM Plex Mono',monospace; font-size: 12px; }
        .ibm-header { display: flex; align-items: center; gap: var(--cds-spacing-05); background-color: #000; padding: 0 var(--cds-spacing-07); height: 48px; margin: calc(-1 * var(--cds-spacing-06)) calc(-1 * var(--cds-spacing-06)) var(--cds-spacing-06); }
        .ibm-header-logo { font-size: 14px; font-weight: 600; color: #f4f4f4; letter-spacing: 0.16px; white-space: nowrap; }
        .ibm-header-logo span { color: var(--cds-interactive); }
        .ibm-header-divider { width: 1px; height: 16px; background-color: #393939; }
        .ibm-header-title { font-size: 14px; font-weight: 400; color: #c6c6c6; }
        .ibm-header-spacer { flex: 1 1 auto; }
        .header-toggle-wrap { display: flex; align-items: center; gap: var(--cds-spacing-03); }
        .header-toggle-label { font-size: 12px; color: #c6c6c6; white-space: nowrap; letter-spacing: 0.32px; }
        .cds-toggle { position: relative; display: inline-flex; align-items: center; cursor: pointer; user-select: none; }
        .cds-toggle input[type="checkbox"] { position: absolute; opacity: 0; width: 0; height: 0; }
        .cds-toggle-track { position: relative; width: 48px; height: 24px; background-color: var(--toggle-track); border-radius: 999px; flex-shrink: 0; transition: background-color 0.15s; }
        .cds-toggle input:checked + .cds-toggle-track { background-color: var(--cds-interactive); }
        .cds-toggle-track::after { content: ''; position: absolute; top: 3px; left: 3px; width: 18px; height: 18px; background-color: var(--toggle-thumb); border-radius: 50%; transition: transform 0.15s; }
        .cds-toggle input:checked + .cds-toggle-track::after { transform: translateX(24px); }
        .env-info-card { background-color: var(--cds-layer-01); border-left: 4px solid var(--cds-support-info); padding: var(--cds-spacing-05) var(--cds-spacing-06); margin-bottom: var(--cds-spacing-05); }
        .env-info-title { display: flex; align-items: center; gap: var(--cds-spacing-03); font-size: 14px; font-weight: 600; color: var(--cds-text-primary); margin-bottom: var(--cds-spacing-04); letter-spacing: 0.16px; }
        .env-info-icon { width: 16px; height: 16px; fill: var(--cds-support-info); flex-shrink: 0; }
        .env-info-grid { display: grid; grid-template-columns: 1fr; gap: var(--cds-spacing-03); }
        .env-info-item { font-size: 12px; font-family: 'IBM Plex Mono',monospace; line-height: 1.4; color: var(--cds-text-secondary); padding: var(--cds-spacing-01) 0; }
    </style>
</head>
<body>
<div class="ibm-header">
    <span class="ibm-header-logo">IBM <span>Cloud Pak for Business Automation</span></span>
    <div class="ibm-header-divider"></div>
    <span class="ibm-header-title">Health Check Report</span>
    <div class="ibm-header-spacer"></div>
    <div class="header-toggle-wrap">
        <span class="header-toggle-label">Dark mode</span>
        <label class="cds-toggle" aria-label="Toggle dark mode">
            <input type="checkbox" checked id="dark-mode-toggle"
                   onchange="(function(cb){document.getElementById('html-root').setAttribute('data-carbon-theme',cb.checked?'g100':'g10');})(this)">
            <span class="cds-toggle-track"></span>
        </label>
    </div>
</div>
HTMLEOF
    cat >> "${HTML_FILE}" << EOF
<details class="report-header-details">
<summary class="report-header-summary"><h1>Cluster Health Check Report</h1></summary>
<div class="report-header-body">
    <div>Version: ${VERSION}</div>
    <div>Data Directory: ${DATA_DIR_DISPLAY}</div>
    <div>Generated: $(date '+%Y-%m-%d %H:%M:%S')</div>
</div>
</details>
EOF
fi

# ── banner ────────────────────────────────────────────────────────────────────
echo "=========================================="
echo "  Cluster Health Check  v${VERSION}"
echo "=========================================="
echo "  Data dir : ${DATA_DIR_DISPLAY}"
echo "  Started  : $(date '+%Y-%m-%d %H:%M:%S')"
echo "=========================================="
if [[ "${STANDALONE}" == "true" ]]; then
    echo "  JSONL    : ${JSONL_FILE}"
    echo "  HTML     : ${HTML_FILE}"
    echo "=========================================="
fi

# Create temporary file for HTML section buffering
> "${HTML_FILE}.tmp"
> "${HTML_FILE}.sec"

# ══════════════════════════════════════════════════════════════════════════════
# Environmental Information Checks
# (run before validation sections; results go to env buffer, not section output)
# ══════════════════════════════════════════════════════════════════════════════

# ── 4.1 Platform & Cluster Version ───────────────────────────────────────────
# Uses only data written by gather_cluster.sh:
#   clusterversion/clusterversion-get.log          (OpenShift)
#   clusterversion/<name>/<name>.yaml              (OpenShift, fallback)
#   node/<name>/<name>.yaml                        (plain Kubernetes)
_JSONL_OBJECT_DIR=""
CV_FILE="${DATA_DIR}/clusterversion/clusterversion-get.log"
OCP_VERSION=""
if [[ -f "${CV_FILE}" ]]; then
    # Columns: NAME  VERSION  AVAILABLE  PROGRESSING  SINCE  STATUS
    OCP_VERSION=$(awk 'NR>1 && $2!="" {print $2; exit}' "${CV_FILE}" 2>/dev/null || true)
fi
if [[ -z "${OCP_VERSION}" ]]; then
    # Fallback: first Completed entry in status.history of the clusterversion yaml
    for _cv_yaml in "${DATA_DIR}/clusterversion/"*/*.yaml; do
        [[ -f "${_cv_yaml}" ]] || continue
        OCP_VERSION=$(awk '/^  history:/{in_h=1} in_h && /state: Completed/{ok=1} in_h && ok && /version:/{print $2; exit}' "${_cv_yaml}" 2>/dev/null || true)
        [[ -n "${OCP_VERSION}" ]] && break
    done
fi
if [[ -n "${OCP_VERSION}" ]]; then
    env_info "Openshift (OCP) version: ${OCP_VERSION}" "Platform"
else
    # No clusterversion resource (plain Kubernetes): use status.nodeInfo.kubeletVersion from a node yaml
    K8S_VERSION=""
    for _node_yaml in "${DATA_DIR}/node/"*/*.yaml; do
        [[ -f "${_node_yaml}" ]] || continue
        K8S_VERSION=$(awk '/^    kubeletVersion:/{print $2; exit}' "${_node_yaml}" 2>/dev/null || true)
        [[ -n "${K8S_VERSION}" ]] && break
    done
    [[ -n "${K8S_VERSION}" ]] && env_info "Kubernetes(CNCF) version: ${K8S_VERSION}" "Platform"
fi

# ── 4.3 FIPS Mode ────────────────────────────────────────────────────────────
# Uses only data written by gather_cluster.sh:
#   machineconfigpool/<pool>/<pool>.yaml  (OpenShift: FIPS installs add a 99-<pool>-fips MachineConfig)
#   node/<name>/<name>.yaml               (FIPS annotation)
FIPS_FOUND=false
for _mcp_yaml in "${DATA_DIR}/machineconfigpool/"*/*.yaml; do
    [[ -f "${_mcp_yaml}" ]] || continue
    if grep -qiE '^\s+name:\s+\S*fips' "${_mcp_yaml}" 2>/dev/null; then
        FIPS_FOUND=true
        break
    fi
done
if [[ "${FIPS_FOUND}" == "false" ]]; then
    for _node_yaml in "${DATA_DIR}/node/"*/*.yaml; do
        [[ -f "${_node_yaml}" ]] || continue
        if grep -q 'fips-enabled.*true\|node.openshift.io/fips.*true' "${_node_yaml}" 2>/dev/null; then
            FIPS_FOUND=true
            break
        fi
    done
fi
[[ "${FIPS_FOUND}" == "true" ]] && env_info "FIPS mode: enabled" "Security"

# ── 4.4 Cert-Manager Provider ─────────────────────────────────────────────────
# Uses only data written by gather_cluster.sh: olm-data/csv-all-namespaces.log
# (columns: NAMESPACE  NAME  DISPLAY  VERSION  REPLACES  PHASE).
# Issuer/ClusterIssuer YAMLs cannot identify the provider (all use cert-manager.io).
# Operator CSVs are copied into many namespaces, so each name/phase is listed once.
#   ibm-cert-manager-operator*                       -> IBM Cert-Manager
#   cert-manager-operator* / openshift-cert-manager* -> Red Hat Cert-Manager
#   any other CSV containing cert-manager/certmanager -> third-party
_csv_log="${DATA_DIR}/olm-data/csv-all-namespaces.log"
if [[ -f "${_csv_log}" ]]; then
    _certmgr_csvs=$(awk 'NR>1 && tolower($2) ~ /cert-?manager/ && !seen[$2 SUBSEP $NF]++ {print $2, $NF}' "${_csv_log}" 2>/dev/null || true)
    CERTMGR_FOUND=false
    while read -r _csv_name _csv_phase; do
        [[ -n "${_csv_name}" ]] || continue
        case "${_csv_name}" in
            ibm-cert-manager-operator*)                  _certmgr_provider="IBM Cert-Manager" ;;
            cert-manager-operator*|openshift-cert-manager*) _certmgr_provider="Red Hat Cert-Manager" ;;
            *)                                           _certmgr_provider="Third-party Cert-Manager" ;;
        esac
        env_info "Cert-Manager provider: ${_certmgr_provider} (${_csv_name}, phase: ${_csv_phase})" "Security"
        CERTMGR_FOUND=true
    done <<< "${_certmgr_csvs}"
    if [[ "${CERTMGR_FOUND}" == "false" ]]; then
        env_info "Cert-Manager provider: none detected (no IBM, Red Hat or third-party cert-manager operator found in olm-data/csv-all-namespaces.log)" "Security"
    fi
else
    env_info "Cert-Manager provider: unknown (olm-data/csv-all-namespaces.log was not gathered)" "Security"
fi

# ══════════════════════════════════════════════════════════════════════════════
section "Node Health Check"
# ══════════════════════════════════════════════════════════════════════════════

NODES_DIR="${DATA_DIR}/node"
if [[ -d "${NODES_DIR}" ]]; then
    NOT_READY_NODES=""
    
    for node_dir in "${NODES_DIR}"/*/; do
        if [[ -d "${node_dir}" ]]; then
            node_name=$(basename "${node_dir}")
            node_yaml="${node_dir}/${node_name}.yaml"
            
            if [[ -f "${node_yaml}" ]]; then
                _JSONL_KIND="Node"
                _JSONL_NAME="${node_name}"
                _JSONL_OBJECT_DIR="cluster/node/${node_name}"
                _JSONL_KIND_LOG="cluster/node/node-get.log"
                # Check if node is Ready by looking at status conditions
                if ! awk '
                    /^  - / {
                        if (is_ready && has_true) found=1
                        is_ready=0; has_true=0
                    }
                    /type: Ready/   { is_ready=1 }
                    /status: "True"/ { has_true=1 }
                    END { if (is_ready && has_true) found=1; exit (found ? 0 : 1) }
                ' "${node_yaml}"; then
                    NOT_READY_NODES="${NOT_READY_NODES}${node_name}"$'\n'
                else
                    pass
                fi
            fi
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
    
    if [[ -n "${NOT_READY_NODES}" ]]; then
        _JSONL_KIND="Node"; _JSONL_KIND_LOG="cluster/node/node-get.log"
        while IFS= read -r node; do
            [[ -n "${node}" ]] || continue
            _JSONL_NAME="${node}"
            _JSONL_OBJECT_DIR="cluster/node/${node}"
            fail "Node ${node}: not in Ready state"
        done <<< "${NOT_READY_NODES}"
        _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
    fi
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Cluster Operators Health"
# ══════════════════════════════════════════════════════════════════════════════

CO_GET="${DATA_DIR}/clusteroperator/clusteroperator-get.log"
_JSONL_KIND="ClusterOperator"
_JSONL_KIND_LOG="cluster/clusteroperator/clusteroperator-get.log"
if [[ -f "${CO_GET}" ]]; then
    # Check for operators not in Available state or Degraded
    UNAVAIL_OPS=$(awk 'NR>1 && $3=="False" {print $1}' "${CO_GET}" 2>/dev/null || true)
    DEGRADED_OPS=$(awk 'NR>1 && $5=="True" {print $1}' "${CO_GET}" 2>/dev/null || true)
    
    if [[ -n "${UNAVAIL_OPS}" ]]; then
        while IFS= read -r op; do
            [[ -n "${op}" ]] || continue
            _JSONL_NAME="${op}"
            _JSONL_OBJECT_DIR="cluster/clusteroperator/${op}"
            fail "ClusterOperator ${op}: not Available"
            _JSONL_OBJECT_DIR=""
        done <<< "${UNAVAIL_OPS}"
    fi
    
    if [[ -n "${DEGRADED_OPS}" ]]; then
        while IFS= read -r op; do
            [[ -n "${op}" ]] || continue
            _JSONL_NAME="${op}"
            _JSONL_OBJECT_DIR="cluster/clusteroperator/${op}"
            fail "ClusterOperator ${op}: Degraded"
            _JSONL_OBJECT_DIR=""
        done <<< "${DEGRADED_OPS}"
    fi
    
    # Count passes
    if [[ -z "${UNAVAIL_OPS}" && -z "${DEGRADED_OPS}" ]]; then
        TOTAL_OPS=$(awk 'NR>1 {count++} END {print count+0}' "${CO_GET}")
        for ((i=0; i<TOTAL_OPS; i++)); do pass; done
    fi
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Persistent Volumes Status"
# ══════════════════════════════════════════════════════════════════════════════

PV_GET="${DATA_DIR}/persistentvolume/persistentvolume-get.log"
_JSONL_KIND="PersistentVolume"
_JSONL_KIND_LOG="cluster/persistentvolume/persistentvolume-get.log"
if [[ -f "${PV_GET}" ]]; then
    # Check for PVs not in Bound status (column 5)
    NOT_BOUND_PVS=$(awk 'NR>1 && $5!="Bound" {print $1, $5}' "${PV_GET}" 2>/dev/null || true)
    
    if [[ -n "${NOT_BOUND_PVS}" ]]; then
        while IFS= read -r pv_line; do
            [[ -n "${pv_line}" ]] || continue
            _JSONL_NAME=$(echo "${pv_line}" | awk '{print $1}')
            _JSONL_OBJECT_DIR="cluster/persistentvolume/${_JSONL_NAME}"
            pv_status=$(echo "${pv_line}" | awk '{print $2}')
            if [[ "${pv_status}" == "Released" ]]; then
                warn "PV ${_JSONL_NAME}: status=${pv_status} (PVC deleted; volume may be reclaimable)"
            else
                fail "PV ${_JSONL_NAME}: status=${pv_status} (expected Bound)"
            fi
        done <<< "${NOT_BOUND_PVS}"
    else
        TOTAL_PVS=$(awk 'NR>1 {count++} END {print count+0}' "${PV_GET}")
        for ((i=0; i<TOTAL_PVS; i++)); do pass; done
    fi
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "OpenShift Marketplace Catalogs"
# ══════════════════════════════════════════════════════════════════════════════

CATALOG_GET="${DATA_DIR}/olm-data/openshift-marketplace/catalogsource/catalogsource-get.log"
_JSONL_KIND="CatalogSource"
_JSONL_KIND_LOG="cluster/olm-data/openshift-marketplace/catalogsource/catalogsource-get.log"
_JSONL_OBJECT_DIR="cluster/olm-data/openshift-marketplace/catalogsource/catalogsource-get.log"
if [[ -f "${CATALOG_GET}" ]]; then
    # Check for ibm-operator-catalog
    if grep -q "ibm-operator-catalog" "${CATALOG_GET}"; then
        _JSONL_NAME="ibm-operator-catalog"
        info "ibm-operator-catalog found in openshift-marketplace"
        
        # List subscriptions that reference it
        SUB_LOG="${DATA_DIR}/olm-data/subscriptions-all-namespaces.log"
        if [[ -f "${SUB_LOG}" ]]; then
            IBM_SUBS=$(awk '$4=="ibm-operator-catalog" {print $1, $2}' "${SUB_LOG}" 2>/dev/null || true)
            if [[ -n "${IBM_SUBS}" ]]; then
                _JSONL_OBJECT_DIR="cluster/olm-data/subscriptions-all-namespaces.log"
                info "Subscriptions referencing ibm-operator-catalog:"
                _JSONL_OBJECT_DIR=""
                echo "${IBM_SUBS}" | while IFS= read -r sub; do
                    [[ -n "${sub}" ]] && info "  - ${sub}"
                done
            fi
        fi
    else
        pass
    fi
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Jobs Status Check"
# ══════════════════════════════════════════════════════════════════════════════

# Jobs in the openshift-marketplace namespace (collected by gather_cluster.sh).
# Log is 'get jobs -n openshift-marketplace -o wide' (no NAMESPACE column).
# Newer oc versions have a STATUS column; older ones only have COMPLETIONS.
JOBS_LOG="${DATA_DIR}/olm-data/openshift-marketplace/jobs/jobs-get.log"
_JSONL_KIND="Job"
_JSONL_KIND_LOG="cluster/olm-data/openshift-marketplace/jobs/jobs-get.log"
if [[ -f "${JOBS_LOG}" ]]; then
    _job_status_col=0
    _job_comp_col=0
    while IFS= read -r job_line; do
        [[ -n "${job_line}" ]] || continue
        read -ra _job_f <<< "${job_line}"
        if [[ "${_job_f[0]}" == "NAME" ]]; then
            for _i in "${!_job_f[@]}"; do
                [[ "${_job_f[$_i]}" == "STATUS" ]]      && _job_status_col=$((_i+1))
                [[ "${_job_f[$_i]}" == "COMPLETIONS" ]] && _job_comp_col=$((_i+1))
            done
            continue
        fi
        _JSONL_NAME="${_job_f[0]}"
        _JSONL_OBJECT_DIR="cluster/olm-data/openshift-marketplace/jobs/${_JSONL_NAME}"
        if [[ "${_job_status_col}" -gt 0 ]]; then
            job_status="${_job_f[$((_job_status_col-1))]}"
            case "${job_status}" in
                Complete) pass ;;
                Failed)   fail "Job ${_JSONL_NAME}: status=Failed (openshift-marketplace)" ;;
                *)        warn "Job ${_JSONL_NAME}: status=${job_status} (openshift-marketplace)" ;;
            esac
        elif [[ "${_job_comp_col}" -gt 0 ]]; then
            job_completions="${_job_f[$((_job_comp_col-1))]}"
            if [[ "${job_completions%/*}" == "${job_completions#*/}" ]]; then
                pass
            else
                fail "Job ${_JSONL_NAME}: completions=${job_completions} (openshift-marketplace)"
            fi
        fi
    done < "${JOBS_LOG}"
    unset _job_status_col _job_comp_col _job_f _i
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "CPFS 3.x Detection"
# ══════════════════════════════════════════════════════════════════════════════

CSV_LOG="${DATA_DIR}/olm-data/csv-all-namespaces.log"
_JSONL_KIND="ClusterServiceVersion"
_JSONL_KIND_LOG="cluster/olm-data/csv-all-namespaces.log"
_JSONL_OBJECT_DIR="cluster/olm-data/csv-all-namespaces.log"
_JSONL_NAME="common-service-operator.v3"
if [[ -f "${CSV_LOG}" ]]; then
    # Check for common-service-operator.v3
    CPFS3_CSVS=$(grep "common-service-operator\.v3" "${CSV_LOG}" 2>/dev/null || true)
    
    if [[ -n "${CPFS3_CSVS}" ]]; then
        warn "CPFS 3.x found in the cluster"
        _JSONL_OBJECT_DIR=""
        echo "${CPFS3_CSVS}" | while IFS= read -r csv; do
            [[ -n "${csv}" ]] && info "  - ${csv}"
        done
    else
        pass
    fi
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "CPFS Control Namespace Check"
# ══════════════════════════════════════════════════════════════════════════════

COMMON_SERVICE_MAP="${DATA_DIR}/kube-public-configmaps/common-service-maps/common-service-maps.yaml"
CSV_LOG="${DATA_DIR}/olm-data/csv-all-namespaces.log"
_JSONL_KIND="ClusterServiceVersion"
_JSONL_KIND_LOG="cluster/olm-data/csv-all-namespaces.log"
_JSONL_OBJECT_DIR="cluster/olm-data/csv-all-namespaces.log"
if [[ -f "${COMMON_SERVICE_MAP}" ]]; then
    # Extract control namespace
    CONTROL_NS=$(grep "controlNamespace:" "${COMMON_SERVICE_MAP}" | awk '{print $2}' | tr -d '\r')
    
    if [[ -n "${CONTROL_NS}" ]]; then
        # Check for CSVs in that namespace
        if [[ -f "${CSV_LOG}" ]]; then
            CONTROL_NS_CSVS=$(awk -v ns="${CONTROL_NS}" '$1==ns {print $0}' "${CSV_LOG}" 2>/dev/null || true)
            
            if [[ -n "${CONTROL_NS_CSVS}" ]]; then
                _JSONL_NAME="${CONTROL_NS}"
                info "Operators found in the CPFS 3.x control namespace (${CONTROL_NS})"
                _JSONL_OBJECT_DIR=""
                echo "${CONTROL_NS_CSVS}" | while IFS= read -r csv; do
                    [[ -n "${csv}" ]] && info "  - ${csv}"
                done
            else
                pass
            fi
        fi
    else
        pass
    fi
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "IBM Common Services Namespace Check"
# ══════════════════════════════════════════════════════════════════════════════

CSV_LOG="${DATA_DIR}/olm-data/csv-all-namespaces.log"
_JSONL_KIND="ClusterServiceVersion"
_JSONL_KIND_LOG="cluster/olm-data/csv-all-namespaces.log"
_JSONL_OBJECT_DIR="cluster/olm-data/csv-all-namespaces.log"
_JSONL_NAME="ibm-common-services"
if [[ -f "${CSV_LOG}" ]]; then
    # Check for operators in ibm-common-services namespace
    IBM_CS_CSVS=$(awk '$1=="ibm-common-services" {print $0}' "${CSV_LOG}" 2>/dev/null || true)
    
    if [[ -n "${IBM_CS_CSVS}" ]]; then
        info "Operators found in the ibm-common-services namespace"
        _JSONL_OBJECT_DIR=""
        echo "${IBM_CS_CSVS}" | while IFS= read -r csv; do
            [[ -n "${csv}" ]] && info "  - ${csv}"
        done
    else
        pass
    fi
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Machine Config Pools Status"
# ══════════════════════════════════════════════════════════════════════════════

MCP_GET="${DATA_DIR}/machineconfigpool/machineconfigpool-get.log"
_JSONL_KIND="MachineConfigPool"
_JSONL_KIND_LOG="cluster/machineconfigpool/machineconfigpool-get.log"
if [[ -f "${MCP_GET}" ]]; then
    # Check for MCPs with UPDATED=False, UPDATING=True, or DEGRADED=True
    BAD_MCPS=$(awk 'NR>1 && ($3=="False" || $4=="True" || $5=="True") {print $0}' "${MCP_GET}" 2>/dev/null || true)
    
    if [[ -n "${BAD_MCPS}" ]]; then
        while IFS= read -r mcp_line; do
            [[ -n "${mcp_line}" ]] || continue
            _JSONL_NAME=$(echo "${mcp_line}" | awk '{print $1}')
            _JSONL_OBJECT_DIR="cluster/machineconfigpool/${_JSONL_NAME}"
            fail "MachineConfigPool ${_JSONL_NAME}: unexpected state (${mcp_line})"
            _JSONL_OBJECT_DIR=""
        done <<< "${BAD_MCPS}"
    else
        TOTAL_MCPS=$(awk 'NR>1 {count++} END {print count+0}' "${MCP_GET}")
        for ((i=0; i<TOTAL_MCPS; i++)); do pass; done
    fi
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Air Gap Detection (ICSP / IDMS)"
# ══════════════════════════════════════════════════════════════════════════════

AIRGAP_FOUND=false

ICSP_DIR="${DATA_DIR}/imagecontentsourcepolicy"
_JSONL_KIND="ImageContentSourcePolicy"
if [[ -d "${ICSP_DIR}" ]]; then
    # Check all ICSP YAML files for icr.io/cpopen
    for icsp_subdir in "${ICSP_DIR}"/*/; do
        if [[ -d "${icsp_subdir}" ]]; then
            icsp_name=$(basename "${icsp_subdir}")
            _JSONL_NAME="${icsp_name}"
            _JSONL_OBJECT_DIR="cluster/imagecontentsourcepolicy/${icsp_name}"
            for yaml_file in "${icsp_subdir}"*.yaml; do
                if [[ -f "${yaml_file}" ]]; then
                    if grep -q "source: icr.io/cpopen" "${yaml_file}"; then
                        env_info "Air Gap detected. icsp - ${icsp_name}" "AirGap" "cluster/imagecontentsourcepolicy/${icsp_name}"
                        AIRGAP_FOUND=true
                    fi
                fi
            done
        fi
    done
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""

IDMS_DIR="${DATA_DIR}/imagedigestmirrorset"
_JSONL_KIND="ImageDigestMirrorSet"
if [[ -d "${IDMS_DIR}" ]]; then
    # Check all IDMS YAML files for icr.io/cpopen
    for idms_subdir in "${IDMS_DIR}"/*/; do
        if [[ -d "${idms_subdir}" ]]; then
            idms_name=$(basename "${idms_subdir}")
            _JSONL_NAME="${idms_name}"
            _JSONL_OBJECT_DIR="cluster/imagedigestmirrorset/${idms_name}"
            for yaml_file in "${idms_subdir}"*.yaml; do
                if [[ -f "${yaml_file}" ]]; then
                    if grep -q "source: icr.io/cpopen" "${yaml_file}"; then
                        env_info "Air Gap detected. idms - ${idms_name}" "AirGap" "cluster/imagedigestmirrorset/${idms_name}"
                        AIRGAP_FOUND=true
                    fi
                fi
            done
        fi
    done
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""

if [[ "${AIRGAP_FOUND}" == "false" ]]; then
    pass
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
# Summary
# ══════════════════════════════════════════════════════════════════════════════
echo ""
echo "=========================================="
echo "  Cluster Health Check Summary"
echo "=========================================="
_green  "  PASS : ${PASS}"
_yellow "  WARN : ${WARN}"
_red    "  FAIL : ${FAIL}"
echo "  Total: $((PASS+WARN+FAIL))"
echo "=========================================="
if [[ "${STANDALONE}" == "true" ]]; then
    echo "  JSONL : ${JSONL_FILE}"
    echo "  HTML  : ${HTML_FILE}"
    echo "=========================================="
fi

# ── Finalize HTML ─────────────────────────────────────────────────────────────
# HTML layout:
#   1. Summary block (PASS/WARN/FAIL + directory) — written first so it sits at the top
#   2. Collapsible <details> (starts open) containing every individual section
#   3. </body></html> in standalone mode only

# Determine summary badge CSS class based on results
if [[ "${FAIL}" -gt 0 ]]; then
    SUMMARY_BADGE_CLASS="badge-fail"
    SUMMARY_STATUS="FAIL"
    SUMMARY_OPEN_ATTR=" open"
elif [[ "${WARN}" -gt 0 ]]; then
    SUMMARY_BADGE_CLASS="badge-warn"
    SUMMARY_STATUS="WARN"
    SUMMARY_OPEN_ATTR=""
else
    SUMMARY_BADGE_CLASS="badge-pass"
    SUMMARY_STATUS="PASS"
    SUMMARY_OPEN_ATTR=""
fi

SECTION_COUNT=$(grep -c "class='section'" "${HTML_FILE}.tmp" 2>/dev/null || true)
SECTION_COUNT=${SECTION_COUNT:-0}

# ── Standalone: render env-info-card from local buffer ───────────────────────
if [[ "${STANDALONE}" == "true" && -s "${HTML_FILE}.env" ]]; then
    {
        echo '<div class="env-info-card">'
        echo '    <div class="env-info-title">'
        echo '        <svg class="env-info-icon" viewBox="0 0 32 32" aria-hidden="true">'
        echo '            <path d="M16 2a14 14 0 1 0 14 14A14 14 0 0 0 16 2zm0 5a1.5 1.5 0 1 1-1.5 1.5A1.5 1.5 0 0 1 16 7zm4 17h-8v-2h3v-7h-2v-2h4v9h3z"/>'
        echo '        </svg>'
        echo '        <span>Environment Information</span>'
        echo '    </div>'
        echo '    <div class="env-info-grid">'
        while IFS=$'\t' read -r _ei_mod _ei_cat _ei_msg _ei_obj; do
            [[ -z "${_ei_msg}" ]] && continue
            _safe_html="${_ei_msg//&/&amp;}"
            _safe_html="${_safe_html//</&lt;}"
            _safe_html="${_safe_html//>/&gt;}"
            echo "        <div class=\"env-info-item\"><span class=\"env-info-msg\">${_safe_html}</span></div>"
        done < "${HTML_FILE}.env"
        echo '    </div>'
        echo '</div>'
    } >> "${HTML_FILE}"
    rm -f "${HTML_FILE}.env"
fi

cat >> "${HTML_FILE}" << EOF
<details class="module-detail status-$(echo "${SUMMARY_STATUS}" | tr '[:upper:]' '[:lower:]')"${SUMMARY_OPEN_ATTR}>
<summary class="module-summary">
    <span class="module-summary-chevron"></span>
    <span class="module-summary-title">
        <span>Cluster Health Check</span>
        <span class="cluster-status-badge ${SUMMARY_BADGE_CLASS}">${SUMMARY_STATUS}</span>
    </span>
</summary>
<div class="module-body">
    <div class="module-meta">
        <span>Directory scanned: <a class="path-link" href="../cluster" target="_blank">${DATA_DIR_DISPLAY}</a></span>
        <span>End time: $(date '+%Y-%m-%d %H:%M:%S')</span>
    </div>
    <div class="module-stats">
        <div class="stat stat-pass"><strong>PASS:</strong> ${PASS}</div>
        <div class="stat stat-warn"><strong>WARN:</strong> ${WARN}</div>
        <div class="stat stat-fail"><strong>FAIL:</strong> ${FAIL}</div>
        <div class="stat"><strong>TOTAL:</strong> $((PASS+WARN+FAIL))</div>
    </div>
EOF

# Flush the buffered section content directly into the module body
cat "${HTML_FILE}.tmp" >> "${HTML_FILE}"
rm -f "${HTML_FILE}.tmp" "${HTML_FILE}.sec"

cat >> "${HTML_FILE}" << 'EOF'
</div>
</details>
EOF

if [[ "${STANDALONE}" == "true" ]]; then
    cat >> "${HTML_FILE}" << 'EOF'
</body>
</html>
EOF
fi

if [[ "${FAIL}" -gt 0 ]]; then
    exit 2
elif [[ "${WARN}" -gt 0 ]]; then
    exit 1
else
    exit 0
fi

# Made with Bob
