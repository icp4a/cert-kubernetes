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
# healthcheck_NSresources.sh
#
# Health-checks the namespace-scoped data collected by gather_NSresources.sh.
# Operates entirely offline against the files already gathered — no cluster
# connection is required.
#
# Usage:
#   ./healthcheck_NSresources.sh -d <ns-data-dir> [-o <report-dir>] [-h]
#
#   -d|--data   Path to the namespace subdirectory produced by gather_NSresources.sh
#               (e.g. must-gather-20240101120000/cp4ba)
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

Health-check the namespace-scoped data collected by gather_NSresources.sh.

Usage:
  ${SCRIPT_NAME} -d <ns-data-dir> [-o <report-dir>] [-h]

Options:
  -d|--data    Path to the namespace subdirectory from a must-gather collection
               (e.g. must-gather-20240101120000/cp4ba)
  -o|--output  Directory to write the health-check report (default: current dir)
  -h|--help    Show this help message

Example:
  ${SCRIPT_NAME} -d ./must-gather-20240101120000/cp4ba
  ${SCRIPT_NAME} -d ./must-gather-20240101120000/cp4ba -o ./reports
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

# Derive namespace name from the directory name for display
NS_NAME="$(basename "${DATA_DIR%/}")"
DATA_DIR_DISPLAY="./$(basename "$(dirname "${DATA_DIR%/}")")/${NS_NAME}"

# ── module identity ───────────────────────────────────────────────────────────
MODULE_NAME="NSresources"
JSONL_NS=""   # set after NS_NAME is derived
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
    JSONL_FILE="${OUTPUT_DIR}/healthcheck_NSresources_${TIMESTAMP}.jsonl"
    > "${JSONL_FILE}"
    HTML_FILE="${OUTPUT_DIR}/healthcheck_NSresources_${TIMESTAMP}.html"
    STANDALONE=true

    # Standalone: write the full HTML document skeleton and report header
    cat > "${HTML_FILE}" << 'HTMLEOF'
<!DOCTYPE html>
<html lang="en" data-carbon-theme="g100" id="html-root">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Namespace Kubernetes Resources Health Check Report</title>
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
<summary class="report-header-summary"><h1>Namespace Kubernetes Resources Health Check Report</h1></summary>
<div class="report-header-body">
    <div>Namespace: ${NS_NAME}</div>
    <div>Version: ${VERSION}</div>
    <div>Data Directory: ${DATA_DIR_DISPLAY}</div>
    <div>Generated: $(date '+%Y-%m-%d %H:%M:%S')</div>
</div>
</details>
EOF
fi

# Set JSONL_NS now that NS_NAME is available
JSONL_NS="${NS_NAME}"

# ── banner ────────────────────────────────────────────────────────────────────
echo "=========================================="
echo "  Namespace Kubernetes Resources Health Check  v${VERSION}"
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

# Create temporary file for HTML section buffering
> "${HTML_FILE}.tmp"
> "${HTML_FILE}.sec"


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

# check_route_admitted <route_name> <yaml_file>
# Routes use status.ingress[].conditions[] — a different nesting from the standard
# status.conditions[] that check_condition parses.  The Admitted condition lives at:
#   status:
#     ingress:
#     - conditions:       # 2-space indent (ingress array item)
#       - status: "True"  # 4-space indent (conditions array item)
#         type: Admitted  # 6-space indent
check_route_admitted() {
    local route_name="${1}"
    local yaml_file="${2}"

    local admitted_status
    admitted_status=$(awk '
        /^  ingress:/ { in_ingress=1; next }
        in_ingress && /^  [^ ]/ && !/^  - / { in_ingress=0 }
        in_ingress && /^  - conditions:/ { in_conds=1; next }
        in_conds && /^  [^ ]/ && !/^    - / { in_conds=0 }
        in_conds && /^    - / { cur_status=""; cur_type="" }
        in_conds && /^      status:/ { cur_status=$2; gsub(/"/, "", cur_status) }
        in_conds && /^      type:/ {
            cur_type=$2
            if (cur_type == "Admitted") { print cur_status; exit }
        }
    ' "${yaml_file}" 2>/dev/null || true)

    if [[ -z "${admitted_status}" ]]; then
        warn "Route ${route_name}: status.ingress[].conditions[type=Admitted] not found"
        return
    fi

    if [[ "${admitted_status}" == "True" ]]; then
        pass
    else
        fail "Route ${route_name}: status.ingress[].conditions[type=Admitted] status=${admitted_status} (expected True)"
    fi
}


# ══════════════════════════════════════════════════════════════════════════════
section "Pods Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# Checks pods-get.log summary columns, then per-pod describe.yaml for conditions
# and container state reasons.

PODS_LOG="${DATA_DIR}/pod/pod-get.log"
PODS_DIR="${DATA_DIR}/pod"
BAD_STATES="CrashLoopBackOff Error OOMKilled ImagePullBackOff ErrImagePull CreateContainerConfigError CreateContainerError"
_JSONL_KIND="Pod"
_JSONL_KIND_LOG="${NS_NAME}/pod/pod-get.log"

if [[ -f "${PODS_LOG}" ]]; then
    # Iterate over every non-header line
    while IFS= read -r line; do
        [[ "${line}" =~ ^NAME[[:space:]] ]] && continue
        [[ -z "${line}" ]] && continue

        pod_name=$(echo "${line}" | awk '{print $1}')
        _JSONL_NAME="${pod_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/pod/${pod_name}"
        ready=$(echo "${line}"    | awk '{print $2}')
        status=$(echo "${line}"   | awk '{print $3}')
        restarts=$(echo "${line}" | awk '{print $4, $5, $6, $7}' | sed 's/[[:space:]]*$//')

        # Completed / Succeeded pods — just verify status
        if [[ "${status}" == "Completed" || "${status}" == "Succeeded" ]]; then
            pass
            continue
        fi

        # Running pods: READY must equal total containers
        if [[ "${status}" == "Running" ]]; then
            ready_num=$(echo "${ready}" | cut -d'/' -f1)
            total_num=$(echo "${ready}" | cut -d'/' -f2)
            if [[ "${ready_num}" != "${total_num}" ]]; then
                fail "Pod ${pod_name}: not fully ready (${ready})"
            else
                pass
            fi
            # Restart warning: only flag if last restart was within 24 hours.
            # The RESTARTS column is either "0" or "N (XdYh ago)".
            # If the age string contains 'd', the last restart was >= 1 day ago — skip.
            restart_count=$(echo "${restarts}" | grep -oE '^[0-9]+' || true)
            if [[ -n "${restart_count}" && "${restart_count}" -gt 0 ]]; then
                age_str=$(echo "${restarts}" | grep -oE '\([^)]+ago\)' || true)
                if [[ "${age_str}" != *d* ]]; then
                    warn "Pod ${pod_name}: ${restart_count} restart(s), last one within past day"
                fi
            fi
        else
            # Non-running, non-completed pod — check describe for reason
            describe_yaml="${PODS_DIR}/${pod_name}/describe.yaml"

            # Evicted pods: the pod was replaced by the scheduler; the visible
            # status (ContainerStatusUnknown, Error, etc.) is a side effect of
            # eviction, not a real failure. Warn and skip further checks.
            if [[ -f "${describe_yaml}" ]] && grep -q "^Reason:[[:space:]]*Evicted" "${describe_yaml}" 2>/dev/null; then
                warn "Pod ${pod_name}: evicted ($(grep '^Message:' "${describe_yaml}" 2>/dev/null | head -1 | cut -d' ' -f2-))"
                continue
            fi

            reason=""
            if [[ -f "${describe_yaml}" ]]; then
                reason=$(grep -oE 'Reason:[[:space:]]*(CrashLoopBackOff|Error|OOMKilled|ImagePullBackOff|ErrImagePull|CreateContainerConfigError|CreateContainerError)' \
                    "${describe_yaml}" 2>/dev/null | head -1 | awk '{print $2}' || true)
            fi
            if [[ -n "${reason}" ]]; then
                fail "Pod ${pod_name}: status=${status} reason=${reason}"
            else
                fail "Pod ${pod_name}: unexpected status=${status}"
            fi
        fi

    done < "${PODS_LOG}"
else
    true  # pods log not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Deployments Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# Checks deployments-get.log READY/AVAILABLE columns, then per-deployment yaml
# for status conditions.

DEPLOY_LOG="${DATA_DIR}/deployment/deployment-get.log"
DEPLOY_DIR="${DATA_DIR}/deployment"
_JSONL_KIND="Deployment"
_JSONL_KIND_LOG="${NS_NAME}/deployment/deployment-get.log"

if [[ -f "${DEPLOY_LOG}" ]]; then
    while IFS= read -r line; do
        [[ "${line}" =~ ^NAME[[:space:]] ]] && continue
        [[ -z "${line}" ]] && continue

        dep_name=$(echo "${line}"  | awk '{print $1}')
        _JSONL_NAME="${dep_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/deployment/${dep_name}"
        ready=$(echo "${line}"     | awk '{print $2}')  # e.g. 1/1
        available=$(echo "${line}" | awk '{print $4}')  # numeric

        ready_num=$(echo "${ready}" | cut -d'/' -f1)
        desired_num=$(echo "${ready}" | cut -d'/' -f2)

        if [[ "${ready_num}" != "${desired_num}" || "${available}" != "${desired_num}" ]]; then
            fail "Deployment ${dep_name}: ready=${ready} available=${available}/${desired_num}"
        else
            pass
        fi

        # Per-deployment yaml: check status.conditions
        dep_yaml=$(find "${DEPLOY_DIR}/${dep_name}" -name "*.yaml" 2>/dev/null | head -1)
        if [[ -f "${dep_yaml}" ]]; then
            # Available condition must be True; skip if the condition is absent.
            check_condition "Deployment ${dep_name}" "${dep_yaml}" "Available" "skip"
            # ReplicaFailure is a bad condition
            if grep -q "ReplicaFailure" "${dep_yaml}" 2>/dev/null; then
                fail "Deployment ${dep_name}: ReplicaFailure condition present"
            fi
        fi
    done < "${DEPLOY_LOG}"
else
    true  # deployments log not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "StatefulSets Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# Checks statefulsets-get.log READY column and per-statefulset yaml replicas.

STS_LOG="${DATA_DIR}/statefulset/statefulset-get.log"
STS_DIR="${DATA_DIR}/statefulset"
_JSONL_KIND="StatefulSet"
_JSONL_KIND_LOG="${NS_NAME}/statefulset/statefulset-get.log"

if [[ -f "${STS_LOG}" ]]; then
    while IFS= read -r line; do
        [[ "${line}" =~ ^NAME[[:space:]] ]] && continue
        [[ -z "${line}" ]] && continue

        sts_name=$(echo "${line}" | awk '{print $1}')
        ready=$(echo "${line}"    | awk '{print $2}')  # e.g. 1/1
        _JSONL_NAME="${sts_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/statefulset/${sts_name}"

        ready_num=$(echo "${ready}" | cut -d'/' -f1)
        desired_num=$(echo "${ready}" | cut -d'/' -f2)

        if [[ "${ready_num}" != "${desired_num}" ]]; then
            fail "StatefulSet ${sts_name}: ready=${ready} (expected ${desired_num}/${desired_num})"
        else
            pass
        fi

        # Per-sts yaml: readyReplicas vs spec.replicas
        # Target the resource yaml by name to avoid picking up describe.yaml first.
        sts_yaml="${STS_DIR}/${sts_name}/${sts_name}.yaml"
        if [[ -f "${sts_yaml}" ]]; then
            spec_replicas=$(grep "^  replicas:" "${sts_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
            ready_replicas=$(grep "readyReplicas:" "${sts_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
            if [[ -n "${spec_replicas}" && -n "${ready_replicas}" && "${ready_replicas}" != "${spec_replicas}" ]]; then
                fail "StatefulSet ${sts_name}: readyReplicas=${ready_replicas} spec.replicas=${spec_replicas}"
            fi
        fi
    done < "${STS_LOG}"
else
    true  # statefulsets log not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "PersistentVolumeClaims Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# All PVCs must be in Bound status.

PVC_LOG="${DATA_DIR}/persistentvolumeclaim/persistentvolumeclaim-get.log"
_JSONL_KIND="PersistentVolumeClaim"
_JSONL_KIND_LOG="${NS_NAME}/persistentvolumeclaim/persistentvolumeclaim-get.log"

if [[ -f "${PVC_LOG}" ]]; then
    while IFS= read -r line; do
        [[ "${line}" =~ ^NAME[[:space:]] ]] && continue
        [[ -z "${line}" ]] && continue

        pvc_name=$(echo "${line}" | awk '{print $1}')
        pvc_status=$(echo "${line}" | awk '{print $2}')
        _JSONL_NAME="${pvc_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/persistentvolumeclaim/${pvc_name}"

        if [[ "${pvc_status}" != "Bound" ]]; then
            fail "PVC ${pvc_name}: status=${pvc_status} (expected Bound)"
        else
            pass
        fi
    done < "${PVC_LOG}"
else
    true  # PVC log not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Services Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# Services must have a clusterIP assigned. LoadBalancer EXTERNAL-IP must not
# remain <pending>.

SVC_LOG="${DATA_DIR}/service/service-get.log"
_JSONL_KIND="Service"
_JSONL_KIND_LOG="${NS_NAME}/service/service-get.log"

if [[ -f "${SVC_LOG}" ]]; then
    while IFS= read -r line; do
        [[ "${line}" =~ ^NAME[[:space:]] ]] && continue
        [[ -z "${line}" ]] && continue

        svc_name=$(echo "${line}"      | awk '{print $1}')
        svc_type=$(echo "${line}"      | awk '{print $2}')
        cluster_ip=$(echo "${line}"    | awk '{print $3}')
        external_ip=$(echo "${line}"   | awk '{print $4}')
        _JSONL_NAME="${svc_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/service/${svc_name}"

        # Headless services have clusterIP: None — that is by design and should be skipped.
        # A blank CLUSTER-IP field causes awk to return the EXTERNAL-IP column value (<none>)
        # as col 3, which means the service has no IP assigned — that is a warning.
        if [[ "${cluster_ip}" == "None" ]]; then
            pass
            continue
        fi

        if [[ -z "${cluster_ip}" || "${cluster_ip}" == "<none>" ]]; then
            warn "Service ${svc_name}: no clusterIP assigned"
        else
            pass
        fi

        if [[ "${svc_type}" == "LoadBalancer" && "${external_ip}" == "<pending>" ]]; then
            warn "Service ${svc_name}: LoadBalancer EXTERNAL-IP is still <pending>"
        fi
    done < "${SVC_LOG}"
else
    true  # services log not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Routes Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# Each route yaml must have status.ingress[].conditions Admitted=True.

ROUTES_DIR="${DATA_DIR}/route"
_JSONL_KIND="Route"
_JSONL_KIND_LOG="${NS_NAME}/route/route-get.log"

if [[ -d "${ROUTES_DIR}" ]]; then
    route_checked=0
    for route_subdir in "${ROUTES_DIR}"/*/; do
        [[ -d "${route_subdir}" ]] || continue
        route_name=$(basename "${route_subdir}")
        route_yaml="${route_subdir}/${route_name}.yaml"
        [[ -f "${route_yaml}" ]] || continue

        _JSONL_NAME="${route_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/route/${route_name}"
        route_checked=$((route_checked+1))

        # Check Admitted=True in status.ingress[].conditions — routes use a
        # different nesting than the standard status.conditions[] structure.
        check_route_admitted "${route_name}" "${route_yaml}"

        # Check spec.host is populated
        host=$(grep "^  host:" "${route_yaml}" 2>/dev/null | awk '{print $2}')
        if [[ -z "${host}" ]]; then
            warn "Route ${route_name}: spec.host is not set"
        fi
    done

    if [[ "${route_checked}" -eq 0 ]]; then
        true  # no route yaml files — skip section
    fi
else
    true  # routes directory not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "CatalogSources Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# Each catalog source yaml must show lastObservedState: READY and have
# registryService populated.

CATALOG_DIR="${DATA_DIR}/catalogsource"
_JSONL_KIND="CatalogSource"
_JSONL_KIND_LOG="${NS_NAME}/catalogsource/catalogsource-get.log"

if [[ -d "${CATALOG_DIR}" ]]; then
    cat_checked=0
    for cat_subdir in "${CATALOG_DIR}"/*/; do
        [[ -d "${cat_subdir}" ]] || continue
        cat_name=$(basename "${cat_subdir}")
        cat_yaml="${cat_subdir}/${cat_name}.yaml"
        [[ -f "${cat_yaml}" ]] || continue

        cat_checked=$((cat_checked+1))
        _JSONL_NAME="${cat_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/catalogsource/${cat_name}"

        state=$(grep "lastObservedState:" "${cat_yaml}" 2>/dev/null | awk '{print $2}')
        registry_svc=$(grep "serviceName:" "${cat_yaml}" 2>/dev/null | awk '{print $2}' | tr -d '"')

        if [[ "${state}" != "READY" ]]; then
            fail "CatalogSource ${cat_name}: lastObservedState=${state:-<missing>} (expected READY)"
        else
            pass
        fi

        if [[ -z "${registry_svc}" ]]; then
            warn "CatalogSource ${cat_name}: registryService.serviceName is not set"
        fi
    done

    if [[ "${cat_checked}" -eq 0 ]]; then
        true  # no catalogsource yaml files — skip section
    fi
else
    true  # catalogsources directory not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Subscriptions Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# Each subscription yaml must have state=AtLatestKnown, currentCSV==installedCSV,
# all catalog health entries healthy, and no active unhealthy conditions.

SUB_DIR="${DATA_DIR}/subscription"
_JSONL_KIND="Subscription"
_JSONL_KIND_LOG="${NS_NAME}/subscription/subscription-get.log"

if [[ -d "${SUB_DIR}" ]]; then
    sub_checked=0
    for sub_subdir in "${SUB_DIR}"/*/; do
        [[ -d "${sub_subdir}" ]] || continue
        sub_name=$(basename "${sub_subdir}")
        sub_yaml="${sub_subdir}/${sub_name}.yaml"
        [[ -f "${sub_yaml}" ]] || continue

        sub_checked=$((sub_checked+1))
        _JSONL_NAME="${sub_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/subscription/${sub_name}"

        state=$(grep "^  state:" "${sub_yaml}" 2>/dev/null | awk '{print $2}')
        current_csv=$(grep "currentCSV:" "${sub_yaml}" 2>/dev/null | awk '{print $2}')
        installed_csv=$(grep "installedCSV:" "${sub_yaml}" 2>/dev/null | awk '{print $2}')

        if [[ "${state}" != "AtLatestKnown" ]]; then
            fail "Subscription ${sub_name}: state=${state:-<missing>} (expected AtLatestKnown)"
        else
            pass
        fi

        if [[ -n "${current_csv}" && -n "${installed_csv}" && "${current_csv}" != "${installed_csv}" ]]; then
            warn "Subscription ${sub_name}: currentCSV=${current_csv} != installedCSV=${installed_csv} (upgrade in progress?)"
        fi

        # Only check catalog/install-plan health when the subscription is NOT
        # AtLatestKnown — if it is already at latest known these conditions are
        # informational noise and should be ignored.
        if [[ "${state}" != "AtLatestKnown" ]]; then
            # Unhealthy catalog health entries
            if grep -q "healthy: false" "${sub_yaml}" 2>/dev/null; then
                fail "Subscription ${sub_name}: one or more catalogHealth entries are not healthy"
            fi

            # Flag InstallPlanMissing=True
            # status: field appears BEFORE type: in each condition entry, so track
            # the last-seen status value and test it when we reach the type: line.
            if awk '
                /status: "True"/ { last_status="True" }
                /status:/ && !/status: "True"/ { last_status="" }
                /type: InstallPlanMissing/ && last_status=="True" { found=1; exit }
                END { if (found) print "found" }
            ' "${sub_yaml}" 2>/dev/null | grep -q 'found'; then
                warn "Subscription ${sub_name}: InstallPlanMissing=True — referenced InstallPlan not found"
            fi

            # CatalogSourcesUnhealthy=True is a failure (note: =False means healthy)
            if awk '
                /status: "True"/ { last_status="True" }
                /status:/ && !/status: "True"/ { last_status="" }
                /type: CatalogSourcesUnhealthy/ && last_status=="True" { found=1; exit }
                END { if (found) print "found" }
            ' "${sub_yaml}" 2>/dev/null | grep -q 'found'; then
                fail "Subscription ${sub_name}: CatalogSourcesUnhealthy=True"
            fi
        fi
    done

    if [[ "${sub_checked}" -eq 0 ]]; then
        true  # no subscription yaml files — skip section
    fi
else
    true  # subscriptions directory not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "ClusterServiceVersions Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# PHASE column in the summary log must be Succeeded for every CSV.

CSV_LOG="${DATA_DIR}/clusterserviceversion/clusterserviceversion-get.log"
CSV_DIR="${DATA_DIR}/clusterserviceversion"
_JSONL_KIND="ClusterServiceVersion"
_JSONL_KIND_LOG="${NS_NAME}/clusterserviceversion/clusterserviceversion-get.log"

if [[ -f "${CSV_LOG}" ]]; then
    while IFS= read -r line; do
        [[ "${line}" =~ ^NAME[[:space:]] ]] && continue
        [[ -z "${line}" ]] && continue

        csv_name=$(echo "${line}" | awk '{print $1}')
        csv_phase=$(echo "${line}" | awk '{print $NF}')  # PHASE is the last column
        _JSONL_NAME="${csv_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/clusterserviceversion/${csv_name}"

        if [[ "${csv_phase}" != "Succeeded" ]]; then
            fail "CSV ${csv_name}: phase=${csv_phase} (expected Succeeded)"

            # Supplement with reason/message from the per-CSV yaml
            csv_yaml=$(find "${CSV_DIR}/${csv_name}" -name "*.yaml" 2>/dev/null | head -1)
            if [[ -f "${csv_yaml}" ]]; then
                reason=$(grep "^  reason:" "${csv_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
                msg=$(grep "^  message:" "${csv_yaml}" 2>/dev/null | head -1 | cut -d' ' -f3-)
                [[ -n "${reason}" ]] && info "  CSV ${csv_name}: reason=${reason}"
                [[ -n "${msg}" ]]    && info "  CSV ${csv_name}: message=${msg}"
            fi
        else
            pass
        fi
    done < "${CSV_LOG}"
else
    true  # clusterserviceversions log not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "InstallPlans Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# All install plans must be approved. Per-plan yaml phase must be Complete
# when present.

IP_LOG="${DATA_DIR}/installplan/installplan-get.log"
IP_DIR="${DATA_DIR}/installplan"
_JSONL_KIND="InstallPlan"
_JSONL_KIND_LOG="${NS_NAME}/installplan/installplan-get.log"

if [[ -f "${IP_LOG}" ]]; then
    while IFS= read -r line; do
        [[ "${line}" =~ ^NAME[[:space:]] ]] && continue
        [[ -z "${line}" ]] && continue

        ip_name=$(echo "${line}"     | awk '{print $1}')
        ip_approved=$(echo "${line}" | awk '{print $4}')
        _JSONL_NAME="${ip_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/installplan/${ip_name}"

        if [[ "${ip_approved}" != "true" ]]; then
            fail "InstallPlan ${ip_name}: approved=${ip_approved} (expected true)"
        else
            pass
        fi

        # Check per-plan yaml for phase
        # Target the resource yaml by name to avoid picking up describe.yaml first.
        ip_yaml="${IP_DIR}/${ip_name}/${ip_name}.yaml"
        if [[ -f "${ip_yaml}" ]]; then
            ip_phase=$(grep "^  phase:" "${ip_yaml}" 2>/dev/null | head -1 | awk '{print $2}')
            if [[ -n "${ip_phase}" && "${ip_phase}" != "Complete" ]]; then
                fail "InstallPlan ${ip_name}: phase=${ip_phase} (expected Complete)"
            fi
        fi
    done < "${IP_LOG}"
else
    true  # installplans log not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Certificates Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.conditions must include Ready=True and notAfter must be in the future.

CERT_DIR="${DATA_DIR}/certificate"
COLLECTION_TIME=$(date '+%Y-%m-%dT%H:%M:%SZ')

_JSONL_KIND="Certificate"
_JSONL_KIND_LOG="${NS_NAME}/certificate/certificate-get.log"

if [[ -d "${CERT_DIR}" ]]; then
    cert_checked=0
    for cert_subdir in "${CERT_DIR}"/*/; do
        [[ -d "${cert_subdir}" ]] || continue
        cert_name=$(basename "${cert_subdir}")
        cert_yaml="${cert_subdir}/${cert_name}.yaml"
        [[ -f "${cert_yaml}" ]] || continue

        cert_checked=$((cert_checked+1))
        _JSONL_NAME="${cert_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/certificate/${cert_name}"

        check_condition "Certificate ${cert_name}" "${cert_yaml}" "Ready" "warn"

        # notAfter expiry check (compare date strings lexicographically — ISO 8601 is sortable)
        not_after=$(grep "notAfter:" "${cert_yaml}" 2>/dev/null | awk '{print $2}' | tr -d '"')
        if [[ -n "${not_after}" ]]; then
            if [[ "${not_after}" < "${COLLECTION_TIME}" ]]; then
                fail "Certificate ${cert_name}: expired (notAfter=${not_after})"
            fi
        else
            warn "Certificate ${cert_name}: notAfter field not found in yaml"
        fi
    done

    if [[ "${cert_checked}" -eq 0 ]]; then
        true  # no certificate yaml files — skip section
    fi
else
    true  # certificates directory not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Secret Certificates Expiry Check"
# ══════════════════════════════════════════════════════════════════════════════
# Checks every secret/<name>/certificates/openssl-* file (openssl x509 -text output
# written by gather_NSresources.sh). Includes cert-manager managed secrets as well as
# secrets created by operators or users that have no Certificate resource.
# FAIL if "Not After" is in the past; WARN if it expires within 15 days.
# If the secret has a managed-by / watched-by label, it is appended to the message.

SECRET_DIR="${DATA_DIR}/secret"
SECRET_CERT_WARN_DAYS=15
SECRET_COLLECTION_TIME=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

# secret_cert_days_until <iso-target> <iso-ref>
# Whole days from ref to target. Tries GNU date (-d), then BSD date (-j -f); prints "" if neither works.
secret_cert_days_until() {
    local target="${1}" ref="${2}" t_epoch r_epoch
    t_epoch=$(date -d "${target}" '+%s' 2>/dev/null) || true
    r_epoch=$(date -d "${ref}"    '+%s' 2>/dev/null) || true
    [[ -z "${t_epoch}" ]] && { t_epoch=$(date -j -f '%Y-%m-%dT%H:%M:%S' "${target%Z}" '+%s' 2>/dev/null) || true; }
    [[ -z "${r_epoch}" ]] && { r_epoch=$(date -j -f '%Y-%m-%dT%H:%M:%S' "${ref%Z}"    '+%s' 2>/dev/null) || true; }
    if [[ -n "${t_epoch}" && -n "${r_epoch}" ]]; then
        echo $(( (t_epoch - r_epoch) / 86400 ))
    else
        echo ""
    fi
}

# secret_cert_labels <describe.yaml>
# Prints the managed-by / watched-by labels of the secret as "k=v, k=v" (empty if none).
secret_cert_labels() {
    awk '
        /^Labels:/ { inl=1; sub(/^Labels:[ \t]*/, ""); print; next }
        inl && /^[ \t]/ { gsub(/^[ \t]+/, ""); print; next }
        inl { exit }
    ' "${1}" 2>/dev/null \
        | grep -E 'managed-by|watched-by' \
        | awk 'NR>1 { printf ", " } { printf "%s", $0 }' || true
}

_JSONL_KIND="Secret"
_JSONL_KIND_LOG="${NS_NAME}/secret/secret-get.log"

if [[ -d "${SECRET_DIR}" ]]; then
    for secret_subdir in "${SECRET_DIR}"/*/; do
        [[ -d "${secret_subdir}/certificates" ]] || continue
        secret_name=$(basename "${secret_subdir}")
        secret_labels=""
        labels_loaded=0

        for ssl_file in "${secret_subdir}"/certificates/openssl-*; do
            [[ -f "${ssl_file}" ]] || continue
            ssl_key=$(basename "${ssl_file}"); ssl_key="${ssl_key#openssl-}"

            _JSONL_NAME="${secret_name}"
            _JSONL_OBJECT_DIR="${NS_NAME}/secret/${secret_name}"

            if [[ "${labels_loaded}" -eq 0 ]]; then
                labels_loaded=1
                if [[ -f "${secret_subdir}/describe.yaml" ]]; then
                    secret_labels=$(secret_cert_labels "${secret_subdir}/describe.yaml")
                fi
            fi
            label_suffix=""
            [[ -n "${secret_labels}" ]] && label_suffix=" [labels: ${secret_labels}]"

            # One line per certificate in the file (a CA file may hold a chain), tab separated:
            #   <notAfter ISO-8601><TAB><subject>
            # e.g. "Not After : Aug  3 19:06:56 2028 GMT" -> 2028-08-03T19:06:56Z
            certs_info=$(awk '
                function flush() { if (na != "") { print na "\t" subj; na = ""; subj = "" } }
                /Not After :/ {
                    flush()
                    split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", M, " ")
                    mon = 0
                    for (i=1; i<=12; i++) if (M[i] == $4) mon = i
                    if (mon) na = sprintf("%04d-%02d-%02dT%sZ", $7, mon, $5, $6)
                }
                /^ +Subject: / && na != "" { subj = $0; sub(/^ +Subject: /, "", subj); flush() }
                END { flush() }
            ' "${ssl_file}" 2>/dev/null || true)

            if [[ -z "${certs_info}" ]]; then
                warn "Secret ${secret_name} (${ssl_key}): unable to read certificate Not After date${label_suffix}"
                continue
            fi

            cert_total=$(printf '%s\n' "${certs_info}" | grep -c .)
            cert_idx=0
            while IFS=$'\t' read -r not_after cert_subject; do
                cert_idx=$((cert_idx+1))
                cert_desc="${ssl_key}"
                if [[ "${cert_total}" -gt 1 ]]; then
                    cert_desc="${ssl_key} cert ${cert_idx}/${cert_total}${cert_subject:+, ${cert_subject}}"
                fi

                if [[ "${not_after}" < "${SECRET_COLLECTION_TIME}" ]]; then
                    fail "Secret ${secret_name} (${cert_desc}): certificate has expired (notAfter=${not_after})${label_suffix}"
                else
                    secret_days=$(secret_cert_days_until "${not_after}" "${SECRET_COLLECTION_TIME}")
                    if [[ -n "${secret_days}" && "${secret_days}" -le "${SECRET_CERT_WARN_DAYS}" ]]; then
                        warn "Secret ${secret_name} (${cert_desc}): certificate expires in ${secret_days} day(s) (notAfter=${not_after})${label_suffix}"
                    fi
                fi
            done <<< "${certs_info}"
        done
    done
else
    true  # secret directory not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "CertificateRequests Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.conditions must include Approved=True and Ready=True.
# status.certificate must be present. No Denied=True.

CR_DIR="${DATA_DIR}/certificaterequest"

_JSONL_KIND="CertificateRequest"
_JSONL_KIND_LOG="${NS_NAME}/certificaterequest/certificaterequest-get.log"

if [[ -d "${CR_DIR}" ]]; then
    cr_checked=0
    for cr_subdir in "${CR_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        cr_checked=$((cr_checked+1))
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/certificaterequest/${cr_name}"

        check_condition "CertificateRequest ${cr_name}" "${cr_yaml}" "Approved" "warn"
        check_condition "CertificateRequest ${cr_name}" "${cr_yaml}" "Ready"    "warn"

        # Denied=True is a bad condition (inverse check — True means unhealthy)
        denied=$(awk '
            /^  conditions:/ { in_conds=1; next }
            in_conds && /^  [^ ]/ && !/^  - / { in_conds=0 }
            in_conds && /^  - / { cur_status=""; cur_type="" }
            in_conds && /^    status:/ { cur_status=$2; gsub(/"/, "", cur_status) }
            in_conds && /^    type:/ {
                cur_type=$2
                if (cur_type == "Denied") { print cur_status; exit }
            }
        ' "${cr_yaml}" 2>/dev/null || true)
        if [[ "${denied}" == "True" ]]; then
            fail "CertificateRequest ${cr_name}: Denied=True"
        fi

        # Check that status.certificate field is present (non-empty value on the key)
        cert_present=$(grep -c '^  certificate:' "${cr_yaml}" 2>/dev/null; true)
        if [[ "${cert_present}" -eq 0 ]]; then
            warn "CertificateRequest ${cr_name}: status.certificate field is missing"
        fi
    done

    if [[ "${cr_checked}" -eq 0 ]]; then
        true  # no certificaterequest yaml files — skip section
    fi
else
    true  # certificaterequests directory not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Issuers Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.conditions must include Ready=True.

ISSUER_DIR="${DATA_DIR}/issuer"

_JSONL_KIND="Issuer"
_JSONL_KIND_LOG="${NS_NAME}/issuer/issuer-get.log"

if [[ -d "${ISSUER_DIR}" ]]; then
    issuer_checked=0
    for issuer_subdir in "${ISSUER_DIR}"/*/; do
        [[ -d "${issuer_subdir}" ]] || continue
        issuer_name=$(basename "${issuer_subdir}")
        issuer_yaml="${issuer_subdir}/${issuer_name}.yaml"
        [[ -f "${issuer_yaml}" ]] || continue

        issuer_checked=$((issuer_checked+1))
        _JSONL_NAME="${issuer_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/issuer/${issuer_name}"

        check_condition "Issuer ${issuer_name}" "${issuer_yaml}" "Ready" "warn"
    done

    if [[ "${issuer_checked}" -eq 0 ]]; then
        true  # no issuer yaml files — skip section
    fi
else
    true  # issuers directory not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "IBMLicensing Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.state must be ACTIVE.

ILS_YAML="${DATA_DIR}/ibmlicensing/instance/instance.yaml"
_JSONL_KIND="IBMLicensing"
_JSONL_NAME="instance"
_JSONL_OBJECT_DIR="${NS_NAME}/ibmlicensing/instance"
_JSONL_KIND_LOG="${NS_NAME}/ibmlicensing/ibmlicensing-get.log"

if [[ -f "${ILS_YAML}" ]]; then
    ils_state=$(grep "^  state:" "${ILS_YAML}" 2>/dev/null | awk '{print $2}')
    if [[ -z "${ils_state}" ]]; then
        warn "IBMLicensing instance: status.state field is missing"
    elif [[ "${ils_state}" != "ACTIVE" ]]; then
        fail "IBMLicensing instance: status.state=${ils_state} (expected ACTIVE)"
    else
        pass
    fi
else
    true  # IBMLicensing yaml not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "IBMUsageMetering Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.phase must be Ready and status.message must indicate success.

IUM_YAML="${DATA_DIR}/ibmusagemetering/ibmusagemetering/ibmusagemetering.yaml"
_JSONL_KIND="IBMUsageMetering"
_JSONL_NAME="ibmusagemetering"
_JSONL_OBJECT_DIR="${NS_NAME}/ibmusagemetering/ibmusagemetering"
_JSONL_KIND_LOG="${NS_NAME}/ibmusagemetering/ibmusagemetering-get.log"

if [[ -f "${IUM_YAML}" ]]; then
    phase=$(grep "^  phase:" "${IUM_YAML}" 2>/dev/null | awk '{print $2}')
    msg=$(grep "^  message:" "${IUM_YAML}" 2>/dev/null | cut -d' ' -f3-)

    if [[ "${phase}" == "Ready" ]]; then
        pass
    else
        fail "IBMUsageMetering ibmusagemetering: phase=${phase:-<missing>} (expected Ready)${msg:+ — ${msg}}"
    fi
else
    true  # IBMUsageMetering yaml not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Jobs Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# All jobs should be Complete. Running jobs are a warning; Failed jobs are
# an error. For cronjob-spawned jobs (name ends in a numeric suffix), a Failed
# job is downgraded to a warning if a later run of the same base job completed
# successfully.

JOBS_LOG="${DATA_DIR}/job/job-get.log"
_JSONL_KIND="Job"
_JSONL_KIND_LOG="${NS_NAME}/job/job-get.log"

if [[ -f "${JOBS_LOG}" ]]; then
    # Evaluate each job. Failed cronjob runs look up later siblings in JOBS_LOG
    # with awk (no associative arrays, so this stays compatible with bash 3.2 / macOS).
    while IFS= read -r line; do
        [[ "${line}" =~ ^NAME[[:space:]] ]] && continue
        [[ -z "${line}" ]] && continue

        job_name=$(echo "${line}"   | awk '{print $1}')
        job_status=$(echo "${line}" | awk '{print $2}')

        _JSONL_NAME="${job_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/job/${job_name}"
        case "${job_status}" in
            Complete)
                pass ;;
            Running)
                warn "Job ${job_name}: status=Running (job still in progress)" ;;
            Failed)
                # Check whether a later iteration of this cronjob succeeded.
                # Cronjob-spawned jobs share a base name with a trailing numeric
                # suffix (e.g. my-cronjob-29807820). Strip the suffix, then look
                # for any sibling job with a higher numeric suffix and Complete status.
                _superseded=false
                if [[ "${job_name}" =~ ^(.+)-([0-9]+)$ ]]; then
                    _base="${BASH_REMATCH[1]}"
                    _run="${BASH_REMATCH[2]}"
                    # Literal prefix match, digits-only suffix, numeric compare in awk.
                    _later=$(awk -v base="${_base}" -v run="${_run}" '
                        $2 == "Complete" && index($1, base "-") == 1 {
                            suffix = substr($1, length(base) + 2)
                            if (suffix ~ /^[0-9]+$/ && suffix + 0 > run + 0) { print "yes"; exit }
                        }' "${JOBS_LOG}")
                    if [[ "${_later}" == "yes" ]]; then _superseded=true; fi
                fi
                if [[ "${_superseded}" == "true" ]]; then
                    warn "Job ${job_name}: status=Failed (superseded — a later run completed successfully)"
                else
                    fail "Job ${job_name}: status=Failed"
                fi ;;
            *)
                warn "Job ${job_name}: unexpected status=${job_status}" ;;
        esac
    done < "${JOBS_LOG}"
else
    true  # jobs log not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "PodDisruptionBudgets Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# ALLOWED DISRUPTIONS = 0 is a warning; it means no disruptions are currently
# permitted which could block node drains and maintenance.

PDB_LOG="${DATA_DIR}/poddisruptionbudget/poddisruptionbudget-get.log"
_JSONL_KIND="PodDisruptionBudget"
_JSONL_KIND_LOG="${NS_NAME}/poddisruptionbudget/poddisruptionbudget-get.log"

if [[ -f "${PDB_LOG}" ]]; then
    while IFS= read -r line; do
        [[ "${line}" =~ ^NAME[[:space:]] ]] && continue
        [[ -z "${line}" ]] && continue

        pdb_name=$(echo "${line}"         | awk '{print $1}')
        allowed_disruptions=$(echo "${line}" | awk '{print $4}')

        _JSONL_NAME="${pdb_name}"
        _JSONL_OBJECT_DIR="${NS_NAME}/poddisruptionbudget/${pdb_name}"
        # PDBs ending with "-primary" are PostgreSQL cluster primary-instance PDBs
        # (EDB/IBMPG operators); ALLOWED DISRUPTIONS=0 is expected and not actionable.
        if [[ "${pdb_name}" == *-primary ]]; then
            pass
            continue
        fi

        if [[ "${allowed_disruptions}" == "0" ]]; then
            warn "PDB ${pdb_name}: ALLOWED DISRUPTIONS=0 (node drain / maintenance may be blocked)"
        else
            pass
        fi
    done < "${PDB_LOG}"
else
    true  # PDB log not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "ResourceQuota Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# Checks per-resourcequota yaml for used/hard ratios.
# PASS when all resources are below 80% of hard limit.
# WARN when any resource is at or above 80%.
# FAIL when any resource is at 100% (used == hard).

RQ_DIR="${DATA_DIR}/resourcequota"

if [[ -d "${RQ_DIR}" ]]; then
    rq_checked=0
    for rq_subdir in "${RQ_DIR}"/*/; do
        [[ -d "${rq_subdir}" ]] || continue
        rq_name=$(basename "${rq_subdir}")
        rq_yaml="${rq_subdir}/${rq_name}.yaml"
        [[ -f "${rq_yaml}" ]] || continue

        rq_checked=$((rq_checked+1))
        rq_healthy=true

        # Parse hard and used sections from status using awk
        # Build key=value pairs for hard limits then check against used values
        while IFS= read -r kv_line; do
            resource=$(echo "${kv_line}" | awk -F'=' '{print $1}')
            hard_val=$(echo "${kv_line}" | awk -F'=' '{print $2}')

            used_val=$(awk -v res="${resource}" '
                /^  used:/{in_used=1}
                in_used && $1 == res":" {print $2; exit}
            ' "${rq_yaml}" 2>/dev/null || true)

            [[ -z "${used_val}" ]] && continue

            # Only process purely numeric values to avoid CPU/memory unit complexity
            if [[ "${hard_val}" =~ ^[0-9]+$ && "${used_val}" =~ ^[0-9]+$ && "${hard_val}" -gt 0 ]]; then
                if [[ "${used_val}" -ge "${hard_val}" ]]; then
                    fail "ResourceQuota ${rq_name}: ${resource} exhausted (used=${used_val} hard=${hard_val})"
                    rq_healthy=false
                elif awk "BEGIN{exit (${used_val}/${hard_val} < 0.80)}"; then
                    warn "ResourceQuota ${rq_name}: ${resource} at or above 80% (used=${used_val} hard=${hard_val})"
                    rq_healthy=false
                fi
            fi
        done < <(awk '
            /^  hard:/{in_hard=1; next}
            /^  [a-z]/ && in_hard {in_hard=0}
            in_hard && /^    / {
                gsub(/:/, "", $1)
                print $1 "=" $2
            }
        ' "${rq_yaml}" 2>/dev/null)

        if [[ "${rq_healthy}" == "true" ]]; then
            pass
        fi
    done

    if [[ "${rq_checked}" -eq 0 ]]; then
        true  # no resourcequota yaml files — skip section
    fi
else
    true  # resourcequotas directory not present — skip section
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Namespace Events Scan"
# ══════════════════════════════════════════════════════════════════════════════
# Scan events.log for Warning events and known failure patterns.

EVENTS_LOG="${DATA_DIR}/events.log"
_JSONL_KIND="Event"
_JSONL_NAME="events.log"
_JSONL_KIND_LOG="${NS_NAME}/events.log"

WARN_PATTERNS="Warning|BackOff|FailedMount|FailedScheduling|OOMKilled|Unhealthy|ErrImagePull|CertificateIssue|FailedCreate"

if [[ -f "${EVENTS_LOG}" ]]; then
    warning_events=$(grep -E "${WARN_PATTERNS}" "${EVENTS_LOG}" 2>/dev/null | grep -v "^LAST" | grep -v "FailedToRetrieveImagePullSecret" | wc -l | tr -d ' ')
    if [[ "${warning_events}" -gt 0 ]]; then
        _JSONL_OBJECT_DIR="${NS_NAME}/events.log"
        warn "Namespace events: ${warning_events} warning event(s) found in events.log"
        _JSONL_OBJECT_DIR=""
        # Show up to 10 representative warning events
        grep -E "${WARN_PATTERNS}" "${EVENTS_LOG}" 2>/dev/null | grep -v "^LAST" | grep -v "FailedToRetrieveImagePullSecret" | head -10 | while IFS= read -r ev; do
            info "  EVENT: ${ev}"
        done
    else
        pass
    fi
else
    true  # events log not present — skip section
fi
_JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""

section_end

# ══════════════════════════════════════════════════════════════════════════════
# Summary
# ══════════════════════════════════════════════════════════════════════════════
echo ""
echo "=========================================="
echo "  Namespace Kubernetes Resources Health Check Summary"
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

cat >> "${HTML_FILE}" << EOF
<details class="module-detail status-$(echo "${SUMMARY_STATUS}" | tr '[:upper:]' '[:lower:]')"${SUMMARY_OPEN_ATTR}>
<summary class="module-summary">
    <span class="module-summary-chevron"></span>
    <span class="module-summary-title">
        <span class="ns-label">Namespace: <strong>${NS_NAME}</strong></span>
        <span>–</span>
        <span>Kubernetes Resources Health Check</span>
        <span class="cluster-status-badge ${SUMMARY_BADGE_CLASS}">${SUMMARY_STATUS}</span>
    </span>
</summary>
<div class="module-body">
    <div class="module-meta">
        <span>Directory scanned: <a class="path-link" href="../${NS_NAME}" target="_blank">${DATA_DIR_DISPLAY}</a></span>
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
