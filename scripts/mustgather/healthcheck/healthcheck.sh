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
# healthcheck.sh
#
# Parent health-check orchestrator.
# Auto-discovers which child modules to run by inspecting the directories
# present in the data directory:
#
#   cluster/   → healthcheck_cluster.sh
#   <namespace>/  → healthcheck_NSresources.sh (any directory that is not cluster/
#                   and contains namespace-resource files such as pod/ or events.log)
#                   Multiple namespace directories are each checked independently.
#   <namespace>/cpfsCR/  → healthcheck_cpfsCR.sh
#   <namespace>/cp4baCR/ → healthcheck_cp4baCR.sh
#
# All child scripts append their findings into the single shared .log and
# .html report files started by this script.
#
# Usage:
#   ./healthcheck.sh -d <must-gather-dir> [-o <report-dir>] [-h] [-v]

VERSION="1.0.0"
SCRIPT_NAME="$(basename "${0}")"
SCRIPT_DIR="$(cd "$(dirname "${0}")" && pwd)"

# ── colour helpers ────────────────────────────────────────────────────────────
TPUT_PRESENCE=$(command -v tput > /dev/null 2>&1; echo ${?})
_red()    { [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 1; echo "${@}"; [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0; }
_green()  { [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 2; echo "${@}"; [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0; }
_yellow() { [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 3; echo "${@}"; [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0; }

# ── usage ─────────────────────────────────────────────────────────────────────
usage() {
    echo "
${SCRIPT_NAME} v${VERSION}

Parent health-check orchestrator for must-gather collected data.
Auto-discovers modules to run based on directories present in the data directory.

Usage:
  ${SCRIPT_NAME} [flags]

Examples:
  # Auto-discover and run all available health checks
  ./${SCRIPT_NAME} -d ./must-gather-20240101120000

  # Write reports to a specific directory
  ./${SCRIPT_NAME} -d ./must-gather-20240101120000 -o ./reports

Options:
  -d|--data='':    Path to the must-gather collection directory. Required.
  -o|--output='':  Directory to write health-check reports (default: current directory)
  -h|--help:       Display this help message
  -v|--version:    Display version

Discovered modules:
  cluster       Runs when a 'cluster/' subdirectory is found in the data directory.
  <namespace>   Runs healthcheck_NSresources.sh for every other subdirectory that
                contains namespace-resource files (pod/, deployment/, events.log, etc.).
                Multiple namespace directories are each checked independently.
  cpfsCR        Runs healthcheck_cpfsCR.sh when a 'cpfsCR/' subdirectory exists inside
                a namespace directory.
  cp4baCR       Runs healthcheck_cp4baCR.sh when a 'cp4baCR/' subdirectory exists inside
                a namespace directory.
"
}

# ── argument parsing ──────────────────────────────────────────────────────────
data_dir=""
output_dir="."

while [[ "${#}" -gt 0 ]]; do
    case "${1}" in
        -d|--data)    data_dir="${2}";   shift 2 ;;
        -o|--output)  output_dir="${2}"; shift 2 ;;
        -h|--help)    usage; exit 0 ;;
        -v|--version) echo "${SCRIPT_NAME} v${VERSION}"; exit 0 ;;
        *) echo "ERROR: Unknown option: ${1}"; usage; exit 1 ;;
    esac
done

# ── validate ──────────────────────────────────────────────────────────────────
if [[ -z "${data_dir}" ]]; then
    echo "ERROR: -d|--data is required"
    usage
    exit 1
fi

if [[ ! -d "${data_dir}" ]]; then
    echo "ERROR: Data directory not found: ${data_dir}"
    exit 1
fi

# Normalize data_dir to absolute path
if [[ "${data_dir}" != /* ]]; then
    data_dir="${data_dir#./}"
    if [[ -z "${data_dir}" || "${data_dir}" == "." ]]; then
        data_dir=$(pwd)
    else
        data_dir=$(pwd)/${data_dir}
    fi
fi
data_dir=$(echo "${data_dir}" | sed 's#/\./#/#g')
data_dir="${data_dir%/}"

# Normalize output_dir to absolute path
if [[ "${output_dir}" != /* ]]; then
    output_dir="${output_dir#./}"
    if [[ -z "${output_dir}" || "${output_dir}" == "." ]]; then
        output_dir=$(pwd)
    else
        output_dir=$(pwd)/${output_dir}
    fi
fi
output_dir=$(echo "${output_dir}" | sed 's#/\./#/#g')
output_dir="${output_dir%/}"
mkdir -p "${output_dir}"

# ── discover modules ──────────────────────────────────────────────────────────
DISCOVERED_MODULES=()
DISCOVERED_NS_DIRS=()   # namespace directories to pass to healthcheck_NSresources.sh
SKIPPED_MODULES=()      # informational messages for modules whose data was not found

[[ -d "${data_dir}/cluster" ]] || SKIPPED_MODULES+=("cluster: no cluster/ data found - cluster health check skipped")

for dir in "${data_dir}"/*/; do
    [[ -d "${dir}" ]] || continue
    dirname=$(basename "${dir}")
    case "${dirname}" in
        cluster)
            DISCOVERED_MODULES+=("cluster")
            ;;
        *)
            has_ns=0; has_cpfs=0; has_cp4ba=0
            # Treat any other directory as a namespace data directory if it
            # contains at least one recognisable namespace-resource file or subdir.
            if [[ -f "${dir}/events.log"      || \
                  -d "${dir}/pod"              || \
                  -d "${dir}/deployment"       || \
                  -d "${dir}/statefulset"      || \
                  -d "${dir}/subscription"     || \
                  -d "${dir}/clusterserviceversion" ]]; then
                has_ns=1
                DISCOVERED_MODULES+=("NSresources:${dirname}")
                DISCOVERED_NS_DIRS+=("${dir%/}")
            fi
            # Discover cpfsCR subdirectory inside any namespace directory
            if [[ -d "${dir}/cpfsCR" ]]; then
                has_cpfs=1
                DISCOVERED_MODULES+=("cpfsCR:${dirname}")
                # Add to NS_DIRS if not already present (NSresources may not exist)
                already=0
                for existing in "${DISCOVERED_NS_DIRS[@]}"; do
                    [[ "${existing}" == "${dir%/}" ]] && already=1 && break
                done
                [[ "${already}" -eq 0 ]] && DISCOVERED_NS_DIRS+=("${dir%/}")
            fi
            # Discover cp4baCR subdirectory inside any namespace directory
            if [[ -d "${dir}/cp4baCR" ]]; then
                has_cp4ba=1
                DISCOVERED_MODULES+=("cp4baCR:${dirname}")
                # Add to NS_DIRS if not already present (NSresources may not exist)
                already=0
                for existing in "${DISCOVERED_NS_DIRS[@]}"; do
                    [[ "${existing}" == "${dir%/}" ]] && already=1 && break
                done
                [[ "${already}" -eq 0 ]] && DISCOVERED_NS_DIRS+=("${dir%/}")
            fi
            # Only report skipped modules for directories that look like a namespace
            # collection; unrelated directories (e.g. healthcheck/) are ignored silently.
            if [[ $((has_ns + has_cpfs + has_cp4ba)) -gt 0 ]]; then
                [[ "${has_ns}"    -eq 0 ]] && SKIPPED_MODULES+=("NSresources [${dirname}]: no namespace resource data found - health check module skipped")
                [[ "${has_cpfs}"  -eq 0 ]] && SKIPPED_MODULES+=("cpfsCR [${dirname}]: no cpfsCR/ data found - health check module skipped")
                [[ "${has_cp4ba}" -eq 0 ]] && SKIPPED_MODULES+=("cp4baCR [${dirname}]: no cp4baCR/ data found - health check module skipped")
            fi
            ;;
    esac
done

# _print_skipped_modules: print an INFO line for each module with no data
_print_skipped_modules() {
    local msg
    for msg in "${SKIPPED_MODULES[@]}"; do
        echo "  [INFO] ${msg}"
    done
}

if [[ "${#DISCOVERED_MODULES[@]}" -eq 0 ]]; then
    echo "[INFO] No health check module data found in: ${data_dir}"
    echo "[INFO] All health check modules skipped."
    # Clean up output directory if empty
    if [[ -d "${output_dir}" && -z "$(ls -A "${output_dir}" 2>/dev/null)" ]]; then
        rmdir "${output_dir}" 2>/dev/null || rm -rf "${output_dir}" 2>/dev/null
    fi
    # Exit code 3: nothing to check (not a warning or failure)
    exit 3
fi

# ── shared report files ───────────────────────────────────────────────────────
TIMESTAMP=$(date '+%Y%m%d%H%M%S')
export HC_RUN_ID="${TIMESTAMP}"
export HC_JSONL_FILE="${output_dir}/healthcheck_${TIMESTAMP}.jsonl"
> "${HC_JSONL_FILE}"
export HC_HTML_FILE="${output_dir}/healthcheck_${TIMESTAMP}.html"
export HC_ENV_INFO_FILE="${output_dir}/healthcheck_${TIMESTAMP}.env"
> "${HC_ENV_INFO_FILE}"

# _emit_module_result <severity> <module_name> <namespace> <message>
# module_name : short script identifier (cluster, NSresources, cpfsCR, cp4baCR)
# namespace   : namespace the module ran against, or "-" for cluster-scoped modules
_emit_module_result() {
    local sev="${1}" mod="${2}" ns="${3}" msg="${4//\"/\\\"}"
    echo "{\"run_id\":\"${HC_RUN_ID}\",\"severity\":\"${sev}\",\"module\":\"${mod}\",\"namespace\":\"${ns}\",\"section\":\"Module Result\",\"kind\":\"Module\",\"name\":\"${mod}\",\"message\":\"${msg}\"}" \
        >> "${HC_JSONL_FILE}"
}

# ── write shared .html header ─────────────────────────────────────────────────
cat > "${HC_HTML_FILE}" << 'HTMLEOF'
<!DOCTYPE html>
<html lang="en" data-carbon-theme="g100" id="html-root">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Health Check Report</title>
    <link rel="preconnect" href="https://1.www.s81c.com">
    <link rel="stylesheet" href="https://1.www.s81c.com/common/carbon/web-components/tag/v2/latest/plex.css">
    <style>
        /* ── Carbon G100 design tokens (Gray 100 dark theme) ─────────────────── */
        :root {
            --cds-background:          #161616;
            --cds-layer-01:            #262626;
            --cds-layer-02:            #393939;
            --cds-layer-accent-01:     #393939;
            --cds-border-subtle-01:    #393939;
            --cds-border-strong-01:    #525252;
            --cds-text-primary:        #f4f4f4;
            --cds-text-secondary:      #c6c6c6;
            --cds-text-placeholder:    #6f6f6f;
            --cds-interactive:         #4589ff;
            --cds-support-success:     #42be65;
            --cds-support-warning:     #f1c21b;
            --cds-support-error:       #fa4d56;
            --cds-support-info:        #4589ff;
            --cds-link-primary:        #78a9ff;
            --cds-tag-green-background:#071908;
            --cds-tag-green-color:     #42be65;
            --cds-tag-yellow-background:#302400;
            --cds-tag-yellow-color:    #f1c21b;
            --cds-tag-red-background:  #2d0709;
            --cds-tag-red-color:       #ff8389;
            --cds-tag-blue-background: #0f1f3d;
            --cds-tag-blue-color:      #78a9ff;
            --cds-layer-03:            #525252;
            /* dark-mode toggle track/thumb colours */
            --toggle-track:  #6f6f6f;
            --toggle-thumb:  #f4f4f4;
            /* spacing scale */
            --cds-spacing-01: 2px;
            --cds-spacing-02: 4px;
            --cds-spacing-03: 8px;
            --cds-spacing-04: 12px;
            --cds-spacing-05: 16px;
            --cds-spacing-06: 24px;
            --cds-spacing-07: 32px;
            --cds-spacing-08: 40px;
            --cds-spacing-09: 48px;
        }

        /* ── Light theme (g10) token overrides ──────────────────────────────── */
        [data-carbon-theme="g10"] {
            --cds-background:           #f4f4f4;
            --cds-layer-01:             #ffffff;
            --cds-layer-02:             #f4f4f4;
            --cds-layer-03:             #e0e0e0;
            --cds-border-subtle-01:     #e0e0e0;
            --cds-border-strong-01:     #8d8d8d;
            --cds-text-primary:         #161616;
            --cds-text-secondary:       #525252;
            --cds-text-placeholder:     #a8a8a8;
            --cds-interactive:          #0f62fe;
            --cds-support-success:      #198038;
            --cds-support-warning:      #b28600;
            --cds-support-error:        #da1e28;
            --cds-support-info:         #0f62fe;
            --cds-link-primary:         #0f62fe;
            --cds-link-primary-hover:   #0043ce;
            --cds-tag-green-background: #defbe6;
            --cds-tag-green-color:      #0e6027;
            --cds-tag-yellow-background:#fcf4d6;
            --cds-tag-yellow-color:     #684e00;
            --cds-tag-red-background:   #fff1f1;
            --cds-tag-red-color:        #a2191f;
            --cds-tag-blue-background:  #edf5ff;
            --cds-tag-blue-color:       #0043ce;
            --toggle-track:             #8d8d8d;
            --toggle-thumb:             #ffffff;
        }

        /* ── Base ────────────────────────────────────────────────────────────── */
        *, *::before, *::after { box-sizing: border-box; }
        body {
            font-family: 'IBM Plex Sans', 'Helvetica Neue', Arial, sans-serif;
            background-color: var(--cds-background);
            color: var(--cds-text-primary);
            font-size: 14px;
            line-height: 1.42857;
            padding: var(--cds-spacing-06);
            max-width: 1056px;
            margin: 0 auto;
            transition: background-color 0.2s ease, color 0.2s ease;
        }
        code, pre {
            font-family: 'IBM Plex Mono', 'Menlo', 'Courier New', monospace;
            font-size: 12px;
        }

        /* ── Collapsible report header ───────────────────────────────────────── */
        .report-header-details {
            background-color: var(--cds-layer-01);
            border-left: 4px solid var(--cds-interactive);
            margin-bottom: var(--cds-spacing-06);
        }
        .report-header-summary {
            display: flex;
            align-items: center;
            gap: var(--cds-spacing-03);
            padding: var(--cds-spacing-04) var(--cds-spacing-07);
            cursor: pointer;
            list-style: none;
            user-select: none;
        }
        .report-header-summary::-webkit-details-marker { display: none; }
        .report-header-summary::before {
            content: "▶";
            font-size: 10px;
            color: var(--cds-text-secondary);
            flex-shrink: 0;
        }
        details.report-header-details[open] .report-header-summary::before { content: "▼"; }
        .report-header-summary h1 {
            font-family: 'IBM Plex Sans', sans-serif;
            font-size: 20px;
            font-weight: 400;
            letter-spacing: 0;
            margin: 0;
            color: var(--cds-text-primary);
        }
        .report-header-body {
            padding: 0 var(--cds-spacing-07) var(--cds-spacing-06);
        }
        .report-header-body .meta {
            font-size: 12px;
            color: var(--cds-text-secondary);
            margin: var(--cds-spacing-01) 0;
            font-family: 'IBM Plex Mono', monospace;
        }

        /* ── Module accordion ────────────────────────────────────────────────── */
        details.module-detail {
            background-color: var(--cds-layer-01);
            border-left: 4px solid var(--cds-interactive);
            margin-bottom: var(--cds-spacing-05);
        }
        details.module-detail.status-pass { border-left-color: var(--cds-support-success); }
        details.module-detail.status-warn { border-left-color: var(--cds-support-warning); }
        details.module-detail.status-fail { border-left-color: var(--cds-support-error); }
        .module-summary {
            padding: var(--cds-spacing-04) var(--cds-spacing-06);
            cursor: pointer;
            user-select: none;
            list-style: none;
            display: flex;
            align-items: center;
            gap: var(--cds-spacing-03);
        }
        .module-summary::-webkit-details-marker { display: none; }
        .module-summary-chevron {
            font-size: 10px;
            color: var(--cds-text-secondary);
            flex-shrink: 0;
            width: 12px;
        }
        details.module-detail[open] .module-summary-chevron::before { content: "▼"; }
        details.module-detail:not([open]) .module-summary-chevron::before { content: "▶"; }
        .module-summary-title {
            display: flex;
            align-items: center;
            gap: var(--cds-spacing-03);
            flex: 1 1 auto;
            font-size: 16px;
            font-weight: 600;
            color: var(--cds-text-primary);
        }
        .ns-label { white-space: nowrap; flex-shrink: 0; }
        .ns-label strong { color: var(--cds-tag-blue-color); }
        .cluster-status-badge {
            display: inline-flex;
            align-items: center;
            height: 24px;
            padding: 0 var(--cds-spacing-04);
            font-size: 12px;
            font-weight: 600;
            letter-spacing: 0.32px;
            white-space: nowrap;
            margin-left: auto;
        }
        .badge-pass  { background-color: var(--cds-tag-green-background);  color: var(--cds-tag-green-color); }
        .badge-warn  { background-color: var(--cds-tag-yellow-background); color: var(--cds-tag-yellow-color); }
        .badge-fail  { background-color: var(--cds-tag-red-background);    color: var(--cds-tag-red-color); }
        .module-body {
            padding: 0 var(--cds-spacing-06) var(--cds-spacing-05);
        }
        .module-meta {
            display: flex;
            flex-wrap: wrap;
            gap: var(--cds-spacing-06);
            font-size: 12px;
            color: var(--cds-text-secondary);
            margin-bottom: var(--cds-spacing-04);
            font-family: 'IBM Plex Mono', monospace;
        }
        .module-meta code { color: var(--cds-link-primary); background: transparent; }
        .module-stats {
            display: flex;
            gap: var(--cds-spacing-03);
            flex-wrap: wrap;
            margin-bottom: var(--cds-spacing-05);
        }

        /* ── Stat pill ───────────────────────────────────────────────────────── */
        .stat {
            display: inline-flex;
            align-items: center;
            gap: var(--cds-spacing-02);
            padding: var(--cds-spacing-02) var(--cds-spacing-04);
            background-color: var(--cds-layer-02);
            font-size: 12px;
            font-weight: 400;
        }
        .stat strong { font-weight: 600; }
        .stat-pass strong { color: var(--cds-support-success); }
        .stat-warn strong { color: var(--cds-support-warning); }
        .stat-fail strong { color: var(--cds-support-error); }

        /* ── Individual check section ────────────────────────────────────────── */
        .section {
            background-color: var(--cds-layer-02);
            padding: var(--cds-spacing-04) var(--cds-spacing-05);
            margin-bottom: var(--cds-spacing-03);
            border-left: 3px solid var(--cds-border-subtle-01);
        }
        .section h2 {
            margin: 0 0 var(--cds-spacing-03) 0;
            font-size: 12px;
            font-weight: 600;
            letter-spacing: 0.32px;
            text-transform: uppercase;
            color: var(--cds-text-secondary);
            border-bottom: 1px solid var(--cds-border-subtle-01);
            padding-bottom: var(--cds-spacing-03);
        }

        /* ── Check result lines ──────────────────────────────────────────────── */
        .pass  { color: var(--cds-support-success); padding: var(--cds-spacing-01) 0; font-family: 'IBM Plex Mono', monospace; font-size: 12px; }
        .warn  { color: var(--cds-support-warning); padding: var(--cds-spacing-01) 0; font-family: 'IBM Plex Mono', monospace; font-size: 12px; }
        .fail  { color: var(--cds-support-error);   padding: var(--cds-spacing-01) 0; font-family: 'IBM Plex Mono', monospace; font-size: 12px; }
        .info  { color: var(--cds-text-secondary);  padding: var(--cds-spacing-01) 0; font-family: 'IBM Plex Mono', monospace; font-size: 12px; }

        /* ── IBM navbar strip ────────────────────────────────────────────────── */
        .ibm-header {
            display: flex;
            align-items: center;
            gap: var(--cds-spacing-05);
            background-color: #000000;
            padding: 0 var(--cds-spacing-07);
            height: 48px;
            margin: calc(-1 * var(--cds-spacing-06)) calc(-1 * var(--cds-spacing-06)) var(--cds-spacing-06);
        }
        .ibm-header-logo {
            font-size: 14px;
            font-weight: 600;
            color: #f4f4f4;
            letter-spacing: 0.16px;
            white-space: nowrap;
        }
        .ibm-header-logo span {
            color: var(--cds-interactive);
        }
        .ibm-header-divider {
            width: 1px;
            height: 16px;
            background-color: #393939;
        }
        .ibm-header-title {
            font-size: 14px;
            font-weight: 400;
            color: #c6c6c6;
        }
        .ibm-header-spacer { flex: 1 1 auto; }
        .header-toggle-wrap {
            display: flex;
            align-items: center;
            gap: var(--cds-spacing-03);
        }
        .header-toggle-label {
            font-size: 12px;
            color: #c6c6c6;
            white-space: nowrap;
            letter-spacing: 0.32px;
        }

        /* ── Finding rows ────────────────────────────────────────────────────── */
        .finding-row {
            display: flex;
            align-items: baseline;
            gap: var(--cds-spacing-03);
            padding: var(--cds-spacing-01) 0;
        }
        .icon-spacer {
            width: 20px;
            flex-shrink: 0;
        }
        .finding-text {
            flex: 1 1 auto;
            font-family: 'IBM Plex Mono', monospace;
            font-size: 12px;
        }
        .finding-row.pass  .finding-text { color: var(--cds-support-success); }
        .finding-row.warn  .finding-text { color: var(--cds-support-warning); }
        .finding-row.fail  .finding-text { color: var(--cds-support-error); }
        .finding-row.info  .finding-text { color: var(--cds-text-secondary); }

        /* ── File icon toggle ────────────────────────────────────────────────── */
        details.finding-detail {
            margin: 0;
        }
        details.finding-detail > summary {
            display: flex;
            align-items: baseline;
            gap: var(--cds-spacing-03);
            list-style: none;
            cursor: pointer;
            padding: var(--cds-spacing-01) 0;
        }
        details.finding-detail > summary::-webkit-details-marker { display: none; }

        .file-toggle {
            width: 20px;
            height: 20px;
            flex-shrink: 0;
            display: inline-flex;
            align-items: center;
            justify-content: center;
            color: var(--cds-text-secondary);
            border-radius: 2px;
            transition: color 0.1s ease, background-color 0.1s ease;
            position: relative;
            top: 1px;
        }
        .file-toggle svg {
            width: 14px;
            height: 14px;
            fill: currentColor;
        }
        details.finding-detail > summary:hover .file-toggle { color: var(--cds-link-primary); background-color: var(--cds-layer-03); }
        details.finding-detail[open] > summary .file-toggle { color: var(--cds-link-primary); background-color: var(--cds-layer-03); }

        details.finding-detail.warn  > summary .finding-text { color: var(--cds-support-warning); }
        details.finding-detail.fail  > summary .finding-text { color: var(--cds-support-error); }
        details.finding-detail.info  > summary .finding-text { color: var(--cds-text-secondary); }

        /* ── Revealed source path ────────────────────────────────────────────── */
        .source-path {
            margin: var(--cds-spacing-01) 0 var(--cds-spacing-02) calc(20px + var(--cds-spacing-03));
            padding: var(--cds-spacing-02) var(--cds-spacing-03);
            border-left: 2px solid var(--cds-layer-03);
            font-size: 11px;
            font-family: 'IBM Plex Sans', sans-serif;
            color: var(--cds-text-placeholder);
        }
        a.path-link {
            color: var(--cds-link-primary);
            text-decoration: none;
            font-family: 'IBM Plex Mono', monospace;
            font-size: 11px;
            word-break: break-all;
        }
        a.path-link:hover { color: var(--cds-link-primary-hover); text-decoration: underline; }
        a.path-link:focus-visible { outline: 2px solid var(--cds-interactive); outline-offset: 1px; }

        /* ── Environment Info Card ───────────────────────────────────────────── */
        .env-info-card {
            background-color: var(--cds-layer-01);
            border-left: 4px solid var(--cds-support-info);
            padding: var(--cds-spacing-05) var(--cds-spacing-06);
            margin-bottom: var(--cds-spacing-05);
        }
        .env-info-title {
            display: flex;
            align-items: center;
            gap: var(--cds-spacing-03);
            font-size: 14px;
            font-weight: 600;
            color: var(--cds-text-primary);
            margin-bottom: var(--cds-spacing-04);
            letter-spacing: 0.16px;
        }
        .env-info-icon {
            width: 16px;
            height: 16px;
            fill: var(--cds-support-info);
            flex-shrink: 0;
        }
        .env-info-grid {
            display: grid;
            grid-template-columns: 1fr;
            gap: var(--cds-spacing-03);
        }
        .env-info-item {
            font-size: 12px;
            font-family: 'IBM Plex Mono', monospace;
            line-height: 1.4;
            color: var(--cds-text-secondary);
            padding: var(--cds-spacing-01) 0;
        }

        /* ── Dark-mode toggle ───────────────────────────────────────────────── */
        .cds-toggle {
            position: relative;
            display: inline-flex;
            align-items: center;
            cursor: pointer;
            user-select: none;
        }
        .cds-toggle input[type="checkbox"] {
            position: absolute;
            opacity: 0;
            width: 0;
            height: 0;
        }
        .cds-toggle-track {
            position: relative;
            width: 48px;
            height: 24px;
            background-color: var(--toggle-track);
            border-radius: 999px;
            flex-shrink: 0;
            transition: background-color 0.15s;
        }
        .cds-toggle input:checked + .cds-toggle-track {
            background-color: var(--cds-interactive);
        }
        .cds-toggle-track::after {
            content: '';
            position: absolute;
            top: 3px;
            left: 3px;
            width: 18px;
            height: 18px;
            background-color: var(--toggle-thumb);
            border-radius: 50%;
            transition: transform 0.15s;
        }
        .cds-toggle input:checked + .cds-toggle-track::after {
            transform: translateX(24px);
        }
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
<!-- HC_ENV_INFO_PLACEHOLDER -->
HTMLEOF

# Append the dynamic header values separately (not inside single-quote heredoc)
cat >> "${HC_HTML_FILE}" << EOF
<details class="report-header-details">
<summary class="report-header-summary"><h1>Health Check Report</h1></summary>
<div class="report-header-body">
    <div class="meta">Version : ${VERSION}</div>
    <div class="meta">Time    : $(date '+%Y-%m-%d %H:%M:%S')</div>
    <div class="meta">Data    : ./$(basename "${data_dir}")</div>
    <div class="meta">Modules : ${DISCOVERED_MODULES[*]}</div>
    <div class="meta">Namespaces : $(printf '%s ' "${DISCOVERED_NS_DIRS[@]}" | xargs -n1 basename 2>/dev/null | tr '\n' ' ')</div>
</div>
</details>
EOF

# ── print banner to console ───────────────────────────────────────────────────
echo "=========================================="
echo "  Health Check Report"
echo "  Version : ${VERSION}"
echo "  Time    : $(date '+%Y-%m-%d %H:%M:%S')"
echo "=========================================="
echo "  Data dir  : ${data_dir}"
echo "  Output    : ${output_dir}"
echo "  Modules   : ${DISCOVERED_MODULES[*]}"
[[ "${#DISCOVERED_NS_DIRS[@]}" -gt 0 ]] && \
echo "  Namespaces: $(printf '%s ' "${DISCOVERED_NS_DIRS[@]}" | xargs -n1 basename | tr '\n' ' ')"
echo "=========================================="
_print_skipped_modules
echo ""

# ── counters ──────────────────────────────────────────────────────────────────
OVERALL_PASS=0
OVERALL_WARN=0
OVERALL_FAIL=0

# ── helper: run a child health-check script ───────────────────────────────────
# run_module <script> <label> <extra_args> <module_name> <module_ns>
# label       : human-readable display label used in console output
# module_name : short identifier written to JSONL module field (e.g. "cluster", "NSresources")
# module_ns   : namespace the module runs against, or "-" for cluster-scoped modules
run_module() {
    local script="${1}"
    local label="${2}"
    local extra_args="${3}"
    local module_name="${4}"
    local module_ns="${5}"
    local script_path="${SCRIPT_DIR}/${script}"

    if [[ ! -f "${script_path}" ]]; then
        _red "  [FAIL] Script not found: ${script_path}"
        _emit_module_result "FAIL" "${module_name}" "${module_ns}" "Script not found: ${script_path}"
        echo "<div class='fail'>[FAIL] Script not found: ${script_path}</div>" >> "${HC_HTML_FILE}"
        OVERALL_FAIL=$((OVERALL_FAIL+1))
        return 1
    fi
    [[ ! -x "${script_path}" ]] && chmod +x "${script_path}"

    echo ""
    echo "────────────────────────────────────────"
    echo "  Module: ${label}"
    echo "────────────────────────────────────────"

    # Run the child — it appends directly to HC_JSONL_FILE / HC_HTML_FILE
    # shellcheck disable=SC2086
    "${script_path}" ${extra_args}
    local rc=${?}

    case "${rc}" in
        0) _green  "  [PASS] ${label}: all checks passed"
           _emit_module_result "PASS" "${module_name}" "${module_ns}" "all checks passed"
           OVERALL_PASS=$((OVERALL_PASS+1)) ;;
        1) _yellow "  [WARN] ${label}: completed with warnings"
           _emit_module_result "WARN" "${module_name}" "${module_ns}" "completed with warnings"
           OVERALL_WARN=$((OVERALL_WARN+1)) ;;
        2) _red    "  [FAIL] ${label}: completed with failures"
           _emit_module_result "FAIL" "${module_name}" "${module_ns}" "completed with failures"
           OVERALL_FAIL=$((OVERALL_FAIL+1)) ;;
        *) _red    "  [FAIL] ${label}: unexpected exit code ${rc}"
           _emit_module_result "FAIL" "${module_name}" "${module_ns}" "unexpected exit code ${rc}"
           OVERALL_FAIL=$((OVERALL_FAIL+1)) ;;
    esac
}

# ── dispatch to child modules ─────────────────────────────────────────────────
for module in "${DISCOVERED_MODULES[@]}"; do
    case "${module}" in
        cluster)
            run_module "healthcheck_cluster.sh" \
                "cluster" \
                "-d ${data_dir}/cluster" \
                "cluster" "-"
            ;;
        NSresources:*)
            ns_dir="${data_dir}/$(echo "${module}" | cut -d':' -f2)"
            ns_name=$(basename "${ns_dir}")
            run_module "healthcheck_NSresources.sh" \
                "NSresources [${ns_name}]" \
                "-d ${ns_dir}" \
                "NSresources" "${ns_name}"
            ;;
        cpfsCR:*)
            ns_name=$(echo "${module}" | cut -d':' -f2)
            cpfs_dir="${data_dir}/${ns_name}/cpfsCR"
            run_module "healthcheck_cpfsCR.sh" \
                "cpfsCR [${ns_name}]" \
                "-d ${cpfs_dir}" \
                "cpfsCR" "${ns_name}"
            ;;
        cp4baCR:*)
            ns_name=$(echo "${module}" | cut -d':' -f2)
            cp4ba_dir="${data_dir}/${ns_name}/cp4baCR"
            run_module "healthcheck_cp4baCR.sh" \
                "cp4baCR [${ns_name}]" \
                "-d ${cp4ba_dir}" \
                "cp4baCR" "${ns_name}"
            ;;
    esac
done

# ── environment information card ─────────────────────────────────────────────
# Render consolidated Environment Information from child modules (if any entries).
if [[ -s "${HC_ENV_INFO_FILE}" ]]; then
    # Deduplicate: same module+category+message only once
    env_entries=$(sort -u "${HC_ENV_INFO_FILE}")

    # ── console output ────────────────────────────────────────────────────────
    echo ""
    echo "=========================================="
    echo "  Environment Information"
    echo "=========================================="
    while IFS=$'\t' read -r ei_mod ei_cat ei_msg ei_obj; do
        [[ -z "${ei_msg}" ]] && continue
        echo "  [ENV] ${ei_msg}"
    done <<< "${env_entries}"
    echo "=========================================="

    # ── JSONL records ─────────────────────────────────────────────────────────
    while IFS=$'\t' read -r ei_mod ei_cat ei_msg ei_obj ei_ns; do
        [[ -z "${ei_msg}" ]] && continue
        _safe_msg="${ei_msg//\\/\\\\}"
        _safe_msg="${_safe_msg//\"/\\\"}"
        _line="{\"run_id\":\"${HC_RUN_ID}\",\"severity\":\"INFO\",\"module\":\"${ei_mod}\",\"namespace\":\"${ei_ns:-"-"}\",\"section\":\"Environment Information\",\"kind\":\"Environment\",\"name\":\"${ei_cat}\",\"message\":\"${_safe_msg}\""
        [[ -n "${ei_obj}" ]] && _line+=",\"object_dir\":\"${ei_obj}\""
        _line+="}"
        echo "${_line}" >> "${HC_JSONL_FILE}"
    done <<< "${env_entries}"

    # ── HTML card — replace placeholder written after theme-toolbar ───────────
    # Build the card HTML in a temp file, then sed-replace the placeholder.
    _env_html="${HC_ENV_INFO_FILE}.html"
    {
        echo '<div class="env-info-card">'
        echo '    <div class="env-info-title">'
        echo '        <svg class="env-info-icon" viewBox="0 0 32 32" aria-hidden="true">'
        echo '            <path d="M16 2a14 14 0 1 0 14 14A14 14 0 0 0 16 2zm0 5a1.5 1.5 0 1 1-1.5 1.5A1.5 1.5 0 0 1 16 7zm4 17h-8v-2h3v-7h-2v-2h4v9h3z"/>'
        echo '        </svg>'
        echo '        <span>Environment Information</span>'
        echo '    </div>'
        echo '    <div class="env-info-grid">'
        while IFS=$'\t' read -r ei_mod ei_cat ei_msg ei_obj; do
            [[ -z "${ei_msg}" ]] && continue
            _safe_html="${ei_msg//&/&amp;}"
            _safe_html="${_safe_html//</&lt;}"
            _safe_html="${_safe_html//>/&gt;}"
            echo "        <div class=\"env-info-item\"><span class=\"env-info-msg\">${_safe_html}</span></div>"
        done <<< "${env_entries}"
        echo '    </div>'
        echo '</div>'
    } > "${_env_html}"
    # Replace the placeholder line with the env-info-card content using awk
    _tmp_splice="${HC_ENV_INFO_FILE}.splice"
    awk '
        /<!-- HC_ENV_INFO_PLACEHOLDER -->/ {
            while ((getline line < env_file) > 0) print line
            close(env_file)
            next
        }
        { print }
    ' env_file="${_env_html}" "${HC_HTML_FILE}" > "${_tmp_splice}" && mv "${_tmp_splice}" "${HC_HTML_FILE}"
    rm -f "${_env_html}"
else
    # No entries — remove the placeholder comment (portable: no sed -i extension needed)
    _tmp_rm="${HC_HTML_FILE}.rmtmp"
    grep -v '<!-- HC_ENV_INFO_PLACEHOLDER -->' "${HC_HTML_FILE}" > "${_tmp_rm}" && mv "${_tmp_rm}" "${HC_HTML_FILE}"
fi
rm -f "${HC_ENV_INFO_FILE}"

# ── overall summary ───────────────────────────────────────────────────────────
echo "{\"run_id\":\"${HC_RUN_ID}\",\"severity\":\"INFO\",\"module\":\"summary\",\"namespace\":\"-\",\"section\":\"Overall Summary\",\"kind\":\"Summary\",\"name\":\"overall\",\"message\":\"modules=${#DISCOVERED_MODULES[@]} pass=${OVERALL_PASS} warn=${OVERALL_WARN} fail=${OVERALL_FAIL}\"}" \
    >> "${HC_JSONL_FILE}"

# Compute summary CSS modifier class
if [[ "${OVERALL_FAIL}" -gt 0 ]]; then
    SUMMARY_MOD="has-fail"
elif [[ "${OVERALL_WARN}" -gt 0 ]]; then
    SUMMARY_MOD="has-warn"
else
    SUMMARY_MOD=""
fi

cat >> "${HC_HTML_FILE}" << 'EOF'
</body>
</html>
EOF

echo ""
echo "=========================================="
echo "  Overall Summary"
echo "=========================================="
_green  "  PASS : ${OVERALL_PASS}"
_yellow "  WARN : ${OVERALL_WARN}"
_red    "  FAIL : ${OVERALL_FAIL}"
echo "  Total: $((OVERALL_PASS+OVERALL_WARN+OVERALL_FAIL))"
echo "=========================================="
echo "  JSONL    : ${HC_JSONL_FILE}"
echo "  HTML     : ${HC_HTML_FILE}"
echo "=========================================="

if [[ "${OVERALL_FAIL}" -gt 0 ]]; then
    exit 2
elif [[ "${OVERALL_WARN}" -gt 0 ]]; then
    exit 1
else
    exit 0
fi

# Made with Bob
