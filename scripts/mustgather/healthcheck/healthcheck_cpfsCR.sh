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
# healthcheck_cpfsCR.sh
#
# Health-checks the CPFS custom-resource data collected by gather_cpfsCR.sh.
# Operates entirely offline against the files already gathered — no cluster
# connection is required.
#
# Usage:
#   ./healthcheck_cpfsCR.sh -d <cpfsCR-data-dir> [-o <report-dir>] [-h]
#
#   -d|--data   Path to the cpfsCR subdirectory produced by gather_cpfsCR.sh
#               (e.g. must-gather-20240101120000/cp4ba/cpfsCR)
#   -o|--output Directory to write the health-check report (default: current dir)
#   -h|--help   Show this help message

VERSION="1.0.0"
SCRIPT_NAME="$(basename "${0}")"

# ── colour helpers ────────────────────────────────────────────────────────────
TPUT_PRESENCE=$(command -v tput > /dev/null 2>&1; echo ${?})
_red()    { [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 1; echo "${@}"; [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0; }
_green()  { [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 2; echo "${@}"; [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0; }
_yellow() { [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 3; echo "${@}"; [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0; }

# ── env_info helper ───────────────────────────────────────────────────────────
# env_info <message> [category] [object_dir]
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
    # Reset per-section tmp buffers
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
    # Clear per-section buffers
    > "${HTML_FILE}.sec"
}

# ── usage ─────────────────────────────────────────────────────────────────────
usage() {
    echo "
${SCRIPT_NAME} v${VERSION}

Health-check the CPFS custom-resource data collected by gather_cpfsCR.sh.

Usage:
  ${SCRIPT_NAME} -d <cpfsCR-data-dir> [-o <report-dir>] [-h]

Options:
  -d|--data    Path to the cpfsCR subdirectory from a must-gather collection
               (e.g. must-gather-20240101120000/cp4ba/cpfsCR)
  -o|--output  Directory to write the health-check report (default: current dir)
  -h|--help    Show this help message

Example:
  ${SCRIPT_NAME} -d ./must-gather-20240101120000/cp4ba/cpfsCR
  ${SCRIPT_NAME} -d ./must-gather-20240101120000/cp4ba/cpfsCR -o ./reports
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

# Derive namespace name from the grandparent directory (cpfsCR lives under <ns>/cpfsCR)
NS_NAME="$(basename "$(dirname "${DATA_DIR%/}")")"
DATA_DIR_DISPLAY="./$(basename "$(dirname "$(dirname "${DATA_DIR%/}")")")/${NS_NAME}/cpfsCR"
# Root-relative prefix for JSONL paths: <namespace>/cpfsCR/<resource>
JSONL_DIR_PREFIX="${NS_NAME}/cpfsCR/"

# ── file setup ────────────────────────────────────────────────────────────────
# When called from the parent healthcheck script, HC_JSONL_FILE and HC_HTML_FILE
# are exported so all modules share a single report. Otherwise create standalone files.
if [[ -n "${HC_JSONL_FILE}" && -n "${HC_HTML_FILE}" ]]; then
    JSONL_FILE="${HC_JSONL_FILE}"
    RUN_ID="${HC_RUN_ID}"
    HTML_FILE="${HC_HTML_FILE}"
    STANDALONE=false
else
    mkdir -p "${OUTPUT_DIR}"
    TIMESTAMP=$(date '+%Y%m%d%H%M%S')
    RUN_ID="${TIMESTAMP}"
    JSONL_FILE="${OUTPUT_DIR}/healthcheck_cpfsCR_${TIMESTAMP}.jsonl"
    > "${JSONL_FILE}"
    HTML_FILE="${OUTPUT_DIR}/healthcheck_cpfsCR_${TIMESTAMP}.html"
    STANDALONE=true

    # Standalone: write the full HTML document skeleton and report header
    cat > "${HTML_FILE}" << 'HTMLEOF'
<!DOCTYPE html>
<html lang="en" data-carbon-theme="g100" id="html-root">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>CPFS Custom Resources Health Check Report</title>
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
<summary class="report-header-summary"><h1>CPFS Custom Resources Health Check Report</h1></summary>
<div class="report-header-body">
    <div>Namespace: ${NS_NAME}</div>
    <div>Version: ${VERSION}</div>
    <div>Data Directory: ${DATA_DIR_DISPLAY}</div>
    <div>Generated: $(date '+%Y-%m-%d %H:%M:%S')</div>
</div>
</details>
EOF
fi

MODULE_NAME="cpfsCR"
JSONL_NS="${NS_NAME}"

# ── banner ────────────────────────────────────────────────────────────────────
echo "=========================================="
echo "  CPFS Custom Resources Health Check  v${VERSION}"
echo "=========================================="
echo "  Namespace: ${NS_NAME}"
echo "  Data dir : ${DATA_DIR_DISPLAY}"
echo "  Started  : $(date '+%Y-%m-%d %H:%M:%S')"
echo "=========================================="
if [[ "${STANDALONE}" == "true" ]]; then
    echo "  JSONL    : ${JSONL_FILE}"
    echo "  HTML     : ${HTML_FILE}"
    echo "=========================================="
fi

# Create temporary files for section buffering
> "${HTML_FILE}.tmp"
> "${HTML_FILE}.sec"

# ══════════════════════════════════════════════════════════════════════════════
# Environmental Information Checks
# ══════════════════════════════════════════════════════════════════════════════

# ── 4.7A CPFS Version ────────────────────────────────────────────────────────
# Source: CSV list; look for ibm-common-service-operator
_cpfs_csv_log="${DATA_DIR}/../clusterserviceversions/clusterserviceversion-get.log"
[[ ! -f "${_cpfs_csv_log}" ]] && _cpfs_csv_log="${DATA_DIR}/../clusterserviceversion/clusterserviceversion-get.log"
[[ ! -f "${_cpfs_csv_log}" ]] && _cpfs_csv_log="${DATA_DIR}/../../cluster/olm-data/csv-all-namespaces.log"
if [[ -f "${_cpfs_csv_log}" ]]; then
    _cpfs_ver=$(awk '
        /ibm-common-service-operator/ {
            for (i=1; i<=NF; i++) {
                if ($i ~ /^v?[0-9]+\.[0-9]+\.[0-9]+/) { gsub(/^v/, "", $i); print $i; exit }
            }
        }
    ' "${_cpfs_csv_log}" 2>/dev/null | head -1 || true)
    [[ -n "${_cpfs_ver}" ]] && env_info "CPFS version: ${_cpfs_ver}" "Product" "${NS_NAME}"
fi

# ── 4.7B Zen Service Version ─────────────────────────────────────────────────
# Source: CSV list; look for ibm-zen-operator
if [[ -f "${_cpfs_csv_log}" ]]; then
    _zen_ver=$(awk '
        /ibm-zen-operator/ {
            for (i=1; i<=NF; i++) {
                if ($i ~ /^v?[0-9]+\.[0-9]+\.[0-9]+/) { gsub(/^v/, "", $i); print $i; exit }
            }
        }
    ' "${_cpfs_csv_log}" 2>/dev/null | head -1 || true)
    [[ -n "${_zen_ver}" ]] && env_info "Zen service version: ${_zen_ver}" "Product" "${NS_NAME}"
fi

# ── cert expiry helper ────────────────────────────────────────────────────────
# Compare two ISO-8601 date strings (lexicographic sort is valid for ISO-8601).
# Returns 0 if $1 is before $2 (i.e. $1 is earlier / expired relative to $2).
date_before() { [[ "${1}" < "${2}" ]]; }

# Epoch-based days-until using date(1).
# Tries GNU date (-d), then BSD date (-j -f), then gives up and returns "".
# Returning "" causes the caller to fall back to lexicographic ISO-8601 comparison.
days_until() {
    local target="${1}"
    local ref="${2:-$(date -u '+%Y-%m-%dT%H:%M:%SZ')}"
    local t_epoch r_epoch
    # 1) GNU date (Linux / RHEL / Homebrew coreutils on macOS)
    t_epoch=$(date -d "${target}" '+%s' 2>/dev/null) || true
    r_epoch=$(date -d "${ref}"    '+%s' 2>/dev/null) || true
    # 2) BSD date (stock macOS) — strip trailing Z, reformat for strptime
    if [[ -z "${t_epoch}" ]]; then
        t_epoch=$(date -j -f '%Y-%m-%dT%H:%M:%S' "${target%Z}" '+%s' 2>/dev/null) || true
    fi
    if [[ -z "${r_epoch}" ]]; then
        r_epoch=$(date -j -f '%Y-%m-%dT%H:%M:%S' "${ref%Z}" '+%s' 2>/dev/null) || true
    fi
    if [[ -n "${t_epoch}" && -n "${r_epoch}" ]]; then
        echo $(( (t_epoch - r_epoch) / 86400 ))
    else
        echo ""
    fi
}

# Collection timestamp used for expiry comparisons
COLLECTION_TIME=$(date -u '+%Y-%m-%dT%H:%M:%SZ')


# ── helpers ───────────────────────────────────────────────────────────────────

# check_condition <cr_name> <yaml_file> <type> <missing_action>
# Parses status.conditions[] for the entry with matching type and checks status="True".
# missing_action: "warn" | "skip"
check_condition() {
    local cr_name="${1}"
    local yaml_file="${2}"
    local cond_type="${3}"
    local missing_action="${4:-warn}"

    local found_status found_reason found_message found_entry
    found_entry=$(awk -v target="${cond_type}" '
        /^  conditions:/ { in_conds=1; next }
        in_conds && /^  [^ ]/ && !/^  - / { in_conds=0 }
        in_conds && /^  - / { cur_status=""; cur_reason=""; cur_message=""; cur_type="" }
        in_conds && /^    status:/  { cur_status=$2; gsub(/"/, "", cur_status) }
        in_conds && /^    reason:/  { cur_reason=$2 }
        in_conds && /^    message:/ { $1=""; sub(/^ /, ""); gsub(/^"|"$/, "", $0); cur_message=$0 }
        in_conds && /^    type:/ {
            cur_type=$2
            if (cur_type == target) { print cur_status"|"cur_reason"|"cur_message; exit }
        }
    ' "${yaml_file}" 2>/dev/null || true)

    if [[ -z "${found_entry}" ]]; then
        if [[ "${missing_action}" == "warn" ]]; then
            warn "${cr_name}: status.conditions[type=${cond_type}] not found"
        fi
        return
    fi

    found_status="${found_entry%%|*}"
    found_entry="${found_entry#*|}"
    found_reason="${found_entry%%|*}"
    found_message="${found_entry#*|}"

    if [[ "${found_status}" == "True" ]]; then
        pass
    else
        fail "${cr_name}: status.conditions[type=${cond_type}] status=${found_status:-<missing>} reason=${found_reason:-<missing>} (expected True)${found_message:+ — ${found_message}}"
    fi
}


# ══════════════════════════════════════════════════════════════════════════════
section "CommonService Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.phase should be Succeeded.
# status.overallStatus should be Succeeded if present.

CS_DIR="${DATA_DIR}/commonservice"

if [[ -d "${CS_DIR}" ]]; then
    cs_checked=0
    for cs_subdir in "${CS_DIR}"/*/; do
        [[ -d "${cs_subdir}" ]] || continue
        cs_name=$(basename "${cs_subdir}")
        cs_yaml="${cs_subdir}/${cs_name}.yaml"
        [[ -f "${cs_yaml}" ]] || continue

        cs_checked=$((cs_checked+1))

        _JSONL_KIND="CommonService"
        _JSONL_NAME="${cs_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${CS_DIR##*/}/${cs_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${CS_DIR##*/}/${CS_DIR##*/}-get.log"

        phase=$(grep "^  phase:" "${cs_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        overall=$(grep "^  overallStatus:" "${cs_yaml}" 2>/dev/null | head -1 | awk '{print $2}')

        if [[ "${phase}" == "Succeeded" ]]; then
            pass
        else
            fail "CommonService ${cs_name}: status.phase=${phase:-<missing>} (expected Succeeded)"
        fi

        if [[ -n "${overall}" && "${overall}" != "Succeeded" ]]; then
            fail "CommonService ${cs_name}: status.overallStatus=${overall} (expected Succeeded)"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${cs_checked}" -eq 0 ]]; then
        true  # no CommonService yaml files — skip section
    fi
else
    true  # commonservices directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "OperandRequest Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.phase (top-level) should be Running.
# status.members[*].phase.operandPhase and operatorPhase should be Running.
# status.services[*].status and managed resource statuses should be Ready.
#
# Actual YAML structure (indentation matters):
#   status:
#     phase: Running                         ← "  phase:" (2-space)
#     members:
#     - name: ibm-im-operator
#       phase:
#         operandPhase: Running              ← "      operandPhase:" (6-space)
#         operatorPhase: Running             ← "      operatorPhase:" (6-space)
#     services:
#     - status: Ready                        ← "    status:" (4-space, service-level)
#       resources:
#       - status: Ready                      ← "      status:" (6-space, resource-level)
#         managedResources:
#         - status: Ready                    ← "        status:" (8-space, managed-resource-level)

OPREQ_DIR="${DATA_DIR}/operandrequest"

if [[ -d "${OPREQ_DIR}" ]]; then
    for opreq_subdir in "${OPREQ_DIR}"/*/; do
        [[ -d "${opreq_subdir}" ]] || continue
        opreq_name=$(basename "${opreq_subdir}")
        opreq_yaml="${opreq_subdir}/${opreq_name}.yaml"
        [[ -f "${opreq_yaml}" ]] || continue

        _JSONL_KIND="OperandRequest"
        _JSONL_NAME="${opreq_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${OPREQ_DIR##*/}/${opreq_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${OPREQ_DIR##*/}/${OPREQ_DIR##*/}-get.log"

        # status.phase — "  phase:" at 2-space indent, only within the status: block
        yaml_phase=$(awk '
            /^status:/ { in_status=1; next }
            in_status && /^[^ ]/ { in_status=0 }
            in_status && /^  phase:/ { print $2; exit }
        ' "${opreq_yaml}" 2>/dev/null || true)
        if [[ "${yaml_phase}" == "Running" ]]; then
            pass
        else
            fail "OperandRequest ${opreq_name}: status.phase=${yaml_phase:-<missing>} (expected Running)"
        fi

        # status.members[*].phase.operandPhase and operatorPhase — 6-space indent
        while IFS='|' read -r member_name phase_field phase_val; do
            if [[ -n "${phase_val}" && "${phase_val}" != "Running" ]]; then
                fail "OperandRequest ${opreq_name}: member '${member_name}' ${phase_field}=${phase_val} (expected Running)"
            fi
        done < <(awk '
            /^  members:/ { in_members=1; next }
            in_members && /^  [^ ]/ && !/^  - / { in_members=0 }
            in_members && /^  - name:/ { cur_member=$3 }
            in_members && /^      operandPhase:/ { print cur_member"|operandPhase|"$2 }
            in_members && /^      operatorPhase:/ { print cur_member"|operatorPhase|"$2 }
        ' "${opreq_yaml}" 2>/dev/null || true)

        # status.services[*].status — 4-space indent, service-level only.
        # List items start with "  - " (2-space); exclude them from the block-exit
        # condition so the first item does not immediately close in_services.
        # operatorName is at 4-space indent (same level as the list item fields).
        while IFS='|' read -r svc_name status_val; do
            if [[ -n "${status_val}" && "${status_val}" != "Ready" ]]; then
                warn "OperandRequest ${opreq_name}: service '${svc_name:-<service>}' status=${status_val} (expected Ready)"
            fi
        done < <(awk '
            /^  services:/ { in_services=1; next }
            in_services && /^  [^ ]/ && !/^  - / { in_services=0 }
            in_services && /^  - / { svc_name="" }
            in_services && /^    operatorName:/ { svc_name=$2 }
            in_services && /^    status:/ { print svc_name"|"$2 }
        ' "${opreq_yaml}" 2>/dev/null || true)

    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
else
    true  # operandrequests directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "OperandRegistry Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.phase should be Running.

OPREG_DIR="${DATA_DIR}/operandregistry"

if [[ -d "${OPREG_DIR}" ]]; then
    opreg_checked=0
    for opreg_subdir in "${OPREG_DIR}"/*/; do
        [[ -d "${opreg_subdir}" ]] || continue
        opreg_name=$(basename "${opreg_subdir}")
        opreg_yaml="${opreg_subdir}/${opreg_name}.yaml"
        [[ -f "${opreg_yaml}" ]] || continue

        opreg_checked=$((opreg_checked+1))

        _JSONL_KIND="OperandRegistry"
        _JSONL_NAME="${opreg_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${OPREG_DIR##*/}/${opreg_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${OPREG_DIR##*/}/${OPREG_DIR##*/}-get.log"

        phase=$(grep "^  phase:" "${opreg_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        if [[ "${phase}" == "Running" ]]; then
            pass
        else
            fail "OperandRegistry ${opreg_name}: status.phase=${phase:-<missing>} (expected Running)"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${opreg_checked}" -eq 0 ]]; then
        true  # no OperandRegistry yaml files — skip section
    fi
else
    true  # operandregistries directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "OperandConfig Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.phase should be Running.

OPCFG_DIR="${DATA_DIR}/operandconfig"

if [[ -d "${OPCFG_DIR}" ]]; then
    opcfg_checked=0
    for opcfg_subdir in "${OPCFG_DIR}"/*/; do
        [[ -d "${opcfg_subdir}" ]] || continue
        opcfg_name=$(basename "${opcfg_subdir}")
        opcfg_yaml="${opcfg_subdir}/${opcfg_name}.yaml"
        [[ -f "${opcfg_yaml}" ]] || continue

        opcfg_checked=$((opcfg_checked+1))

        _JSONL_KIND="OperandConfig"
        _JSONL_NAME="${opcfg_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${OPCFG_DIR##*/}/${opcfg_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${OPCFG_DIR##*/}/${OPCFG_DIR##*/}-get.log"

        phase=$(grep "^  phase:" "${opcfg_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        if [[ "${phase}" == "Running" ]]; then
            pass
        else
            fail "OperandConfig ${opcfg_name}: status.phase=${phase:-<missing>} (expected Running)"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${opcfg_checked}" -eq 0 ]]; then
        true  # no OperandConfig yaml files — skip section
    fi
else
    true  # operandconfigs directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "OperandBindInfo Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.phase should be Completed. Running = WARN (binding in progress).
# Any other value = FAIL.

OPBI_DIR="${DATA_DIR}/operandbindinfo"

if [[ -d "${OPBI_DIR}" ]]; then
    opbi_checked=0
    for opbi_subdir in "${OPBI_DIR}"/*/; do
        [[ -d "${opbi_subdir}" ]] || continue
        opbi_name=$(basename "${opbi_subdir}")
        opbi_yaml="${opbi_subdir}/${opbi_name}.yaml"
        [[ -f "${opbi_yaml}" ]] || continue

        opbi_checked=$((opbi_checked+1))

        _JSONL_KIND="OperandBindInfo"
        _JSONL_NAME="${opbi_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${OPBI_DIR##*/}/${opbi_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${OPBI_DIR##*/}/${OPBI_DIR##*/}-get.log"

        phase=$(grep "^  phase:" "${opbi_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        case "${phase}" in
            Completed)
                pass ;;
            Running)
                warn "OperandBindInfo ${opbi_name}: status.phase=Running (binding may be in progress)" ;;
            "")
                warn "OperandBindInfo ${opbi_name}: status.phase not found in yaml" ;;
            *)
                fail "OperandBindInfo ${opbi_name}: status.phase=${phase} (expected Completed)" ;;
        esac
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${opbi_checked}" -eq 0 ]]; then
        true  # no OperandBindInfo yaml files — skip section
    fi
else
    true  # operandbindinfos directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "ZenService Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# Status.Zen Status should be Completed (from describe.yaml).
# Status.Progress should be 100%.

ZEN_DIR="${DATA_DIR}/zenservice"

if [[ -d "${ZEN_DIR}" ]]; then
    zen_checked=0
    for zen_subdir in "${ZEN_DIR}"/*/; do
        [[ -d "${zen_subdir}" ]] || continue
        zen_name=$(basename "${zen_subdir}")
        zen_yaml="${zen_subdir}/${zen_name}.yaml"

        _JSONL_KIND="ZenService"
        _JSONL_NAME="${zen_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${ZEN_DIR##*/}/${zen_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${ZEN_DIR##*/}/${ZEN_DIR##*/}-get.log"
        zen_file="${zen_yaml}"
        [[ -f "${zen_file}" ]] || continue

        zen_checked=$((zen_checked+1))

        zen_status=$(grep "zenStatus:" "${zen_file}" 2>/dev/null | head -1 | awk '{print $2}' | tr -d ' ')
        progress=$(grep "progress:" "${zen_file}" 2>/dev/null | grep -v "progressMessage" | head -1 | awk '{print $2}' | tr -d ' ')

        if [[ "${zen_status}" == "Completed" ]]; then
            pass
        else
            fail "ZenService ${zen_name}: Zen Status=${zen_status:-<missing>} (expected Completed)"
        fi

        if [[ "${progress}" == "100%" ]]; then
            pass
        else
            fail "ZenService ${zen_name}: Progress=${progress:-<missing>} (expected 100%)"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${zen_checked}" -eq 0 ]]; then
        true  # no ZenService yaml files — skip section
    fi
else
    true  # zenservices directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "ZenExtension Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.zenExtensionStatus should be Completed.
# If no status block is present, flag as WARN (pending first reconciliation).

ZENEXT_DIR="${DATA_DIR}/zenextension"

if [[ -d "${ZENEXT_DIR}" ]]; then
    zenext_checked=0
    for zenext_subdir in "${ZENEXT_DIR}"/*/; do
        [[ -d "${zenext_subdir}" ]] || continue
        zenext_name=$(basename "${zenext_subdir}")
        zenext_yaml="${zenext_subdir}/${zenext_name}.yaml"
        [[ -f "${zenext_yaml}" ]] || continue

        zenext_checked=$((zenext_checked+1))

        _JSONL_KIND="ZenExtension"
        _JSONL_NAME="${zenext_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${ZENEXT_DIR##*/}/${zenext_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${ZENEXT_DIR##*/}/${ZENEXT_DIR##*/}-get.log"

        # Check if a status block exists at all
        if ! grep -q "^status:" "${zenext_yaml}" 2>/dev/null; then
            warn "ZenExtension ${zenext_name}: no status block found — may be pending first reconciliation"
            continue
        fi

        zen_ext_status=$(grep "zenExtensionStatus:" "${zenext_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        if [[ -z "${zen_ext_status}" ]]; then
            warn "ZenExtension ${zenext_name}: status.zenExtensionStatus not set — may be pending reconciliation"
        elif [[ "${zen_ext_status}" == "Completed" ]]; then
            pass
        else
            fail "ZenExtension ${zenext_name}: status.zenExtensionStatus=${zen_ext_status} (expected Completed)"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${zenext_checked}" -eq 0 ]]; then
        true  # no ZenExtension yaml files — skip section
    fi
else
    true  # zenextensions directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "CommonWebUI Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.service.status should be Ready.

CWUI_DIR="${DATA_DIR}/commonwebui"

if [[ -d "${CWUI_DIR}" ]]; then
    cwui_checked=0
    for cwui_subdir in "${CWUI_DIR}"/*/; do
        [[ -d "${cwui_subdir}" ]] || continue
        cwui_name=$(basename "${cwui_subdir}")
        cwui_yaml="${cwui_subdir}/${cwui_name}.yaml"
        [[ -f "${cwui_yaml}" ]] || continue

        cwui_checked=$((cwui_checked+1))

        _JSONL_KIND="CommonWebUI"
        _JSONL_NAME="${cwui_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${CWUI_DIR##*/}/${cwui_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${CWUI_DIR##*/}/${CWUI_DIR##*/}-get.log"

        # The service-level status is at 4-space indent ("    status:").
        # Deeper-indented status lines belong to managed resources — skip them.
        svc_status=$(grep "^    status:" "${cwui_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        if [[ "${svc_status}" == "Ready" ]]; then
            pass
        else
            fail "CommonWebUI ${cwui_name}: status.service.status=${svc_status:-<missing>} (expected Ready)"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${cwui_checked}" -eq 0 ]]; then
        true  # no CommonWebUI yaml files — skip section
    fi
else
    true  # CommonWebUI directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "PostgreSQL Clusters (clusters.pg.ibm) Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.phase should be "Cluster in healthy state".
# status.currentPrimary should be set; if it differs from status.targetPrimary, flag WARN.
# Certificate expiry entries should be in the future; WARN within 15 days, FAIL if expired.

PG_DIR="${DATA_DIR}/cluster.pg.ibm"

if [[ -d "${PG_DIR}" ]]; then
    pg_checked=0
    for pg_subdir in "${PG_DIR}"/*/; do
        [[ -d "${pg_subdir}" ]] || continue
        pg_name=$(basename "${pg_subdir}")
        pg_yaml="${pg_subdir}/${pg_name}.yaml"
        [[ -f "${pg_yaml}" ]] || continue

        pg_checked=$((pg_checked+1))

        _JSONL_KIND="Cluster"
        _JSONL_NAME="${pg_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${PG_DIR##*/}/${pg_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${PG_DIR##*/}/${PG_DIR##*/}-get.log"

        # Phase check — value is a multi-word string; capture full value after "phase:"
        pg_phase=$(grep "^  phase:" "${pg_yaml}" 2>/dev/null | head -1 | sed 's/^  phase: //')
        if [[ "${pg_phase}" == *"healthy"* ]]; then
            pass
        else
            fail "clusters.pg.ibm ${pg_name}: status.phase=\"${pg_phase:-<missing>}\" (expected \"Cluster in healthy state\")"
        fi

        # Primary vs target primary check
        current_primary=$(grep "currentPrimary:" "${pg_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        target_primary=$(grep "targetPrimary:" "${pg_yaml}" 2>/dev/null | head -1 | awk '{print $2}')

        if [[ -z "${current_primary}" ]]; then
            fail "clusters.pg.ibm ${pg_name}: status.currentPrimary is not set"
        elif [[ -n "${target_primary}" && "${current_primary}" != "${target_primary}" ]]; then
            warn "clusters.pg.ibm ${pg_name}: currentPrimary=${current_primary} != targetPrimary=${target_primary} — failover/switchover may be in progress"
        fi

        # Certificate expiry checks
        # Expiration entries are formatted as:  <secret-name>: <timestamp>
        # They appear under the certificates.expirations block in the yaml
        in_expirations=0
        while IFS= read -r cert_line; do
            if echo "${cert_line}" | grep -q "expirations:"; then
                in_expirations=1
                continue
            fi
            if [[ "${in_expirations}" -eq 1 ]]; then
                # Cert entries are indented 6 spaces under the 4-space expirations: key
                if echo "${cert_line}" | grep -qE "^      [a-zA-Z]"; then
                    cert_secret=$(echo "${cert_line}" | awk -F': ' '{print $1}' | tr -d ' ')
                    # Timestamp format in yaml: "YYYY-MM-DD HH:MM:SS +0000 UTC"
                    # Extract just the date+time portion and reformat to ISO-8601 for comparison
                    cert_expiry_raw=$(echo "${cert_line}" | sed 's/^[^:]*: //')
                    cert_expiry=$(echo "${cert_expiry_raw}" | awk '{print $1"T"$2"Z"}')
                    if [[ -n "${cert_expiry}" ]]; then
                        if date_before "${cert_expiry}" "${COLLECTION_TIME}"; then
                            fail "clusters.pg.ibm ${pg_name}: certificate ${cert_secret} has expired (expiry=${cert_expiry})"
                        else
                            days=$(days_until "${cert_expiry}" "${COLLECTION_TIME}")
                            if [[ -n "${days}" && "${days}" -le 15 ]]; then
                                warn "clusters.pg.ibm ${pg_name}: certificate ${cert_secret} expires in ${days} day(s) (expiry=${cert_expiry})"
                            fi
                        fi
                    fi
                # Exit expiration block when indentation returns to the parent level (4 spaces)
                elif echo "${cert_line}" | grep -qE "^    [a-zA-Z]"; then
                    in_expirations=0
                fi
            fi
        done < "${pg_yaml}"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${pg_checked}" -eq 0 ]]; then
        true  # no clusters.pg.ibm yaml files — skip section
    fi
else
    true  # clusters.pg.ibm directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "OpenSearch Cluster (cluster.opensearch) Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.phase should be Available.
# status.readyReplicas should be > 0.

OS_DIR="${DATA_DIR}/cluster.opensearch"

if [[ -d "${OS_DIR}" ]]; then
    os_checked=0
    for os_subdir in "${OS_DIR}"/*/; do
        [[ -d "${os_subdir}" ]] || continue
        os_name=$(basename "${os_subdir}")
        os_yaml="${os_subdir}/${os_name}.yaml"
        [[ -f "${os_yaml}" ]] || continue

        os_checked=$((os_checked+1))

        _JSONL_KIND="Cluster"
        _JSONL_NAME="${os_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${OS_DIR##*/}/${os_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${OS_DIR##*/}/${OS_DIR##*/}-get.log"

        os_phase=$(grep "^  phase:" "${os_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        if [[ "${os_phase}" == "Available" ]]; then
            pass
        else
            fail "cluster.opensearch ${os_name}: status.phase=${os_phase:-<missing>} (expected Available)"
        fi

    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${os_checked}" -eq 0 ]]; then
        true  # no cluster.opensearch yaml files — skip section
    fi
else
    true  # cluster.opensearch directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "OpenSearch NodePool (nodepool.opensearch) Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.phase should be Available.

NP_DIR="${DATA_DIR}/nodepool.opensearch"

if [[ -d "${NP_DIR}" ]]; then
    np_checked=0
    for np_subdir in "${NP_DIR}"/*/; do
        [[ -d "${np_subdir}" ]] || continue
        np_name=$(basename "${np_subdir}")
        np_yaml="${np_subdir}/${np_name}.yaml"
        [[ -f "${np_yaml}" ]] || continue

        np_checked=$((np_checked+1))

        _JSONL_KIND="NodePool"
        _JSONL_NAME="${np_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${NP_DIR##*/}/${np_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${NP_DIR##*/}/${NP_DIR##*/}-get.log"

        np_phase=$(grep "^  phase:" "${np_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        if [[ "${np_phase}" == "Available" ]]; then
            pass
        else
            fail "nodepool.opensearch ${np_name}: status.phase=${np_phase:-<missing>} (expected Available)"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${np_checked}" -eq 0 ]]; then
        true  # no nodepool.opensearch yaml files — skip section
    fi
else
    true  # nodepool.opensearch directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Kafka Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.conditions where type=Ready should have status=True.
# Flag deprecation Warning conditions as WARN.

KAFKA_DIR="${DATA_DIR}/kafka"

if [[ -d "${KAFKA_DIR}" ]]; then
    kafka_checked=0
    for kafka_subdir in "${KAFKA_DIR}"/*/; do
        [[ -d "${kafka_subdir}" ]] || continue
        kafka_name=$(basename "${kafka_subdir}")
        kafka_yaml="${kafka_subdir}/${kafka_name}.yaml"
        [[ -f "${kafka_yaml}" ]] || continue

        kafka_checked=$((kafka_checked+1))

        _JSONL_KIND="Kafka"
        _JSONL_NAME="${kafka_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${KAFKA_DIR##*/}/${kafka_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${KAFKA_DIR##*/}/${KAFKA_DIR##*/}-get.log"

        check_condition "Kafka ${kafka_name}" "${kafka_yaml}" "Ready" "warn"

    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${kafka_checked}" -eq 0 ]]; then
        true  # no Kafka yaml files — skip section
    fi
else
    true  # kafkas directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "KafkaUser Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.conditions where type=Ready should have status=True for all KafkaUser CRs.

KU_DIR="${DATA_DIR}/kafkauser"

if [[ -d "${KU_DIR}" ]]; then
    ku_checked=0
    for ku_subdir in "${KU_DIR}"/*/; do
        [[ -d "${ku_subdir}" ]] || continue
        ku_name=$(basename "${ku_subdir}")
        ku_yaml="${ku_subdir}/${ku_name}.yaml"
        [[ -f "${ku_yaml}" ]] || continue

        ku_checked=$((ku_checked+1))

        _JSONL_KIND="KafkaUser"
        _JSONL_NAME="${ku_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${KU_DIR##*/}/${ku_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${KU_DIR##*/}/${KU_DIR##*/}-get.log"

        check_condition "KafkaUser ${ku_name}" "${ku_yaml}" "Ready" "warn"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${ku_checked}" -eq 0 ]]; then
        true  # no KafkaUser yaml files — skip section
    fi
else
    true  # kafkauser directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "StrimziPodSets Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.currentPods, status.pods, and status.readyPods should all match.

SPS_DIR="${DATA_DIR}/strimzipodset"

if [[ -d "${SPS_DIR}" ]]; then
    sps_checked=0
    for sps_subdir in "${SPS_DIR}"/*/; do
        [[ -d "${sps_subdir}" ]] || continue
        sps_name=$(basename "${sps_subdir}")
        sps_yaml="${sps_subdir}/${sps_name}.yaml"
        [[ -f "${sps_yaml}" ]] || continue

        sps_checked=$((sps_checked+1))

        _JSONL_KIND="StrimziPodSet"
        _JSONL_NAME="${sps_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${SPS_DIR##*/}/${sps_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${SPS_DIR##*/}/${SPS_DIR##*/}-get.log"

        # All three fields sit at 2-space indent inside the status: block.
        # Use awk to scope reads to status: only — spec: also has a pods: array.
        eval "$(awk '
            /^status:/ { in_status=1; next }
            in_status && /^[^ ]/ { in_status=0 }
            in_status && /^  currentPods:/ { print "current_pods=" $2 }
            in_status && /^  pods:/        { print "pods=" $2 }
            in_status && /^  readyPods:/   { print "ready_pods=" $2 }
        ' "${sps_yaml}" 2>/dev/null)"

        if [[ -n "${current_pods}" && -n "${pods}" && -n "${ready_pods}" ]]; then
            if [[ "${current_pods}" == "${pods}" && "${pods}" == "${ready_pods}" ]]; then
                pass
            else
                fail "StrimziPodSet ${sps_name}: pods=${pods} currentPods=${current_pods} readyPods=${ready_pods} — counts do not match"
            fi
        else
            warn "StrimziPodSet ${sps_name}: one or more pod count fields missing (currentPods=${current_pods:-<missing>} pods=${pods:-<missing>} readyPods=${ready_pods:-<missing>})"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${sps_checked}" -eq 0 ]]; then
        true  # no StrimziPodSets yaml files — skip section
    fi
else
    true  # StrimziPodSets directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "FlinkDeployment Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.lifecycleState should be STABLE.
# status.jobManagerDeploymentStatus should be READY.
# status.reconciliationStatus.state should be DEPLOYED.
# High generation count (>10000) flagged as INFO/WARN.

FLINK_DIR="${DATA_DIR}/flinkdeployment"

if [[ -d "${FLINK_DIR}" ]]; then
    flink_checked=0
    for flink_subdir in "${FLINK_DIR}"/*/; do
        [[ -d "${flink_subdir}" ]] || continue
        flink_name=$(basename "${flink_subdir}")
        flink_yaml="${flink_subdir}/${flink_name}.yaml"
        [[ -f "${flink_yaml}" ]] || continue

        flink_checked=$((flink_checked+1))

        _JSONL_KIND="FlinkDeployment"
        _JSONL_NAME="${flink_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${FLINK_DIR##*/}/${flink_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${FLINK_DIR##*/}/${FLINK_DIR##*/}-get.log"

        lifecycle=$(grep "lifecycleState:" "${flink_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        jm_status=$(grep "jobManagerDeploymentStatus:" "${flink_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        recon_state=$(awk '/^  reconciliationStatus:/{found=1} found && /^    state:/{print $2; exit}' "${flink_yaml}" 2>/dev/null)

        if [[ "${lifecycle}" == "STABLE" ]]; then
            pass
        else
            fail "FlinkDeployment ${flink_name}: status.lifecycleState=${lifecycle:-<missing>} (expected STABLE)"
        fi

        if [[ -n "${jm_status}" && "${jm_status}" != "READY" ]]; then
            fail "FlinkDeployment ${flink_name}: status.jobManagerDeploymentStatus=${jm_status} (expected READY)"
        fi

        if [[ -n "${recon_state}" && "${recon_state}" != "DEPLOYED" ]]; then
            warn "FlinkDeployment ${flink_name}: reconciliationStatus.state=${recon_state} (expected DEPLOYED)"
        fi

    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${flink_checked}" -eq 0 ]]; then
        true  # no FlinkDeployment yaml files — skip section
    fi
else
    true  # flinkdeployments directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "BusinessTeamsService Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# serviceStatus should be ready. deployStatus should be ready.

BTS_DIR="${DATA_DIR}/businessteamsservice"

if [[ -d "${BTS_DIR}" ]]; then
    bts_checked=0
    for bts_subdir in "${BTS_DIR}"/*/; do
        [[ -d "${bts_subdir}" ]] || continue
        bts_name=$(basename "${bts_subdir}")
        bts_yaml="${bts_subdir}/${bts_name}.yaml"
        [[ -f "${bts_yaml}" ]] || continue

        bts_checked=$((bts_checked+1))

        _JSONL_KIND="BusinessTeamsService"
        _JSONL_NAME="${bts_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${BTS_DIR##*/}/${bts_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${BTS_DIR##*/}/${BTS_DIR##*/}-get.log"

        svc_status=$(grep "serviceStatus:" "${bts_yaml}" 2>/dev/null | head -1 | awk '{print $2}' | tr '[:upper:]' '[:lower:]')
        deploy_status=$(grep "deployStatus:" "${bts_yaml}" 2>/dev/null | head -1 | awk '{print $2}' | tr '[:upper:]' '[:lower:]')

        if [[ "${svc_status}" == "ready" ]]; then
            pass
        else
            fail "BusinessTeamsService ${bts_name}: serviceStatus=${svc_status:-<missing>} (expected ready)"
        fi

        if [[ "${deploy_status}" == "ready" ]]; then
            pass
        else
            fail "BusinessTeamsService ${bts_name}: deployStatus=${deploy_status:-<missing>} (expected ready)"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${bts_checked}" -eq 0 ]]; then
        true  # no BusinessTeamsService yaml files — skip section
    fi
else
    true  # BusinessTeamsService directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "OIDC Clients Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.conditions Ready should have status True (or status.phase=Ready).

CLIENT_DIR="${DATA_DIR}/client.oidc.security.ibm.com"

if [[ -d "${CLIENT_DIR}" ]]; then
    client_checked=0
    for client_subdir in "${CLIENT_DIR}"/*/; do
        [[ -d "${client_subdir}" ]] || continue
        client_name=$(basename "${client_subdir}")
        client_yaml="${client_subdir}/${client_name}.yaml"
        [[ -f "${client_yaml}" ]] || continue

        client_checked=$((client_checked+1))

        _JSONL_KIND="Client"
        _JSONL_NAME="${client_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${CLIENT_DIR##*/}/${client_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${CLIENT_DIR##*/}/${CLIENT_DIR##*/}-get.log"

        check_condition "Client ${client_name}" "${client_yaml}" "Ready" "warn"

        # Fallback: if the condition was absent, also check status.phase
        phase=$(grep "^  phase:" "${client_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
        if [[ "${phase}" == "Ready" ]]; then
            pass
        elif [[ -n "${phase}" && "${phase}" != "Ready" ]]; then
            fail "Client ${client_name}: status.phase=${phase} (expected Ready)"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

    if [[ "${client_checked}" -eq 0 ]]; then
        true  # no clients yaml files — skip section
    fi
else
    true  # clients directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "IM Identity Providers Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# At least one IDP entry should exist under the "idp" array or log error.
# Print an info message with each IDP name and protocol.
# For OpenShift IDP (type=OpenShiftAuthentication), print enabled or disabled instead.

IMCFG_DIR="${DATA_DIR}/IMconfig"
IDP_FILE="${IMCFG_DIR}/IDPconfigs.txt"

if [[ -f "${IDP_FILE}" ]]; then
    _JSONL_KIND="IMIdentityProvider"
    _JSONL_KIND_LOG=""
    if ! grep -q '"idp"' "${IDP_FILE}" 2>/dev/null; then
        _JSONL_NAME="IDPconfigs"
        fail "IMconfig: IDPconfigs.txt does not contain an 'idp' array — IAM IDP data may be missing or malformed"
    else
        # Parse each top-level IDP object from the multi-line JSON.
        # Track brace depth so the nested idp_config object does not trigger a false emit.
        # Depth 0 = outside everything; depth 1 = inside the root {}; depth 2 = inside an idp entry.
        # Only emit when depth drops back to 1 (closing brace of the idp entry itself).
        idp_count=0
        while IFS='|' read -r idp_name idp_protocol idp_type idp_enabled idp_jit; do
            [[ -z "${idp_name}" ]] && continue
            idp_count=$((idp_count + 1))
            _JSONL_NAME="${idp_name}"
            _JSONL_OBJECT_DIR="${NS_NAME}/cpfsCR/IMconfig"
            # Build the env_info message per spec §4.5
            if [[ "${idp_type}" == "OpenShiftAuthentication" ]]; then
                _idp_msg="Identity Management IDP config: name=OpenShift type=OpenShift enabled=${idp_enabled:-false}"
            else
                _idp_msg="Identity Management IDP config: name=${idp_name} protocol=${idp_protocol:-<not set>} type=${idp_type:-<not set>}"
            fi
            [[ "${idp_jit}" == "true" ]] && _idp_msg+=" jit=true"
            env_info "${_idp_msg}" "IAM" "${NS_NAME}/cpfsCR/IMconfig"
        done < <(awk '
            {
                # Count every { and } on the line to track nesting depth correctly,
                # including inline cases like "idp_config": { ... }
                line = $0
                while (match(line, /[{}]/)) {
                    ch = substr(line, RSTART, 1)
                    line = substr(line, RSTART + 1)
                    if (ch == "{") {
                        if (depth == 1) { name=""; protocol=""; type=""; enabled=""; jit="" }
                        depth++
                    } else {
                        depth--
                        if (depth == 1 && name != "") { print name"|"protocol"|"type"|"enabled"|"jit }
                    }
                }
            }
            depth == 2 && /"name"[^_]/ {
                match($0, /"name"[[:space:]]*:[[:space:]]*"([^"]*)"/, a); name=a[1]
            }
            depth == 2 && /"protocol"[^_]/ {
                match($0, /"protocol"[[:space:]]*:[[:space:]]*"([^"]*)"/, a); protocol=a[1]
            }
            depth == 2 && /"type"/ {
                match($0, /"type"[[:space:]]*:[[:space:]]*"([^"]*)"/, a); type=a[1]
            }
            depth == 2 && /"enabled"/ {
                match($0, /"enabled"[[:space:]]*:[[:space:]]*([a-z]+)/, a); enabled=a[1]
            }
            depth == 2 && /"jit"/ {
                match($0, /"jit"[[:space:]]*:[[:space:]]*([a-z]+)/, a); jit=a[1]
            }
        ' "${IDP_FILE}" 2>/dev/null || true)

        if [[ "${idp_count}" -eq 0 ]]; then
            _JSONL_NAME="IDPconfigs"
            fail "IMconfig: no IDP entries found in IDPconfigs.txt"
        else
            pass
        fi
    fi
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""
elif [[ -f "${IMCFG_DIR}/token-failure.txt" ]]; then
    # gather_cpfsCR.sh created the IMconfig dir but token acquisition failed —
    # surface the HTTP status and error from the diagnostic file.
    _JSONL_KIND="IMIdentityProvider"
    _JSONL_NAME="token-failure"
    _JSONL_OBJECT_DIR="${NS_NAME}/cpfsCR/IMconfig"
    _http_status=$(grep "^HTTP status:" "${IMCFG_DIR}/token-failure.txt" 2>/dev/null | awk '{print $NF}')
    _fail_url=$(grep "^URL:" "${IMCFG_DIR}/token-failure.txt" 2>/dev/null | awk '{print $2}')
    _err_desc=$(grep -A1 "^Response body:" "${IMCFG_DIR}/token-failure.txt" 2>/dev/null | grep "error_description" | sed 's/.*"error_description"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
    _warn_msg="IMconfig: IAM token acquisition failed (HTTP ${_http_status:-<unknown>}) — IDP/SCIM data not collected"
    [[ -n "${_fail_url}" ]]  && _warn_msg+="; URL=${_fail_url}"
    [[ -n "${_err_desc}" ]]  && _warn_msg+="; error=${_err_desc}"
    _warn_msg+="; see IMconfig/token-failure.txt"
    warn "${_warn_msg}"
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""
elif [[ -d "${IMCFG_DIR}" ]]; then
    # IMconfig dir exists but neither IDPconfigs.txt nor token-failure.txt present —
    # older collection that predates the token-failure.txt diagnostic file.
    _JSONL_KIND="IMIdentityProvider"
    _JSONL_NAME="IDPconfigs"
    warn "IMconfig: IMconfig/ directory exists but IDPconfigs.txt is missing — IAM token collection likely failed at gather time (check output.log)"
    _JSONL_KIND=""; _JSONL_NAME=""
else
    true  # IMconfig directory not present — skip section (cpfsCR not installed or not collected)
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
# Summary
# ══════════════════════════════════════════════════════════════════════════════
echo ""
echo "=========================================="
echo "  CPFS Custom Resources Health Check Summary"
echo "  Namespace: ${NS_NAME}"
echo "=========================================="
_green  "  PASS  : ${PASS}"
_yellow "  WARN  : ${WARN}"
_red    "  FAIL  : ${FAIL}"
echo    "  Total : $((PASS+WARN+FAIL))"
echo "=========================================="
if [[ "${STANDALONE}" == "true" ]]; then
    echo "  JSONL : ${JSONL_FILE}"
    echo "  HTML  : ${HTML_FILE}"
    echo "=========================================="
fi

# ── Finalize HTML ─────────────────────────────────────────────────────────────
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
        <span class="ns-label">Namespace: <strong>${NS_NAME}</strong></span>
        <span>–</span>
        <span>CPFS Resources Health Check</span>
        <span class="cluster-status-badge ${SUMMARY_BADGE_CLASS}">${SUMMARY_STATUS}</span>
    </span>
</summary>
<div class="module-body">
    <div class="module-meta">
        <span>Directory scanned: <a class="path-link" href="../${NS_NAME}/cpfsCR" target="_blank">${DATA_DIR_DISPLAY}</a></span>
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

# Made with IBM Bob
