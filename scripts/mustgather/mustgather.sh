#!/usr/bin/env bash
#
# Licensed Materials - Property of IBM
# Copyright IBM Corporation 2021, 2022. All Rights Reserved
# US Government Users Restricted Rights -
# Use, duplication or disclosure restricted by GSA ADP Schedule Contract with IBM Corp.
#
# This is an internal component, bundled with an official IBM product.
# Please refer to that particular license for additional information.
#
# Must-gather tool that outputs to current directory or specified path

usage() {
echo "Must-gather tool for collecting cluster and namespace data.

Examples:
# Standard collection in current namespace
./mustgather.sh -m cp4ba 

# Collect from multiple namespaces
./mustgather.sh -m cp4ba -n cp4ba,ibm-cert-manager,ibm-licensing

# Write the output to a different directory
./mustgather.sh -m cp4ba -n cp4ba -o /tmp/diagnostics

# Collect without logs for the purpose of validating the configuration
./mustgather.sh -m cp4ba -n cp4ba --nologs

# Collect multiple modules based on where the problem is located
./mustgather.sh -m cp4ba,workflowData,scriptData,contentData

Available modules:
  cluster         Cluster-level resources (requires cluster-admin):
                  - Nodes, storage classes, persistent volumes
                  - Cluster version, API services
                  - Catalog sources, webhook configurations
                  - All-namespace events, node logs
                  - Resource usage

  nsResources     Namespace-scoped resources:
                  - Pods, deployments, services, configmaps
                  - Custom resources and CRDs
                  - Operator-specific resources
                  - Namespace events
                  - Pod logs (last 120 hours/5 days by default)

  cpfsCR          Cloud Pak Foundational Services resources:
                  - CPFS custom resources and operators
                  - Common services components
                  - Authentication and authorization resources

  cp4baCR         Cloud Pak for Business Automation resources:
                  - ICP4A deployments and content resources
                  - Decisions and workflow components
                  - Process mining and document processing

  workflowData    Workflow application logs and dumps:
                  - Business Automation Studio logs and dumps
                  - DBA Resource Registry logs
                  - Application Engine logs
                  - BAW server logs and dumps
                  - BAW JMS logs and dumps
                  - WFPS runtime server logs and dumps

  contentData     CP4BA Content / CCX component logs:
                  - Content Platform Engine (CPE) Liberty and FileNet logs
                  - Business Automation Navigator (ICN) Liberty and viewer logs
                  - Content Search Services (CSS) server logs
                  - Content Collector for SAP (ICCSAP) application logs
                  - IBM Enterprise Records (IER) Liberty logs
                  - CCX Management Operator (CCXMO) Liberty logs
                  - CMIS Liberty logs
                  - External Share (ES) Liberty logs
                  - GraphQL Liberty logs
                  - Task Manager (TM) Liberty logs
                  - IBM Content Operator process logs and Ansible runner artifacts

  scriptData      Script environment data:
                  - cp4a-script-logs from ./cp4a-script-logs (if present)
                  - Tool version info (kubectl, oc, podman, docker, skopeo, helm,
                    java, keytool, oc mirror, oc ibm-pak)

  cp4ba           Full Cloud Pak for Business Automation collection (composite):
                  - cluster: Cluster-level resources (only if cluster-admin is detected)
                  - cp4baCR: ICP4A and content resources
                  - cpfsCR: Cloud Pak Foundational Services resources
                  - NSresources: Namespace-scoped resources
                  Modules requested more than once, or also included by cp4ba, run once.
                  Modules run in a fixed order (cluster, cpfsCR, cp4baCR, workflowData,
                  contentData, scriptData) with NSresources last, as it takes the longest.

Usage:
  ./mustgather.sh [options]

Options:
  -m|--modules='': Modules to collect.
                   (cluster, nsResources, cpfsCR, cp4baCR, cp4ba, workflowData, contentData, scriptData)
  -n|--namespaces='': Namespace(s) to collect (comma-separated).
                      If not specified, uses current oc/kubectl context.
  -o|--output='': Output directory (default: current directory)
  --nologs: Skip log collection (node logs for cluster mode, pod logs for NSresources mode)
  -h|--help: Display this help message
  -v|--version: Display version
"
}

# Resolve the directory containing this script so child scripts in
# collection-scripts/ can be invoked regardless of the caller's working directory.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/collection-scripts"

# Init values
modules=""
namespaces=""
output_dir="."
nologs=0

# One flag per concrete module, set while resolving -m (see "Resolve modules").
# Plain variables rather than an associative array so this works with bash 3.2 (macOS).
RUN_CLUSTER=0
RUN_NSRESOURCES=0
RUN_CPFSCR=0
RUN_CP4BACR=0
RUN_WORKFLOWDATA=0
RUN_CONTENTDATA=0
RUN_SCRIPTDATA=0
CP4BA_ALIAS=0           # cp4ba was requested (expands to cp4baCR, cpfsCR, NSresources, optional cluster)
CP4BA_CLUSTER_NOTE=""   # logged after the banner when cp4ba skips the cluster portion

# Ensure an option has a value (present and not another option).
# Without this, a trailing option makes 'shift 2' fail and the loop never ends.
require_value() {
    if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
        echo "ERROR: Option $1 requires a value"
        usage
        exit 1
    fi
}

# Parse arguments (pure-bash; works on macOS BSD and Linux without GNU getopt)
while [[ $# -gt 0 ]]; do
    case "$1" in
        -m|--modules)
            require_value "$@"
            modules="$2"
            shift 2
            ;;
        -n|--namespaces)
            require_value "$@"
            namespaces="$2"
            shift 2
            ;;
        -o|--output)
            require_value "$@"
            output_dir="$2"
            shift 2
            ;;
        --nologs|-nologs|--nolog|-nolog)
            nologs=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -v|--version)
            echo "v1.0.0"
            exit 0
            ;;
        --)
            shift
            break
            ;;
        -*)
            echo "Unknown option: $1"
            usage
            exit 1
            ;;
        *)
            break
            ;;
    esac
done

# Validate required parameters
if [ -z "$modules" ]; then
    echo "ERROR: -m|--modules is required"
    usage
    exit 1
fi

# Resolve modules: validate every name and set RUN_* flags. Nothing is collected here.
# Setting a flag twice is a no-op, so duplicates and overlaps (e.g. cp4ba,cp4baCR) run once.
IFS=',' read -ra MODULE_ARRAY <<< "$modules"
for m in "${MODULE_ARRAY[@]}"; do
    # Convert module name to lowercase for case-insensitive matching
    m_lower=$(echo "$m" | tr '[:upper:]' '[:lower:]')
    case $m_lower in
        "cluster")      RUN_CLUSTER=1 ;;
        "nsresources")  RUN_NSRESOURCES=1 ;;
        "cpfscr")       RUN_CPFSCR=1 ;;
        "cp4bacr")      RUN_CP4BACR=1 ;;
        "workflowdata") RUN_WORKFLOWDATA=1 ;;
        "contentdata")  RUN_CONTENTDATA=1 ;;
        "scriptdata")   RUN_SCRIPTDATA=1 ;;
        "cp4ba")
            CP4BA_ALIAS=1
            RUN_CP4BACR=1
            RUN_CPFSCR=1
            RUN_NSRESOURCES=1
            ;;
        *)
            echo "ERROR: Invalid module '$m'"
            echo "Valid modules: cluster, NSresources, cpfsCR, cp4baCR, cp4ba, WorkflowData, ContentData, scriptData (case-insensitive)"
            exit 1
            ;;
    esac
done

# cp4ba includes cluster collection only when the user is cluster-admin. An explicit
# "cluster" module (RUN_CLUSTER already 1) is not affected and always runs.
if [ "$CP4BA_ALIAS" -eq 1 ] && [ "$RUN_CLUSTER" -eq 0 ]; then
    CP4BA_EXE=""
    if command -v oc > /dev/null 2>&1; then
        CP4BA_EXE=oc
    elif command -v kubectl > /dev/null 2>&1; then
        CP4BA_EXE=kubectl
    fi
    if [ -n "$CP4BA_EXE" ] && $CP4BA_EXE auth can-i describe nodes &>/dev/null; then
        RUN_CLUSTER=1
    else
        CP4BA_CLUSTER_NOTE="[cp4ba] Skipping cluster collection (cluster-admin not detected)"
    fi
fi

# Modules that collect namespace-scoped data need at least one namespace
NEEDS_NAMESPACE=0
if [ "$RUN_NSRESOURCES" -eq 1 ] || [ "$RUN_CPFSCR" -eq 1 ] || [ "$RUN_CP4BACR" -eq 1 ] \
   || [ "$RUN_WORKFLOWDATA" -eq 1 ] || [ "$RUN_CONTENTDATA" -eq 1 ]; then
    NEEDS_NAMESPACE=1
fi

# If namespace not provided, try to get from current context
# Check oc first (OpenShift), then kubectl (Kubernetes)
if [ -z "$namespaces" ]; then
    namespaces=$(oc project -q 2>/dev/null || true)
    if [ -z "$namespaces" ]; then
        namespaces=$(kubectl config view --minify --output 'jsonpath={..namespace}' 2>/dev/null || true)
    fi
fi

# Validate namespace requirement for NSresources, cpfsCR, cp4baCR, cp4ba, WorkflowData, and ContentData modes
if [ "$NEEDS_NAMESPACE" -eq 1 ] && [ -z "$namespaces" ]; then
    echo "ERROR: Namespace is required for NSresources, cpfsCR, cp4baCR, cp4ba, WorkflowData, and ContentData modes"
    echo "No namespace specified and no current namespace context found"
    echo "Please specify namespace with -n option or set your oc/kubectl context"
    echo "Example: ./mustgather.sh -m NSresources -n ibm-common-services"
    echo "Example: ./mustgather.sh -m cpfsCR -n ibm-common-services"
    echo "Example: ./mustgather.sh -m cp4baCR -n cp4ba"
    echo "Example: ./mustgather.sh -m cp4ba -n cp4ba"
    echo "Example: ./mustgather.sh -m WorkflowData -n cp4ba"
    echo "Example: ./mustgather.sh -m ContentData -n cp4ba"
    exit 1
fi

# Validate namespace format if specified (RFC 1123 DNS label: 1-63 chars, lowercase alphanumeric or hyphens)
if [ -n "$namespaces" ]; then
    IFS=',' read -ra NS_VALIDATE_ARRAY <<< "$namespaces"
    for ns in "${NS_VALIDATE_ARRAY[@]}"; do
        if [[ ! "$ns" =~ ^[a-z0-9]([-a-z0-9]*[a-z0-9])?$ ]] || [ ${#ns} -gt 63 ]; then
            echo "ERROR: Invalid namespace format: '$ns'"
            echo "Namespace names must consist of lower case alphanumeric characters or '-', and must start and end with an alphanumeric character (1-63 characters)."
            exit 1
        fi
    done
fi

# Early authentication and namespace authorization check when namespace modules are selected
if [ "$NEEDS_NAMESPACE" -eq 1 ]; then
    EARLY_CLI=""
    if command -v oc > /dev/null 2>&1; then
        EARLY_CLI=oc
    elif command -v kubectl > /dev/null 2>&1; then
        EARLY_CLI=kubectl
    fi

    if [ -n "$EARLY_CLI" ]; then
        IFS=',' read -ra NS_CHECK_ARRAY <<< "$namespaces"
        for ns in "${NS_CHECK_ARRAY[@]}"; do
            if ! $EARLY_CLI auth can-i get pods -n "$ns" &>/dev/null; then
                echo "ERROR: You do not have permission to access pods on the namespace: $ns (or namespace does not exist)"
                echo "You need at least namespace-admin or view permissions"
                exit 1
            fi
            # Confirm the namespace exists. Only fail on an explicit NotFound so users
            # without permission to read namespace objects are not blocked.
            NS_GET_OUTPUT=$($EARLY_CLI get namespace "$ns" -o name 2>&1) || true
            if [[ "$NS_GET_OUTPUT" == *"NotFound"* || "$NS_GET_OUTPUT" == *"not found"* ]]; then
                echo "ERROR: Namespace does not exist: $ns"
                echo "Verify the namespace name with: $EARLY_CLI get namespaces"
                exit 1
            fi
        done
    fi
fi

# Normalize output directory
if [[ "$output_dir" != /* ]]; then
    # Remove leading ./ if present
    output_dir="${output_dir#./}"
    # If output_dir is now empty or just ".", use pwd directly
    if [ -z "$output_dir" ] || [ "$output_dir" = "." ]; then
        output_dir=$(pwd)
    else
        output_dir=$(pwd)/${output_dir}
    fi
fi
# Remove any /./ sequences from the path
output_dir=$(echo "${output_dir}" | sed 's#/\./#/#g')
# Also remove any trailing slashes
output_dir="${output_dir%/}"

# Create timestamped collection directory
CURRENT_DATE=`date "+%Y%m%d%H%M%S"`
COLLECTION_DIR="${output_dir}/must-gather-${CURRENT_DATE}"
mkdir -p "${COLLECTION_DIR}"

# Create log file in collection directory
LOG_FILE="${COLLECTION_DIR}/collection.log"
# Create the file now so log() captures the banner and early messages
: > "${LOG_FILE}"

# Function to print to both console and log file
log() {
    echo "$@"
    # Only write to log file if it still exists (before tarball cleanup)
    if [ -f "${LOG_FILE}" ]; then
        echo "$@" >> "${LOG_FILE}"
    fi
}

log "=========================================="
log "Must-Gather Collection"
log "=========================================="
log "Modules: $modules"
log "Namespaces: ${namespaces:-N/A}"
log "Output: ${COLLECTION_DIR}"
log "No Logs: $( [ "$nologs" -eq 1 ] && echo 'yes' || echo 'no' )"
log "Start Time: $(date '+%Y-%m-%d %H:%M:%S')"
log "=========================================="
log ""

# Build optional -nologs flag to forward to child scripts
NOLOGS_FLAG=""
[ "$nologs" -eq 1 ] && NOLOGS_FLAG="-nologs"

# Run a per-namespace gather script once for every requested namespace.
# Usage: run_for_namespaces <script-name> <description> [extra args...]
run_for_namespaces() {
    local script="$1" desc="$2"
    shift 2
    local ns_array ns
    log "[$(date '+%Y-%m-%d %H:%M:%S')] Collecting ${desc}..."
    IFS=',' read -ra ns_array <<< "$namespaces"
    for ns in "${ns_array[@]}"; do
        log "  [$(date '+%Y-%m-%d %H:%M:%S')] Processing namespace: $ns"
        "${SCRIPT_DIR}/${script}" "$ns" -o "${COLLECTION_DIR}" "$@" 2>&1 | tee -a "${LOG_FILE}"
        if [ ${PIPESTATUS[0]} -ne 0 ]; then
            log "ERROR: Failed to collect ${desc} for namespace: $ns"
            exit 1
        fi
        log "  [$(date '+%Y-%m-%d %H:%M:%S')] Namespace $ns collection complete"
        log "--- END OF GATHER ---"
        log ""
    done
}

# Execute the resolved modules once each, in a fixed order that does not depend on
# the order given with -m. NSresources runs last because it is the slowest.
if [ -n "$CP4BA_CLUSTER_NOTE" ]; then
    log "  [$(date '+%Y-%m-%d %H:%M:%S')] ${CP4BA_CLUSTER_NOTE}"
fi

if [ "$RUN_CLUSTER" -eq 1 ]; then
    log "[$(date '+%Y-%m-%d %H:%M:%S')] Collecting cluster resources..."
    "${SCRIPT_DIR}/gather_cluster.sh" -o "${COLLECTION_DIR}" ${NOLOGS_FLAG} 2>&1 | tee -a "${LOG_FILE}"
    if [ ${PIPESTATUS[0]} -ne 0 ]; then
        log "ERROR: Failed to collect cluster resources"
        exit 1
    fi
    log "[$(date '+%Y-%m-%d %H:%M:%S')] Cluster resources collection complete"
    log "--- END OF GATHER ---"
    log ""
fi

if [ "$RUN_CPFSCR" -eq 1 ]; then
    run_for_namespaces gather_cpfsCR.sh "CPFS resources"
fi

if [ "$RUN_CP4BACR" -eq 1 ]; then
    run_for_namespaces gather_cp4baCR.sh "CP4BA resources"
fi

if [ "$RUN_WORKFLOWDATA" -eq 1 ]; then
    run_for_namespaces gather_WorkflowData.sh "WorkflowData"
fi

if [ "$RUN_CONTENTDATA" -eq 1 ]; then
    run_for_namespaces gather_ContentData.sh "ContentData"
fi

if [ "$RUN_SCRIPTDATA" -eq 1 ]; then
    log "[$(date '+%Y-%m-%d %H:%M:%S')] Collecting script data..."
    "${SCRIPT_DIR}/gather_scriptData.sh" -o "${COLLECTION_DIR}" 2>&1 | tee -a "${LOG_FILE}"
    if [ ${PIPESTATUS[0]} -ne 0 ]; then
        log "ERROR: Failed to collect script data"
        exit 1
    fi
    log "[$(date '+%Y-%m-%d %H:%M:%S')] Script data collection complete"
    log "--- END OF GATHER ---"
    log ""
fi

# ${NOLOGS_FLAG} is intentionally unquoted so it expands to nothing when empty.
if [ "$RUN_NSRESOURCES" -eq 1 ]; then
    run_for_namespaces gather_NSresources.sh "namespace resources" ${NOLOGS_FLAG}
fi

log ""
log "=========================================="
log "Running health check..."
log "=========================================="
HEALTHCHECK_SCRIPT="$(cd "$(dirname "${0}")" && pwd)/healthcheck/healthcheck.sh"
if [ -f "${HEALTHCHECK_SCRIPT}" ]; then
    HC_OUTPUT="${COLLECTION_DIR}/healthcheck"
    "${HEALTHCHECK_SCRIPT}" -d "${COLLECTION_DIR}" -o "${HC_OUTPUT}" 2>&1 | tee -a "${LOG_FILE}"
    HC_EXIT=${PIPESTATUS[0]}
    if [ ${HC_EXIT} -eq 0 ]; then
        log "[$(date '+%Y-%m-%d %H:%M:%S')] Health check passed"
    elif [ ${HC_EXIT} -eq 1 ]; then
        log "[$(date '+%Y-%m-%d %H:%M:%S')] Health check completed with warnings"
    elif [ ${HC_EXIT} -eq 3 ]; then
        log "[$(date '+%Y-%m-%d %H:%M:%S')] INFO: No health check module data found, health check skipped"
    else
        log "[$(date '+%Y-%m-%d %H:%M:%S')] Health check completed with failures (see healthcheck/ reports)"
    fi
else
    log "[$(date '+%Y-%m-%d %H:%M:%S')] INFO: healthcheck script not found at ${HEALTHCHECK_SCRIPT}, health check skipped"
fi

log ""
log "=========================================="
log "Packaging collection..."
log "=========================================="

# Remove empty healthcheck directory before compression
if [ -d "${COLLECTION_DIR}/healthcheck" ] && [ -z "$(ls -A "${COLLECTION_DIR}/healthcheck" 2>/dev/null)" ]; then
    rmdir "${COLLECTION_DIR}/healthcheck" 2>/dev/null || rm -rf "${COLLECTION_DIR}/healthcheck" 2>/dev/null
fi

# Package the collection
cd "${output_dir}" || {
    log "ERROR: Failed to change to output directory: ${output_dir}"
    exit 1
}

TAR_FILE="must-gather-${CURRENT_DATE}.tar.gz"

# Check if collection directory exists
if [ ! -d "must-gather-${CURRENT_DATE}" ]; then
    log "ERROR: Collection directory not found: must-gather-${CURRENT_DATE}"
    exit 1
fi

# Create tarball with error output
log "Creating tarball: ${TAR_FILE}"
tar -czf "${TAR_FILE}" "must-gather-${CURRENT_DATE}" 2>&1 | tee -a "${LOG_FILE}"
TAR_EXIT_CODE=${PIPESTATUS[0]}

if [ ${TAR_EXIT_CODE} -ne 0 ]; then
    log "ERROR: tar command failed with exit code ${TAR_EXIT_CODE}"
    exit 1
fi

if [ -s "${TAR_FILE}" ]; then
    # Write final log entries before removing directory
    log ""
    log "=========================================="
    log "Tarball created successfully"
    log "End Time: $(date '+%Y-%m-%d %H:%M:%S')"
    log "=========================================="

    # Remove the uncompressed directory
    rm -rf "must-gather-${CURRENT_DATE}"

    # Print completion messages to console only (log file is now in tarball)
    echo ""
    echo "=========================================="
    echo "✓ COLLECTION COMPLETE"
    echo "=========================================="
    echo "Output: ${output_dir}/${TAR_FILE}"
    echo ""

    # Show size
    SIZE=$(du -h "${TAR_FILE}" | cut -f1)
    echo "Size: ${SIZE}"
    echo ""
    echo "Collection log saved in tarball at: must-gather-${CURRENT_DATE}/collection.log"
else
    log "ERROR: Tarball was created but is empty or missing"
    exit 1
fi
