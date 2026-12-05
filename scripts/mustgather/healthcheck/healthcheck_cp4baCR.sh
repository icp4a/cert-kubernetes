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
# healthcheck_cp4baCR.sh
#
# Health-checks the CP4BA custom-resource data collected by gather_cp4baCR.sh.
# Operates entirely offline against the files already gathered — no cluster
# connection is required.
#
# Usage:
#   ./healthcheck_cp4baCR.sh -d <cp4baCR-data-dir> [-o <report-dir>] [-h]
#
#   -d|--data   Path to the cp4baCR subdirectory produced by gather_cp4baCR.sh
#               (e.g. must-gather-20240101120000/cp4ba/cp4baCR)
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

Health-check the CP4BA custom-resource data collected by gather_cp4baCR.sh.

Usage:
  ${SCRIPT_NAME} -d <cp4baCR-data-dir> [-o <report-dir>] [-h]

Options:
  -d|--data    Path to the cp4baCR subdirectory from a must-gather collection
               (e.g. must-gather-20240101120000/cp4ba/cp4baCR)
  -o|--output  Directory to write the health-check report (default: current dir)
  -h|--help    Show this help message

Example:
  ${SCRIPT_NAME} -d ./must-gather-20240101120000/cp4ba/cp4baCR
  ${SCRIPT_NAME} -d ./must-gather-20240101120000/cp4ba/cp4baCR -o ./reports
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

# Derive namespace name from the grandparent directory (cp4baCR lives under <ns>/cp4baCR)
NS_NAME="$(basename "$(dirname "${DATA_DIR%/}")")"
DATA_DIR_DISPLAY="./$(basename "$(dirname "$(dirname "${DATA_DIR%/}")")")/${NS_NAME}/cp4baCR"
# Root-relative prefix for JSONL paths: <namespace>/cp4baCR/<resource>
JSONL_DIR_PREFIX="${NS_NAME}/cp4baCR/"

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
    JSONL_FILE="${OUTPUT_DIR}/healthcheck_cp4baCR_${TIMESTAMP}.jsonl"
    > "${JSONL_FILE}"
    HTML_FILE="${OUTPUT_DIR}/healthcheck_cp4baCR_${TIMESTAMP}.html"
    STANDALONE=true

    # Standalone: write the full HTML document skeleton and report header
    cat > "${HTML_FILE}" << 'HTMLEOF'
<!DOCTYPE html>
<html lang="en" data-carbon-theme="g100" id="html-root">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>CP4BA Custom Resources Health Check Report</title>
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
<summary class="report-header-summary"><h1>CP4BA Custom Resources Health Check Report</h1></summary>
<div class="report-header-body">
    <div>Namespace: ${NS_NAME}</div>
    <div>Version: ${VERSION}</div>
    <div>Data Directory: ${DATA_DIR_DISPLAY}</div>
    <div>Generated: $(date '+%Y-%m-%d %H:%M:%S')</div>
</div>
</details>
EOF
fi

MODULE_NAME="cp4baCR"
JSONL_NS="${NS_NAME}"

# ── banner ────────────────────────────────────────────────────────────────────
echo "=========================================="
echo "  CP4BA Custom Resources Health Check  v${VERSION}"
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

# ── 4.6 CP4BA Version ────────────────────────────────────────────────────────
# Source: CSV list; look for ibm-cp4a-operator, convert x.y.z → x.0.y IFix00z
_cp4ba_csv_log="${DATA_DIR}/../clusterserviceversions/clusterserviceversion-get.log"
[[ ! -f "${_cp4ba_csv_log}" ]] && _cp4ba_csv_log="${DATA_DIR}/../clusterserviceversion/clusterserviceversion-get.log"
[[ ! -f "${_cp4ba_csv_log}" ]] && _cp4ba_csv_log="${DATA_DIR}/../../cluster/olm-data/csv-all-namespaces.log"
if [[ -f "${_cp4ba_csv_log}" ]]; then
    _cp4ba_raw=$(awk '
        /ibm-cp4a-operator/ {
            for (i=1; i<=NF; i++) {
                if ($i ~ /^v?[0-9]+\.[0-9]+\.[0-9]+/) { gsub(/^v/, "", $i); print $i; exit }
            }
        }
    ' "${_cp4ba_csv_log}" 2>/dev/null | head -1 || true)
    if [[ -n "${_cp4ba_raw}" ]]; then
        # Convert x.y.z → x.0.y IFix00z  (e.g. 23.0.2 → 23.0.0 IFix002)
        _cp4ba_x=$(echo "${_cp4ba_raw}" | cut -d. -f1)
        _cp4ba_y=$(echo "${_cp4ba_raw}" | cut -d. -f2)
        _cp4ba_z=$(echo "${_cp4ba_raw}" | cut -d. -f3)
        _cp4ba_ifix=$(printf "IFix%03d" "${_cp4ba_z}")
        env_info "CP4BA version: ${_cp4ba_x}.0.${_cp4ba_y} ${_cp4ba_ifix}" "Product" "${NS_NAME}"
    fi
fi

# ── helpers ───────────────────────────────────────────────────────────────────

# check_component <cr_name> <yaml_file> <component_path> <field> <value>
# Reads status.components.<component>.<field> from the yaml and checks the value.
# Accepts Ready, NotInstalled (and optionally Deployed) as valid values.
# Silently skips if the field is absent. Fails if the value is anything else.
# Usage: check_component "icp4adeploy" "/path/to/cr.yaml" "cpe" "cpeDeployment" "Ready NotInstalled"
check_component() {
    local cr_name="${1}"
    local yaml_file="${2}"
    local component="${3}"
    local field="${4}"
    local valid_values="${5}"   # space-separated list of accepted non-error values

    local val
    val=$(awk -v comp="${component}" -v fld="${field}" '
        /^  components:/ { in_comp=1; next }
        in_comp && /^  [^ ]/ { in_comp=0 }
        in_comp && $0 ~ "^    "comp":" { in_this=1; next }
        in_this && /^    [^ ]/ { in_this=0 }
        in_this && $0 ~ "^      "fld":" { print $2; exit }
    ' "${yaml_file}" 2>/dev/null || true)

    # Field absent — ignore as instructed
    [[ -z "${val}" ]] && return

    # Check against all accepted values
    local v
    for v in ${valid_values}; do
        [[ "${val}" == "${v}" ]] && { pass; return; }
    done

    # Value is present but not in the accepted set
    fail "${cr_name}: status.components.${component}.${field}=${val} (expected one of: ${valid_values})"
}

# check_condition <cr_name> <yaml_file> <type> <missing_action>
# Parses status.conditions[] for the entry with matching type and checks status="True".
# missing_action: "warn" | "skip"
check_condition() {
    local cr_name="${1}"
    local yaml_file="${2}"
    local cond_type="${3}"
    local missing_action="${4:-warn}"

    # Parse conditions block: collect type, status, reason for each entry.
    # Conditions use 4-space indent under status.conditions:
    #   status:
    #     conditions:
    #     - lastTransitionTime: ...
    #       message: ...
    #       reason: SomeReason
    #       status: "True"
    #       type: Ready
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

# check_component_flat <cr_name> <yaml_file> <field>
# Reads status.components.<field> where the value is a scalar directly under
# components (not nested inside a sub-object).  Accepts Ready or NotInstalled.
# Silently skips if the field is absent.  Fails for any other value.
check_component_flat() {
    local cr_name="${1}"
    local yaml_file="${2}"
    local field="${3}"

    local val
    val=$(awk -v fld="${field}" '
        /^  components:/ { in_comp=1; next }
        in_comp && /^  [^ ]/ { in_comp=0 }
        in_comp && $0 ~ "^    "fld":" { print $2; exit }
    ' "${yaml_file}" 2>/dev/null || true)

    [[ -z "${val}" ]] && return

    if [[ "${val}" == "Ready" || "${val}" == "NotInstalled" ]]; then
        pass
    else
        fail "${cr_name}: status.components.${field}=${val} (expected Ready or NotInstalled)"
    fi
}

# ══════════════════════════════════════════════════════════════════════════════
section "ICP4ACluster Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# Component statuses, conditions[Ready], conditions[PrereqReady], ae-* service.

ICP4A_DIR="${DATA_DIR}/icp4acluster"

if [[ -d "${ICP4A_DIR}" ]]; then
    for cr_subdir in "${ICP4A_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="ICP4ACluster"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${ICP4A_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${ICP4A_DIR##*/}/${ICP4A_DIR##*/}-get.log"

        # ── component status checks ───────────────────────────────────────────
        VALID="Ready NotInstalled"

        check_component "${cr_name}" "${cr_yaml}" "Postgres_EDB"   "EDB_Deployment"                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "Postgres_EDB"   "EDB_Service"                       "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "Postgres_EDB"   "EDB_Storage"                       "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "Postgres_IBMPG" "IBMPG_Deployment"                  "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "Postgres_IBMPG" "IBMPG_Service"                     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "Postgres_IBMPG" "IBMPG_Storage"                     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "bai"            "bai_deploy_status"                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "bai"            "insightsEngine"                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "bastudio"       "service"                           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "baml"           "bamlCustomResource"                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"           "cmisDeployment"                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"           "cmisRoute"                         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"           "cmisService"                       "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"           "cmisStorage"                       "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"           "cmisZenIntegration"                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"            "cpeDeployment"                     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"            "cpeJDBCDriver"                     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"            "cpeRoute"                          "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"            "cpeService"                        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"            "cpeStorage"                        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"            "cpeZenIntegration"                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"        "graphqlDeployment"                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"        "graphqlRoute"                      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"        "graphqlService"                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"        "graphqlStorage"                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "navigator"      "navigatorDeployment"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "navigator"      "navigatorService"                  "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "navigator"      "navigatorStorage"                  "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "navigator"      "navigatorZenIntegration"           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "prereq"         "iafStatus"                         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "prereq"         "iamIntegrationStatus"              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "prereq"         "rootCAStatus"                      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "resource-registry" "rrCluster"                      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "resource-registry" "rrService"                      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsCredentialsService"          "adsCredentialsServiceDeployment"        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsCredentialsService"          "adsCredentialsServiceService"           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsGitService"                  "adsGitServiceDeployment"                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsGitService"                  "adsGitServiceService"                   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsLtpaCreation"                "adsLtpaCreationJob"                     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsMongo"                       "adsMongoDeployment"                     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsMongo"                       "adsMongoService"                        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsMongo"                       "adsMongoStorage"                        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsParsingService"              "adsParsingServiceDeployment"            "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsParsingService"              "adsParsingServiceService"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsRestApi"                     "adsRestApiDeployment"                   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsRestApi"                     "adsRestApiService"                      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsRestApi"                     "adsRestApiZenIntegration"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsRrRegistration"              "adsRrRegistrationJob"                   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsRunService"                  "adsRunServiceDeployment"                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsRunService"                  "adsRunServiceService"                   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsRuntimeService"              "adsRuntimeServiceDeployment"            "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsRuntimeService"              "adsRuntimeServiceService"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "adsRuntimeService"              "adsRuntimeServiceZenIntegration"        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "baw"                            "bawDeployment"                          "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "baw"                            "bawService"                             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "baw"                            "bawZenIntegration"                      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ca"                             "caDatabaseVerification"                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ca"                             "caDeployment"                           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ca"                             "caRRRegistration"                       "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ca"                             "caSecrets"                              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ca"                             "caService"                              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ca"                             "caStorageVerification"                  "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ca"                             "caZenRegistration"                      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ccxmo"                          "ccxmoDeployment"                        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ccxmo"                          "ccxmoService"                           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ccxmo"                          "ccxmoStorage"                           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ccxmo"                          "ccxmoZenIntegration"                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerRepoAPI"         "cdraDeployment"                         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerRepoAPI"         "cdraPersistentVolume"                   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerRepoAPI"         "cdraService"                            "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerRepoAPI"         "cdraZenIntegration"                     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerService"         "cdsDeployment"                          "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerService"         "cdsPersistentVolume"                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerService"         "cdsService"                             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerService"         "cdsZenIntegration"                      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentProjectDeploymentService" "cpdsDeployment"                        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentProjectDeploymentService" "cpdsPersistentVolume"                  "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentProjectDeploymentService" "cpdsService"                           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentProjectDeploymentService" "cpdsZenIntegration"                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe_audit"                      "cpeAuditDeployment"                     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe_audit"                      "cpeAuditStorage"                        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"                       "extshareDeployment"                     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"                       "extshareRoute"                          "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"                       "extshareService"                        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"                       "extshareStorage"                        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "gitgatewayService"              "gitsvcDeployment"                       "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "gitgatewayService"              "gitsvcPersistentVolume"                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "gitgatewayService"              "gitsvcService"                          "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ier"                            "ierDeployment"                          "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ier"                            "ierRoute"                               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ier"                            "ierService"                             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ier"                            "ierStorageCheck"                        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "lsreporter"                     "lsreportercontentDeployment"            "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "lsreporter"                     "lsreportercontentService"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "lsreporter"                     "lsreportercontentStorage"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionCenterDeployment"            "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionCenterService"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionCenterZenIntegration"        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionRunnerDeployment"            "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionRunnerService"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionRunnerZenIntegration"        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionServerConsoleDeployment"     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionServerConsoleService"        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionServerConsoleZenIntegration" "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionServerRuntimeDeployment"     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionServerRuntimeService"        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "odm"                            "odmDecisionServerRuntimeZenIntegration" "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                             "tmDeployment"                           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                             "tmRoute"                                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                             "tmService"                              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                             "tmStorage"                              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "viewone"                        "viewoneDeployment"                      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "viewone"                        "viewoneRRIntegration"                   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "viewone"                        "viewoneRoute"                           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "viewone"                        "viewoneService"                         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "viewone"                        "viewoneStorage"                         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "workflow_server_agent"          "deployment"                             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "workflow_server_agent"          "service"                                "${VALID}"

        # ── ae-* component check ─────────────────────────────────────────────
        # Find all components whose name starts with ae- and check their service field.
        # Accept Ready, NotInstalled, or Uninstalled — skip if service field is absent.
        while IFS= read -r ae_comp; do
            ae_svc_val=$(awk -v comp="${ae_comp}" '
                /^  components:/ { in_comp=1; next }
                in_comp && /^  [^ ]/ { in_comp=0 }
                in_comp && $0 ~ "^    "comp":" { in_this=1; next }
                in_this && /^    [^ ]/ { in_this=0 }
                in_this && /^      service:/ { print $2; exit }
            ' "${cr_yaml}" 2>/dev/null || true)

            [[ -z "${ae_svc_val}" ]] && continue

            case "${ae_svc_val}" in
                Ready|NotInstalled|Uninstalled)
                    pass ;;
                *)
                    fail "${cr_name}: status.components.${ae_comp}.service=${ae_svc_val} (expected Ready, NotInstalled, or Uninstalled)" ;;
            esac
        done < <(awk '
            /^  components:/ { in_comp=1; next }
            in_comp && /^  [^ ]/ { in_comp=0 }
            in_comp && /^    ae-[^:]+:/ { gsub(/:$/, "", $1); print $1 }
        ' "${cr_yaml}" 2>/dev/null || true)

        # ── condition checks ──────────────────────────────────────────────────
        # icp4adeploy does not require a Ready condition; warn for other CRs if missing.
        if [[ "${cr_name}" == "icp4adeploy" ]]; then
            check_condition "${cr_name}" "${cr_yaml}" "Ready"       "skip"
        else
            check_condition "${cr_name}" "${cr_yaml}" "Ready"       "warn"
        fi
        # type=PrereqReady must be True if it exists; skip if missing
        check_condition "${cr_name}" "${cr_yaml}" "PrereqReady" "skip"

    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Foundation Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# Component statuses must be Ready or NotInstalled; silent skip if absent.
# conditions[Ready] must be True; warn if missing.
# conditions[PrereqReady] must be True if present; skip if missing.

FOUNDATION_DIR="${DATA_DIR}/foundation"

if [[ -d "${FOUNDATION_DIR}" ]]; then
    for cr_subdir in "${FOUNDATION_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="Foundation"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${FOUNDATION_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${FOUNDATION_DIR##*/}/${FOUNDATION_DIR##*/}-get.log"

        # ── component status checks ───────────────────────────────────────────
        VALID="Ready NotInstalled"

        check_component "${cr_name}" "${cr_yaml}" "Postgres_EDB"      "EDB_Deployment"      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "Postgres_EDB"      "EDB_Service"         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "Postgres_EDB"      "EDB_Storage"         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "Postgres_IBMPG"    "IBMPG_Deployment"    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "Postgres_IBMPG"    "IBMPG_Service"       "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "Postgres_IBMPG"    "IBMPG_Storage"       "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "prereq"            "iafStatus"           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "prereq"            "iamIntegrationStatus" "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "prereq"            "rootCAStatus"        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "resource-registry" "rrCluster"           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "resource-registry" "rrService"           "${VALID}"

        # ── condition checks ──────────────────────────────────────────────────
        # type=Ready must exist and be True; warn if missing
        check_condition "${cr_name}" "${cr_yaml}" "Ready"       "warn"
        # type=PrereqReady must be True if it exists; skip if missing
        check_condition "${cr_name}" "${cr_yaml}" "PrereqReady" "skip"

    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "Content Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[Ready] must be True.
# Component statuses must be Ready or NotInstalled.

CONTENT_DIR="${DATA_DIR}/content"

if [[ -d "${CONTENT_DIR}" ]]; then
    for cr_subdir in "${CONTENT_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="Content"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${CONTENT_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${CONTENT_DIR##*/}/${CONTENT_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "Ready" "warn"

        VALID="Ready NotInstalled"
        check_component "${cr_name}" "${cr_yaml}" "cmis"                            "cmisDeployment"              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"                            "cmisRoute"                   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"                            "cmisService"                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"                            "cmisStorage"                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"                            "cmisZenIntegration"          "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"                             "cpeDeployment"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"                             "cpeJDBCDriver"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"                             "cpeRoute"                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"                             "cpeService"                  "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"                             "cpeStorage"                  "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"                             "cpeZenIntegration"           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"                         "graphqlDeployment"           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"                         "graphqlRoute"                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"                         "graphqlService"              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"                         "graphqlStorage"              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "navigator"                       "navigatorDeployment"         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "navigator"                       "navigatorService"            "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "navigator"                       "navigatorStorage"            "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "navigator"                       "navigatorZenIntegration"     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ccxmo"                           "ccxmoDeployment"             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ccxmo"                           "ccxmoService"                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ccxmo"                           "ccxmoStorage"                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ccxmo"                           "ccxmoZenIntegration"         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe_audit"                       "cpeAuditDeployment"          "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe_audit"                       "cpeAuditStorage"             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"                        "extshareDeployment"          "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"                        "extshareRoute"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"                        "extshareService"             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"                        "extshareStorage"             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "gitgatewayService"               "gitsvcDeployment"            "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "gitgatewayService"               "gitsvcPersistentVolume"      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "gitgatewayService"               "gitsvcService"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ier"                             "ierDeployment"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ier"                             "ierRoute"                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ier"                             "ierService"                  "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ier"                             "ierStorageCheck"             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                              "tmDeployment"                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                              "tmRoute"                     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                              "tmService"                   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                              "tmStorage"                   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "viewone"                         "viewoneDeployment"           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "viewone"                         "viewoneRRIntegration"        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "viewone"                         "viewoneRoute"                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "viewone"                         "viewoneService"              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "viewone"                         "viewoneStorage"              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "lsreporter"                      "lsreportercontentDeployment" "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "lsreporter"                      "lsreportercontentService"    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "lsreporter"                      "lsreportercontentStorage"    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerRepoAPI"          "cdraDeployment"              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerRepoAPI"          "cdraPersistentVolume"        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerRepoAPI"          "cdraService"                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerRepoAPI"          "cdraZenIntegration"          "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerService"          "cdsDeployment"               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerService"          "cdsPersistentVolume"         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerService"          "cdsService"                  "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentDesignerService"          "cdsZenIntegration"           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentProjectDeploymentService" "cpdsDeployment"              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentProjectDeploymentService" "cpdsPersistentVolume"        "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentProjectDeploymentService" "cpdsService"                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "contentProjectDeploymentService" "cpdsZenIntegration"          "${VALID}"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "InsightsEngine Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions: Ready (warn if missing), PrerequisitesReady, InsightsEngineReady,
# CapabilityJobReady (all skip if missing except Ready).

IE_DIR="${DATA_DIR}/insightsengine"

if [[ -d "${IE_DIR}" ]]; then
    for cr_subdir in "${IE_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="InsightsEngine"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${IE_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${IE_DIR##*/}/${IE_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "Ready"               "warn"
        check_condition "${cr_name}" "${cr_yaml}" "PrerequisitesReady"  "skip"
        check_condition "${cr_name}" "${cr_yaml}" "InsightsEngineReady" "skip"
        check_condition "${cr_name}" "${cr_yaml}" "CapabilityJobReady"  "skip"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "BusinessAutomationMachineLearning Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[LastDeployment] must be True; warn if missing.

BAML_DIR="${DATA_DIR}/businessautomationmachinelearning"

if [[ -d "${BAML_DIR}" ]]; then
    for cr_subdir in "${BAML_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="BusinessAutomationMachineLearning"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${BAML_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${BAML_DIR##*/}/${BAML_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "LastDeployment" "warn"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "CCXAIServices Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[Running] must be True; warn if missing.

CCXAI_DIR="${DATA_DIR}/ccxaiservice"

if [[ -d "${CCXAI_DIR}" ]]; then
    for cr_subdir in "${CCXAI_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="CCXAIServices"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${CCXAI_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${CCXAI_DIR##*/}/${CCXAI_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "Running" "warn"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "WfPSRuntime Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[IWfPSServerReady] must be True; warn if missing.
# Component statuses must be Ready or NotInstalled.

WFPS_DIR="${DATA_DIR}/wfpsruntime"

if [[ -d "${WFPS_DIR}" ]]; then
    for cr_subdir in "${WFPS_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="WfPSRuntime"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${WFPS_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${WFPS_DIR##*/}/${WFPS_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "IWfPSServerReady" "warn"

        VALID="Ready NotInstalled"
        check_component "${cr_name}" "${cr_yaml}" "wfps" "wfpsDeployment"      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "wfps" "wfpsService"         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "wfps" "wfpsZenIntegration"  "${VALID}"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "WorkflowRuntime Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[LastDeployment] must be True; warn if missing.
# Component statuses must be Ready, Deployed, or NotInstalled.

WFR_DIR="${DATA_DIR}/workflowruntime"

if [[ -d "${WFR_DIR}" ]]; then
    for cr_subdir in "${WFR_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="WorkflowRuntime"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${WFR_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${WFR_DIR##*/}/${WFR_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "LastDeployment" "warn"

        VALID="Ready Deployed NotInstalled"
        check_component "${cr_name}" "${cr_yaml}" "baw" "bawDeployment"   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "baw" "bawService"      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "baw" "zenIntegration"  "${VALID}"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "WfRuntimeMcpServer Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[Ready] must be True; warn if missing.

WFMCP_DIR="${DATA_DIR}/wfruntimemcpserver"

if [[ -d "${WFMCP_DIR}" ]]; then
    for cr_subdir in "${WFMCP_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="WfRuntimeMcpServer"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${WFMCP_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${WFMCP_DIR##*/}/${WFMCP_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "Ready" "warn"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "ConnectivityPack Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.phase should be ready (case-insensitive).

CP_DIR="${DATA_DIR}/connectivitypack.icp4a.ibm.com"

if [[ -d "${CP_DIR}" ]]; then
    for cr_subdir in "${CP_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="ConnectivityPack"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${CP_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${CP_DIR##*/}/${CP_DIR##*/}-get.log"

        phase=$(awk '
            /^status:/ { in_status=1; next }
            in_status && /^[^ ]/ { in_status=0 }
            in_status && /^  phase:/ { print $2; exit }
        ' "${cr_yaml}" 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)

        if [[ "${phase}" == "ready" ]]; then
            pass
        else
            fail "${cr_name}: status.phase=${phase:-<missing>} (expected ready)"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "ICP4AAutomationDecisionService Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[Ready] must be True; warn if missing.

ADS_DIR="${DATA_DIR}/icp4aautomationdecisionservice"

if [[ -d "${ADS_DIR}" ]]; then
    for cr_subdir in "${ADS_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="ICP4AAutomationDecisionService"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${ADS_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${ADS_DIR##*/}/${ADS_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "Ready" "warn"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "FNCMCluster Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[Ready] must be True; warn if missing.
# Component statuses must be Ready or NotInstalled; silent skip if absent.

FNCM_DIR="${DATA_DIR}/fncmcluster"

if [[ -d "${FNCM_DIR}" ]]; then
    for cr_subdir in "${FNCM_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="FNCMCluster"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${FNCM_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${FNCM_DIR##*/}/${FNCM_DIR##*/}-get.log"

        # ── condition checks ──────────────────────────────────────────────────
        # type=Ready must exist and be True; warn if missing
        check_condition "${cr_name}" "${cr_yaml}" "Ready" "warn"

        # ── component status checks ───────────────────────────────────────────
        VALID="Ready NotInstalled"

        check_component "${cr_name}" "${cr_yaml}" "ban_initialization"   "banAddDefaultDesktop"                         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ban_initialization"   "banAddDefaultPlugins"                         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ban_initialization"   "banAddRepository"                             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ban_verification"     "banCreateFolder"                              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ban_verification"     "banDeleteDoc"                                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ban_verification"     "banDeleteFolder"                              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ccxmo"                "ccxmoDeployment"                              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ccxmo"                "ccxmoService"                                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "ccxmo"                "ccxmoStorage"                                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"                 "cmisDeployment"                               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"                 "cmisRoute"                                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"                 "cmisService"                                  "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cmis"                 "cmisStorage"                                  "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "content_initialization" "cpeDomainInitialization"                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "content_initialization" "cpeObjectStoreInitializationObjectstoreName" "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "content_initialization" "cssIndexCreation"                           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "content_verification" "cmisVerification"                             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "content_verification" "cpeVerification"                              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "content_verification" "cssIndexVerification"                         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"                  "cpeDeployment"                                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"                  "cpeJDBCDriver"                                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"                  "cpeRoute"                                     "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"                  "cpeService"                                   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe"                  "cpeStorage"                                   "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe_audit"            "cpeAuditDeployment"                           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "cpe_audit"            "cpeAuditStorage"                              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"             "extshareDeployment"                           "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"             "extshareRoute"                                "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"             "extshareService"                              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "extshare"             "extshareStorage"                              "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"              "graphqlDeployment"                            "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"              "graphqlRoute"                                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"              "graphqlService"                               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "graphql"              "graphqlStorage"                               "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "navigator"            "navigatorDeployment"                          "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "navigator"            "navigatorService"                             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "navigator"            "navigatorStorage"                             "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                   "tmDeployment"                                 "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                   "tmRoute"                                      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                   "tmService"                                    "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "tm"                   "tmStorage"                                    "${VALID}"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "RoboticProcessAutomation Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[Ready] must be True; warn if missing.

RPA_DIR="${DATA_DIR}/roboticprocessautomation"

if [[ -d "${RPA_DIR}" ]]; then
    for cr_subdir in "${RPA_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="RoboticProcessAutomation"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${RPA_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${RPA_DIR##*/}/${RPA_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "Ready" "warn"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "QueueManager Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# status.phase must be Running (case-insensitive); warn if missing.

QM_DIR="${DATA_DIR}/queuemanager"

if [[ -d "${QM_DIR}" ]]; then
    for cr_subdir in "${QM_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="QueueManager"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${QM_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${QM_DIR##*/}/${QM_DIR##*/}-get.log"

        phase=$(awk '
            /^status:/ { in_status=1; next }
            in_status && /^[^ ]/ { in_status=0 }
            in_status && /^  phase:/ { print $2; exit }
        ' "${cr_yaml}" 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)

        if [[ -z "${phase}" ]]; then
            warn "${cr_name}: status.phase not found"
        elif [[ "${phase}" == "running" ]]; then
            pass
        else
            fail "${cr_name}: status.phase=${phase} (expected Running)"
        fi
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "ICP4AOperationalDecisionManager Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[Successful] must be True; warn if missing.
# Flat component statuses must be Ready or NotInstalled; silent skip if absent.

ODM_DIR="${DATA_DIR}/icp4aoperationaldecisionmanager"

if [[ -d "${ODM_DIR}" ]]; then
    for cr_subdir in "${ODM_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="ICP4AOperationalDecisionManager"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${ODM_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${ODM_DIR##*/}/${ODM_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "Successful" "warn"

        check_component_flat "${cr_name}" "${cr_yaml}" "odmDecisionCenterDeployment"
        check_component_flat "${cr_name}" "${cr_yaml}" "odmDecisionCenterZenIntegration"
        check_component_flat "${cr_name}" "${cr_yaml}" "odmDecisionRunnerDeployment"
        check_component_flat "${cr_name}" "${cr_yaml}" "odmDecisionRunnerZenIntegration"
        check_component_flat "${cr_name}" "${cr_yaml}" "odmDecisionServerConsoleDeployment"
        check_component_flat "${cr_name}" "${cr_yaml}" "odmDecisionServerConsoleZenIntegration"
        check_component_flat "${cr_name}" "${cr_yaml}" "odmDecisionServerRuntimeDeployment"
        check_component_flat "${cr_name}" "${cr_yaml}" "odmDecisionServerRuntimeZenIntegration"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "ProcessMining Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[UIReady] and conditions[Ready] must be True; only warn if Ready is missing.

PROCESS_MINING_DIR="${DATA_DIR}/processmining"

if [[ -d "${PROCESS_MINING_DIR}" ]]; then
    for cr_subdir in "${PROCESS_MINING_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="ProcessMining"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${PROCESS_MINING_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${PROCESS_MINING_DIR##*/}/${PROCESS_MINING_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "UIReady" "skip"
        check_condition "${cr_name}" "${cr_yaml}" "Ready"   "warn"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
section "ProcessFederationServer Health Check"
# ══════════════════════════════════════════════════════════════════════════════
# conditions[PfsServerReady] must be True; warn if missing.
# Component statuses must be Ready or NotInstalled; silent skip if absent.

PFS_DIR="${DATA_DIR}/processfederationserver"

if [[ -d "${PFS_DIR}" ]]; then
    for cr_subdir in "${PFS_DIR}"/*/; do
        [[ -d "${cr_subdir}" ]] || continue
        cr_name=$(basename "${cr_subdir}")
        cr_yaml="${cr_subdir}/${cr_name}.yaml"
        [[ -f "${cr_yaml}" ]] || continue

        _JSONL_KIND="ProcessFederationServer"
        _JSONL_NAME="${cr_name}"
        _JSONL_OBJECT_DIR="${JSONL_DIR_PREFIX}${PFS_DIR##*/}/${cr_name}"
        _JSONL_KIND_LOG="${JSONL_DIR_PREFIX}${PFS_DIR##*/}/${PFS_DIR##*/}-get.log"

        check_condition "${cr_name}" "${cr_yaml}" "PfsServerReady" "warn"

        VALID="Ready NotInstalled"
        check_component "${cr_name}" "${cr_yaml}" "pfs" "pfsDeployment"      "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "pfs" "pfsService"         "${VALID}"
        check_component "${cr_name}" "${cr_yaml}" "pfs" "pfsZenIntegration"  "${VALID}"
    done
    _JSONL_KIND=""; _JSONL_NAME=""; _JSONL_OBJECT_DIR=""; _JSONL_KIND_LOG=""
fi

section_end

# ══════════════════════════════════════════════════════════════════════════════
# Summary
# ══════════════════════════════════════════════════════════════════════════════
echo ""
echo "=========================================="
echo "  CP4BA Custom Resources Health Check Summary"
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
        <span>CP4BA Resources Health Check</span>
        <span class="cluster-status-badge ${SUMMARY_BADGE_CLASS}">${SUMMARY_STATUS}</span>
    </span>
</summary>
<div class="module-body">
    <div class="module-meta">
        <span>Directory scanned: <a class="path-link" href="../${NS_NAME}/cp4baCR" target="_blank">${DATA_DIR_DISPLAY}</a></span>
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
