#!/usr/bin/env bash
########################################################### {COPYRIGHT-TOP} ####
# Licensed Materials - Property of IBM
# 5900-AEO
#
# Copyright IBM Corp. 2020, 2021. All Rights Reserved.
#
# US Government Users Restricted Rights - Use, duplication, or
# disclosure restricted by GSA ADP Schedule Contract with IBM Corp.
########################################################### {COPYRIGHT-END} ####
PROGRAM_NAME="${0}"
VERSION="1.0.0"
CURRENT_DATE=`date "+%Y%m%d%H%M%S"`

# prints the incoming to the terminal and writes it to the output.log
printAndLog () {
    tee -a "${LOGDIR}/output.log"
}

# only print valid printable characters
cleanOutput () {
    tr -cd '\11\12\15\40-\176'
}

TPUT_PRESENCE=$(command -v tput > /dev/null; echo ${?})

# print the supplied text in red by setting the forground colour to red then unsetting it
printRed () {
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 1
    echo "${@}"
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0
}

# print the supplied text in green
printGreen () {
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 2
    echo "${@}"
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0
}

# print the supplied text in yellow
printYellow () {
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 3
    echo "${@}"
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0
}

# print the supplied text in red and write it to the log
printRedAndLog () {
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 1
    echo "${@}" | printAndLog
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0
}

# print the supplied text in green and write it to the log
printGreenAndLog () {
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 2
    echo "${@}" | printAndLog
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0
}

# print the supplied text in yellow and write it to the log
printYellowAndLog () {
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput setaf 3
    echo "${@}" | printAndLog
    [ "${TPUT_PRESENCE}" -eq 0 ] && tput sgr0
}

# print the standard green done message
printDone () {
    printGreen "    [DONE]"
}

# print the standard green done message and write it to the log
printDoneAndLog () {
    printGreenAndLog "    [DONE]"
}

####################################################################################################
# Check user input and system capabilities required to run
####################################################################################################
unset NAMESPACE
LOGDIR=""

NAMESPACE="${1}"
shift

# Early check: Determine which CLI to use (suppress all errors)
EARLY_EXE=""
if command -v oc > /dev/null 2>&1; then
    EARLY_EXE=oc
elif command -v kubectl > /dev/null 2>&1; then
    EARLY_EXE=kubectl
fi

# Early authentication check (ALWAYS check, regardless of bundled mode)
if [ -n "$EARLY_EXE" ]; then
    $EARLY_EXE auth can-i get pods 2>/dev/null >/dev/null
    if [ $? -ne 0 ]; then
        echo "ERROR: You must be logged in to the cluster"
        if [ "$EARLY_EXE" == "oc" ]; then
            echo "Please run: oc login <cluster-url>"
        else
            echo "Please ensure your kubeconfig is configured: kubectl config view"
        fi
        exit 1
    fi
fi

# Read in the required namespace parameter
while [ "${#}" -gt 0 ]; do
    arg="${1}"
    case "${1}" in
        -*"="*) shift; set - "${arg%%=*}" "${arg#*=}" "${@}"; continue;;
        -o) shift; LOGDIR="${1}";;
        *) break;;
    esac
    shift
done

# Check to see if the log output directory can be created
if [[ "$LOGDIR" != /* ]]; then
    # Normalize relative path by removing leading ./
    LOGDIR="${LOGDIR#./}"
    LOGDIR=$(pwd)/${LOGDIR}
fi
LOGDIR=${LOGDIR}/${NAMESPACE}/ContentData
# Normalize the path to remove any /./ sequences
LOGDIR=$(echo "${LOGDIR}" | sed 's#/\./#/#g')
if [ -d "${LOGDIR}" ]; then
    printYellow "The output directory \"${LOGDIR}\" already exists!"
    printYellow "Continuing with existing directory to allow multiple collection modes..."
fi

# Check to see if kubectl or oc is available, prefer oc over kubectl
echo -n "Checking for presence of kubectl or oc"
OC_PRESENCE=$(command -v oc > /dev/null; echo ${?})
KUBECTL_PRESENCE=$(command -v kubectl > /dev/null; echo ${?})

if [ "${OC_PRESENCE}" -eq 0 ]; then
    EXE=oc
    IS_OPENSHIFT=1
    echo " (found oc - OpenShift environment)"
elif [ "${KUBECTL_PRESENCE}" -eq 0 ]; then
    EXE=kubectl
    IS_OPENSHIFT=0
    echo " (found kubectl - Kubernetes environment)"
else
    printRed 'You must have kubectl or oc installed to run diagnostics'
    exit 1
fi

# Check that the user is logged in
echo -n "Checking user context"
${EXE} auth can-i get pods &> /dev/null
USER_CONTEXT=$(echo ${?})
if [ "${USER_CONTEXT}" -ne 0 ]; then
    printRed 'You must be logged in to the cluster'
    if [ "${IS_OPENSHIFT}" -eq 1 ]; then
        printRed 'Please run: oc login <cluster-url>'
    else
        printRed 'Please ensure your kubeconfig is configured: kubectl config view'
    fi
    exit 1
fi
printDone

# Check that the user has at least namespace-level permissions
echo -n "Checking namespace authorization"
${EXE} auth can-i get pods -n ${NAMESPACE} &> /dev/null
AUTHORIZED=$(echo ${?})
if [ "${AUTHORIZED}" -ne 0 ]; then
    printRed "You do not have permission to access namespace: ${NAMESPACE}"
    printRed 'You need at least namespace-admin or view permissions'
    exit 1
fi
printDone

# make the output directory so we can start storing information using printAndLog
echo "Storing ContentData data in ${LOGDIR}"
mkdir -p "${LOGDIR}"

####################################################################################################
# Final steps before starting
####################################################################################################
echo "ContentData collection v${VERSION} started at ${CURRENT_DATE} on namespace: ${NAMESPACE}" | printAndLog

####################################################################################################
# Helper function to copy files from pod
####################################################################################################
copy_files_from_pod () {
    local POD_NAME="${1}"
    local SOURCE_PATH="${2}"
    local DEST_DIR="${3}"
    local INDENT="${4}"

    echo "${INDENT}Copying ${SOURCE_PATH} from pod ${POD_NAME}" | printAndLog

    # Create destination directory
    mkdir -p "${DEST_DIR}"

    # Check if source path exists in pod
    ${EXE} exec -n "${NAMESPACE}" "${POD_NAME}" -- test -e "${SOURCE_PATH}" 2>/dev/null
    if [ $? -eq 0 ]; then
        # Check if it's a directory or file
        ${EXE} exec -n "${NAMESPACE}" "${POD_NAME}" -- test -d "${SOURCE_PATH}" 2>/dev/null
        if [ $? -eq 0 ]; then
            # It's a directory - copy recursively
            ${EXE} cp -n "${NAMESPACE}" "${POD_NAME}:${SOURCE_PATH}" "${DEST_DIR}/" 2>/dev/null
            if [ $? -eq 0 ]; then
                echo "${INDENT}  Successfully copied directory ${SOURCE_PATH}" | printAndLog
            else
                echo "${INDENT}  Warning: Failed to copy directory ${SOURCE_PATH}" | printAndLog
            fi
        else
            # It's a file - copy it
            ${EXE} cp -n "${NAMESPACE}" "${POD_NAME}:${SOURCE_PATH}" "${DEST_DIR}/" 2>/dev/null
            if [ $? -eq 0 ]; then
                echo "${INDENT}  Successfully copied file ${SOURCE_PATH}" | printAndLog
            else
                echo "${INDENT}  Warning: Failed to copy file ${SOURCE_PATH}" | printAndLog
            fi
        fi
    else
        echo "${INDENT}  Path ${SOURCE_PATH} does not exist in pod" | printAndLog
    fi
}


####################################################################################################
# Helper function to copy matching files without tar
####################################################################################################

copy_matching_files_without_tar () {

  local POD_NAME="${1}"
  local SOURCE_DIR="${2}"
  local FILE_PATTERN="${3}"
  local DEST_DIR="${4}"
  local INDENT="${5}"
  local RECURSIVE="${6}"

  mkdir -p "${DEST_DIR}"

  echo "${INDENT}Copying ${FILE_PATTERN} from ${SOURCE_DIR} in pod ${POD_NAME}" | printAndLog

  if [ "${RECURSIVE}" = "recursive" ]; then
    FIND_CMD="find '${SOURCE_DIR}' -type f -name '${FILE_PATTERN}'"
  else
    FIND_CMD="find '${SOURCE_DIR}' -maxdepth 1 -type f -name '${FILE_PATTERN}'"
  fi

  FILES=$(
    ${EXE} exec -n "${NAMESPACE}" "${POD_NAME}" -- sh -c "${FIND_CMD}" \
      2>/dev/null | cleanOutput
  )

  if [ -z "${FILES}" ]; then
    echo "${INDENT} No matching files found" | printAndLog
    return
  fi

  for FILE in ${FILES}; do

    RELATIVE_PATH=$(echo "${FILE}" | sed "s#^${SOURCE_DIR}/##")

    TARGET_DIR="${DEST_DIR}/$(dirname "${RELATIVE_PATH}")"

    mkdir -p "${TARGET_DIR}"

    ${EXE} exec -n "${NAMESPACE}" "${POD_NAME}" -- cat "${FILE}" \
      > "${TARGET_DIR}/$(basename "${FILE}")" 2>/dev/null

    if [ $? -eq 0 ]; then
      echo "${INDENT} Successfully copied ${FILE}" | printAndLog
    else
      rm -f "${TARGET_DIR}/$(basename "${FILE}")"
      echo "${INDENT} Warning: Failed to copy ${FILE}" | printAndLog
    fi

  done
}

collect_mcp_server () {

  local DEPLOYMENT_NAME="${1}"

  echo "Checking for ${DEPLOYMENT_NAME} pods..." | printAndLog

  OWNERS=$(get_unique_owners "${DEPLOYMENT_NAME}")

  if [ -n "${OWNERS}" ]; then

    for OWNER in ${OWNERS}; do

      MCP_POD=$(get_first_running_pod "${OWNER}")

      if [ -n "${MCP_POD}" ]; then

        echo " Found ${DEPLOYMENT_NAME} pod: ${MCP_POD} (owner: ${OWNER})" | printAndLog

        MCP_DIR="${LOGDIR}/${OWNER}"

        copy_matching_files_without_tar \
            "${MCP_POD}" \
            "/app/ccx_mcp_server" \
            "version.json" \
            "${MCP_DIR}/version" \
            " " 
  
        copy_matching_files_without_tar \
          "${MCP_POD}" \
          "/app/logs" \
          "*.log" \
          "${MCP_DIR}/logs" \
          " " \
          "recursive"

        printDoneAndLog

      fi

    done

  else

    echo " No ${DEPLOYMENT_NAME} pods found" | printAndLog

  fi
}
####################################################################################################
# Helper function to get unique owner names (deployments or statefulsets) from pods
####################################################################################################
get_unique_owners () {
    local POD_PATTERN="${1}"

    # Get all pods matching the pattern
    local PODS=$(${EXE} get pods -n "${NAMESPACE}" --no-headers -o custom-columns=":metadata.name" 2>/dev/null | grep "${POD_PATTERN}" | cleanOutput)

    # Extract unique owner names
    local OWNERS=""
    for POD in ${PODS}; do
        # Get the owner reference kind and name
        local OWNER_KIND=$(${EXE} get pod "${POD}" -n "${NAMESPACE}" -o jsonpath='{.metadata.ownerReferences[0].kind}' 2>/dev/null | cleanOutput)
        local OWNER=$(${EXE} get pod "${POD}" -n "${NAMESPACE}" -o jsonpath='{.metadata.ownerReferences[0].name}' 2>/dev/null | cleanOutput)

        if [ "${OWNER_KIND}" == "ReplicaSet" ]; then
            # Strip the ReplicaSet hash suffix to get the Deployment name
            OWNER=$(echo "${OWNER}" | sed 's/-[^-]*$//')
        elif [ -z "${OWNER}" ]; then
            # If no owner reference, try to extract from pod name
            if [[ "${POD}" =~ -[0-9]+$ ]]; then
                # Looks like a statefulset (ends with -0, -1, etc.)
                OWNER=$(echo "${POD}" | sed 's/-[0-9]*$//')
            else
                # Looks like a deployment (has replicaset hash and pod hash)
                OWNER=$(echo "${POD}" | sed 's/-[^-]*-[^-]*$//')
            fi
        fi

        # Add to list if not already present
        if [ -n "${OWNER}" ] && [[ ! " ${OWNERS} " =~ " ${OWNER} " ]]; then
            OWNERS="${OWNERS} ${OWNER}"
        fi
    done

    echo "${OWNERS}"
}

####################################################################################################
# Helper function to get first running pod for an owner pattern
####################################################################################################
get_first_running_pod () {
    local OWNER_PATTERN="${1}"

    # Get first running pod matching the pattern
    local POD=$(${EXE} get pods -n "${NAMESPACE}" --field-selector=status.phase=Running --no-headers -o custom-columns=":metadata.name" 2>/dev/null | grep "${OWNER_PATTERN}" | head -1 | cleanOutput)

    echo "${POD}"
}

####################################################################################################
# Gather ContentData
####################################################################################################
echo "Gathering ContentData from namespace: ${NAMESPACE}" | printAndLog

# ---------------------------------------------------------------------------
# Content Platform Engine (CPE)
# ---------------------------------------------------------------------------
echo "Checking for cpe-deploy pods..." | printAndLog
CPE_OWNERS=$(get_unique_owners "cpe-deploy")

if [ -n "${CPE_OWNERS}" ]; then
    for OWNER in ${CPE_OWNERS}; do
        CPE_POD=$(get_first_running_pod "${OWNER}")

        if [ -n "${CPE_POD}" ]; then
            echo "  Found cpe-deploy pod: ${CPE_POD} (owner: ${OWNER})" | printAndLog

            # Liberty server logs (PVC: cpe-logstore)
            copy_files_from_pod "${CPE_POD}" "/opt/ibm/wlp/usr/servers/defaultServer/logs" "${LOGDIR}/${OWNER}/wlp-logs" "    "

            # CE/PE engine logs (PVC: cpe-fnlogstore)
            copy_files_from_pod "${CPE_POD}" "/opt/ibm/wlp/usr/servers/defaultServer/FileNet" "${LOGDIR}/${OWNER}/FileNet" "    "

            # Remove large non-log directories from each CPE server folder under FileNet
            find "${LOGDIR}/${OWNER}/FileNet" -mindepth 2 -maxdepth 2 -type d \( -name "content" -o -name "GCD" -o -name "INSO" \) -exec rm -rf {} + 2>/dev/null

            printDoneAndLog
        fi
    done
else
    echo "  No cpe-deploy pods found" | printAndLog
fi

# ---------------------------------------------------------------------------
# Business Automation Navigator (ICN)
# ---------------------------------------------------------------------------
echo "Checking for navigator-deploy pods..." | printAndLog
ICN_OWNERS=$(get_unique_owners "navigator-deploy")

if [ -n "${ICN_OWNERS}" ]; then
    for OWNER in ${ICN_OWNERS}; do
        ICN_POD=$(get_first_running_pod "${OWNER}")

        if [ -n "${ICN_POD}" ]; then
            echo "  Found navigator-deploy pod: ${ICN_POD} (owner: ${OWNER})" | printAndLog

            # Liberty server logs (PVC: icn-logstore)
            copy_files_from_pod "${ICN_POD}" "/opt/ibm/wlp/usr/servers/defaultServer/logs" "${LOGDIR}/${OWNER}/wlp-logs" "    "

            # Daeja ViewOne viewer logs (PVC: icn-vw-logstore)
            copy_files_from_pod "${ICN_POD}" "/opt/ibm/viewerconfig/logs" "${LOGDIR}/${OWNER}/viewerconfig-logs" "    "

            printDoneAndLog
        fi
    done
else
    echo "  No navigator-deploy pods found" | printAndLog
fi

# ---------------------------------------------------------------------------
# Content Search Services (CSS)
# ---------------------------------------------------------------------------
echo "Checking for css-deploy pods..." | printAndLog
CSS_OWNERS=$(get_unique_owners "css-deploy")

if [ -n "${CSS_OWNERS}" ]; then
    for OWNER in ${CSS_OWNERS}; do
        CSS_POD=$(get_first_running_pod "${OWNER}")

        if [ -n "${CSS_POD}" ]; then
            echo "  Found css-deploy pod: ${CSS_POD} (owner: ${OWNER})" | printAndLog

            # CSS server logs (PVC: css-logstore)
            copy_files_from_pod "${CSS_POD}" "/opt/IBM/ContentSearchServices/CSS_Server/log" "${LOGDIR}/${OWNER}/css-logs" "    "

            printDoneAndLog
        fi
    done
else
    echo "  No css-deploy pods found" | printAndLog
fi

# ---------------------------------------------------------------------------
# Content Collector for SAP (ICCSAP)
# ---------------------------------------------------------------------------
echo "Checking for iccsap-deploy pods..." | printAndLog
ICCSAP_OWNERS=$(get_unique_owners "iccsap-deploy")

if [ -n "${ICCSAP_OWNERS}" ]; then
    for OWNER in ${ICCSAP_OWNERS}; do
        ICCSAP_POD=$(get_first_running_pod "${OWNER}")

        if [ -n "${ICCSAP_POD}" ]; then
            echo "  Found iccsap-deploy pod: ${ICCSAP_POD} (owner: ${OWNER})" | printAndLog

            # ICCSAP application logs (PVC: iccsap-logstore)
            copy_files_from_pod "${ICCSAP_POD}" "/opt/IBM/iccsap/logs" "${LOGDIR}/${OWNER}/iccsap-logs" "    "

            printDoneAndLog
        fi
    done
else
    echo "  No iccsap-deploy pods found" | printAndLog
fi

# ---------------------------------------------------------------------------
# IBM Enterprise Records (IER)
# ---------------------------------------------------------------------------
echo "Checking for ier-deploy pods..." | printAndLog
IER_OWNERS=$(get_unique_owners "ier-deploy")

if [ -n "${IER_OWNERS}" ]; then
    for OWNER in ${IER_OWNERS}; do
        IER_POD=$(get_first_running_pod "${OWNER}")

        if [ -n "${IER_POD}" ]; then
            echo "  Found ier-deploy pod: ${IER_POD} (owner: ${OWNER})" | printAndLog

            # Liberty server logs (PVC: ier-logstore)
            copy_files_from_pod "${IER_POD}" "/opt/ibm/wlp/usr/servers/defaultServer/logs" "${LOGDIR}/${OWNER}/wlp-logs" "    "

            printDoneAndLog
        fi
    done
else
    echo "  No ier-deploy pods found" | printAndLog
fi

# ---------------------------------------------------------------------------
# CCX Management Operator (CCXMO)
# ---------------------------------------------------------------------------
echo "Checking for ccxmo-deploy pods..." | printAndLog
CCXMO_OWNERS=$(get_unique_owners "ccxmo-deploy")

if [ -n "${CCXMO_OWNERS}" ]; then
    for OWNER in ${CCXMO_OWNERS}; do
        CCXMO_POD=$(get_first_running_pod "${OWNER}")

        if [ -n "${CCXMO_POD}" ]; then
            echo "  Found ccxmo-deploy pod: ${CCXMO_POD} (owner: ${OWNER})" | printAndLog

            # Liberty server logs (PVC: ccxmo-logstore)
            copy_files_from_pod "${CCXMO_POD}" "/opt/ibm/wlp/usr/servers/defaultServer/logs" "${LOGDIR}/${OWNER}/wlp-logs" "    "

            printDoneAndLog
        fi
    done
else
    echo "  No ccxmo-deploy pods found" | printAndLog
fi

# ---------------------------------------------------------------------------
# CMIS
# ---------------------------------------------------------------------------
echo "Checking for cmis-deploy pods..." | printAndLog
CMIS_OWNERS=$(get_unique_owners "cmis-deploy")

if [ -n "${CMIS_OWNERS}" ]; then
    for OWNER in ${CMIS_OWNERS}; do
        CMIS_POD=$(get_first_running_pod "${OWNER}")

        if [ -n "${CMIS_POD}" ]; then
            echo "  Found cmis-deploy pod: ${CMIS_POD} (owner: ${OWNER})" | printAndLog

            # Liberty server logs (PVC: cmis-logstore)
            copy_files_from_pod "${CMIS_POD}" "/opt/ibm/wlp/usr/servers/defaultServer/logs" "${LOGDIR}/${OWNER}/wlp-logs" "    "

            printDoneAndLog
        fi
    done
else
    echo "  No cmis-deploy pods found" | printAndLog
fi

# ---------------------------------------------------------------------------
# External Share (ES)
# ---------------------------------------------------------------------------
echo "Checking for es-deploy pods..." | printAndLog
ES_OWNERS=$(get_unique_owners "es-deploy")

if [ -n "${ES_OWNERS}" ]; then
    for OWNER in ${ES_OWNERS}; do
        ES_POD=$(get_first_running_pod "${OWNER}")

        if [ -n "${ES_POD}" ]; then
            echo "  Found es-deploy pod: ${ES_POD} (owner: ${OWNER})" | printAndLog

            # Liberty server logs (PVC: es-logstore)
            copy_files_from_pod "${ES_POD}" "/opt/ibm/wlp/usr/servers/defaultServer/logs" "${LOGDIR}/${OWNER}/wlp-logs" "    "

            printDoneAndLog
        fi
    done
else
    echo "  No es-deploy pods found" | printAndLog
fi

# ---------------------------------------------------------------------------
# GraphQL
# ---------------------------------------------------------------------------
echo "Checking for graphql-deploy pods..." | printAndLog
GRAPHQL_OWNERS=$(get_unique_owners "graphql-deploy")

if [ -n "${GRAPHQL_OWNERS}" ]; then
    for OWNER in ${GRAPHQL_OWNERS}; do
        GRAPHQL_POD=$(get_first_running_pod "${OWNER}")

        if [ -n "${GRAPHQL_POD}" ]; then
            echo "  Found graphql-deploy pod: ${GRAPHQL_POD} (owner: ${OWNER})" | printAndLog

            # Liberty server logs (PVC: graphql-logstore)
            copy_files_from_pod "${GRAPHQL_POD}" "/opt/ibm/wlp/usr/servers/defaultServer/logs" "${LOGDIR}/${OWNER}/wlp-logs" "    "

            printDoneAndLog
        fi
    done
else
    echo "  No graphql-deploy pods found" | printAndLog
fi

# ---------------------------------------------------------------------------
# Task Manager (TM)
# ---------------------------------------------------------------------------
echo "Checking for tm-deploy pods..." | printAndLog
TM_OWNERS=$(get_unique_owners "tm-deploy")

if [ -n "${TM_OWNERS}" ]; then
    for OWNER in ${TM_OWNERS}; do
        TM_POD=$(get_first_running_pod "${OWNER}")

        if [ -n "${TM_POD}" ]; then
            echo "  Found tm-deploy pod: ${TM_POD} (owner: ${OWNER})" | printAndLog

            # Liberty server logs (PVC: tm-logstore)
            copy_files_from_pod "${TM_POD}" "/opt/ibm/wlp/usr/servers/defaultServer/logs" "${LOGDIR}/${OWNER}/wlp-logs" "    "

            printDoneAndLog
        fi
    done
else
    echo "  No tm-deploy pods found" | printAndLog
fi


###############################################################################
# MCP Servers
###############################################################################

collect_mcp_server "ibm-core-mcp-server-deploy"

collect_mcp_server "ibm-guided-search-mcp-server-deploy"

collect_mcp_server "ibm-legal-hold-mcp-server-deploy"

collect_mcp_server "ibm-redaction-mcp-server-deploy"

###############################################################################
# Reasoning Service
###############################################################################

echo "Checking for reasoning-service-deploy pods..." | printAndLog

REASONING_OWNERS=$(get_unique_owners "reasoning-service-deploy")

if [ -n "${REASONING_OWNERS}" ]; then
  for OWNER in ${REASONING_OWNERS}; do

    REASONING_POD=$(get_first_running_pod "${OWNER}")

    if [ -n "${REASONING_POD}" ]; then

      echo " Found reasoning service pod: ${REASONING_POD} (owner: ${OWNER})" | printAndLog

      REASONING_DIR="${LOGDIR}/${OWNER}"

      # Version information
      copy_matching_files_without_tar \
        "${REASONING_POD}" \
        "/app/ccx_mcp_server" \
        "version.json" \
        "${REASONING_DIR}/version" \
        " "

      # JSON config
      copy_matching_files_without_tar \
        "${REASONING_POD}" \
        "/app/config" \
        "*.json" \
        "${REASONING_DIR}/config" \
        " "

      # TXT config
      copy_matching_files_without_tar \
        "${REASONING_POD}" \
        "/app/config" \
        "*.txt" \
        "${REASONING_DIR}/config" \
        " "

      # All log files under /app/logs
      copy_matching_files_without_tar \
        "${REASONING_POD}" \
        "/app/logs" \
        "*.log" \
        "${REASONING_DIR}/logs" \
        " " \
        "recursive"

      printDoneAndLog

    fi
  done
else
  echo " No reasoning-service-deploy pods found" | printAndLog
fi


# ---------------------------------------------------------------------------
# IBM Content Operator
# NOTE: Ansible log collection moved to gather_cp4baCR.sh (<namespace>/ansible-logs/content-operator)
# ---------------------------------------------------------------------------
# echo "Checking for ibm-content-operator pods..." | printAndLog
# CONTENT_OPERATOR_POD=$(get_first_running_pod "ibm-content-operator")
#
# if [ -n "${CONTENT_OPERATOR_POD}" ]; then
#     echo "  Found ibm-content-operator pod: ${CONTENT_OPERATOR_POD}" | printAndLog
#     OPERATOR_DIR="${LOGDIR}/ibm-content-operator"
#     mkdir -p "${OPERATOR_DIR}"
#
#     # Ansible Runner hierarchy (EmptyDir runtime) - copy full runner path
#     copy_files_from_pod "${CONTENT_OPERATOR_POD}" "/tmp/ansible-operator/runner" "${OPERATOR_DIR}/ansible-runner" "    "
#
#     printDoneAndLog
# else
#     echo "  No ibm-content-operator pods found" | printAndLog
# fi

####################################################################################################
# Gathering finished package and finish
####################################################################################################
echo ""

# Sanitise - remove empty files and directories
find "${LOGDIR}" -type f -empty -delete
find "${LOGDIR}" -type d -empty -delete

# If nothing other than output.log was collected, remove the directory entirely.
# Print to the terminal only, as logging would recreate output.log.
if [ ! -d "${LOGDIR}" ] || [ -z "$(find "${LOGDIR}" -mindepth 1 ! -path "${LOGDIR}/output.log" -print | head -1)" ]; then
    printYellow "No ContentData found in namespace ${NAMESPACE} - removing empty output directory ${LOGDIR}"
    rm -rf "${LOGDIR}"
else
    printGreenAndLog "COMPLETE - Results are in ${LOGDIR}"
fi

# Made with Bob
