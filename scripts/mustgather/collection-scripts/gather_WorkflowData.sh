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
LOGDIR=${LOGDIR}/${NAMESPACE}/WorkflowData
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
echo "Storing WorkflowData data in ${LOGDIR}"
mkdir -p "${LOGDIR}"

####################################################################################################
# Final steps before starting
####################################################################################################
echo "WorkflowData collection v${VERSION} started at ${CURRENT_DATE} on namespace: ${NAMESPACE}" | printAndLog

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
# Gather WorkflowData
####################################################################################################
echo "Gathering WorkflowData from namespace: ${NAMESPACE}" | printAndLog

# Check for bastudio-deployment pods
echo "Checking for bastudio-deployment pods..." | printAndLog
BASTUDIO_POD=$(get_first_running_pod "bastudio-deployment")

if [ -n "${BASTUDIO_POD}" ]; then
    echo "  Found bastudio-deployment pod: ${BASTUDIO_POD}" | printAndLog
    SHARED_DIR="${LOGDIR}/shared-BAS-AAE-RR"
    mkdir -p "${SHARED_DIR}"
    
    # Copy /logs/application directly to shared directory
    copy_files_from_pod "${BASTUDIO_POD}" "/logs/application" "${SHARED_DIR}" "    "
    
    # Copy /opt/ibm/wlp/output/defaultServer/dump to BASdumps subdirectory
    copy_files_from_pod "${BASTUDIO_POD}" "/opt/ibm/wlp/output/defaultServer/dump" "${SHARED_DIR}/BASdumps" "    "
    
    printDoneAndLog
else
    echo "  No bastudio-deployment pods found" | printAndLog
    
    # Check for dba-rr pods
    echo "Checking for dba-rr pods..." | printAndLog
    DBA_RR_POD=$(get_first_running_pod "dba-rr")
    
    if [ -n "${DBA_RR_POD}" ]; then
        echo "  Found dba-rr pod: ${DBA_RR_POD}" | printAndLog
        SHARED_DIR="${LOGDIR}/shared-BAS-AAE-RR"
        mkdir -p "${SHARED_DIR}"
        
        # Copy /logs/application directly to shared directory
        copy_files_from_pod "${DBA_RR_POD}" "/logs/application" "${SHARED_DIR}" "    "
        
        printDoneAndLog
    else
        echo "  No dba-rr pods found" | printAndLog
        
        # Check for ae-deployment pods
        echo "Checking for ae-deployment pods..." | printAndLog
        AE_POD=$(get_first_running_pod "ae-deployment")
        
        if [ -n "${AE_POD}" ]; then
            echo "  Found ae-deployment pod: ${AE_POD}" | printAndLog
            SHARED_DIR="${LOGDIR}/shared-BAS-AAE-RR"
            mkdir -p "${SHARED_DIR}"
            
            # Copy /logs/application directly to shared directory
            copy_files_from_pod "${AE_POD}" "/logs/application" "${SHARED_DIR}" "    "
            
            printDoneAndLog
        else
            echo "  No ae-deployment pods found" | printAndLog
        fi
    fi
fi

# Check for baw-server pods (collect from each unique deployment/statefulset)
echo "Checking for baw-server pods..." | printAndLog
BAW_SERVER_OWNERS=$(get_unique_owners "baw-server")

if [ -n "${BAW_SERVER_OWNERS}" ]; then
    for OWNER in ${BAW_SERVER_OWNERS}; do
        BAW_SERVER_POD=$(get_first_running_pod "${OWNER}")
        
        if [ -n "${BAW_SERVER_POD}" ]; then
            echo "  Found baw-server pod: ${BAW_SERVER_POD} (owner: ${OWNER})" | printAndLog
            OWNER_DIR="${LOGDIR}/${OWNER}"
            mkdir -p "${OWNER_DIR}"
            
            # Copy /opt/ibm/wlp/output/defaultServer/dump
            copy_files_from_pod "${BAW_SERVER_POD}" "/opt/ibm/wlp/output/defaultServer/dump" "${OWNER_DIR}" "    "
            
            # Copy /logs/application/
            copy_files_from_pod "${BAW_SERVER_POD}" "/logs/application" "${OWNER_DIR}" "    "
            
            printDoneAndLog
        fi
    done
else
    echo "  No baw-server pods found" | printAndLog
fi

# Check for wfps-runtime-server pods (collect from each unique deployment/statefulset)
echo "Checking for wfps-runtime-server pods..." | printAndLog
WFPS_OWNERS=$(get_unique_owners "wfps-runtime-server")

if [ -n "${WFPS_OWNERS}" ]; then
    for OWNER in ${WFPS_OWNERS}; do
        WFPS_POD=$(get_first_running_pod "${OWNER}")
        
        if [ -n "${WFPS_POD}" ]; then
            echo "  Found wfps-runtime-server pod: ${WFPS_POD} (owner: ${OWNER})" | printAndLog
            OWNER_DIR="${LOGDIR}/${OWNER}"
            mkdir -p "${OWNER_DIR}"
            
            # Copy /opt/ibm/wlp/output/defaultServer/dump
            copy_files_from_pod "${WFPS_POD}" "/opt/ibm/wlp/output/defaultServer/dump" "${OWNER_DIR}" "    "
            
            # Copy /logs/application/
            copy_files_from_pod "${WFPS_POD}" "/logs/application" "${OWNER_DIR}" "    "
            
            printDoneAndLog
        fi
    done
else
    echo "  No wfps-runtime-server pods found" | printAndLog
fi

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
    printYellow "No WorkflowData found in namespace ${NAMESPACE} - removing empty output directory ${LOGDIR}"
    rm -rf "${LOGDIR}"
else
    printGreenAndLog "COMPLETE - Results are in ${LOGDIR}"
fi

# Made with Bob
