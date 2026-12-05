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

# print the supplied text in red and write it to the log, note `printRed blah | printAndLog` will give formatting problems in the log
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
# CP4BA Custom Resources (excluding resources already in cpfsCR)
# Updated for CP4BA v25.0.1 operators
####################################################################################################
declare -a ALL_RESOURCES=(
    # Core CP4BA deployment CR (ibm-cp4a-operator)
    "icp4acluster"
    
    # Foundation CRs (icp4a-foundation-operator)
    "foundation"
    "foundationrequest"
    
    # Content CRs (ibm-content-operator)
    "content"
    "contentrequest"
	"fncmcluster"
	"ccxaiservice"
    
    # Insights Engine CRs (ibm-insights-engine-operator)
    "insightsengine"
    "insightsenginrequest"
    
    # Workflow Process Service CRs (ibm-cp4a-wfps-operator)
    "wfpsruntime"
    
    # Workflow CRs (ibm-workflow-operator)
    "workflowruntime"
    "businessautomationmachinelearning"
	"wfruntimemcpserver"
	"connectivitypack.icp4a.ibm.com"
	
	
    
    # Process Federation Server CRs (ibm-pfs-operator)
    "processfederationserver"
    "federatedsystem"
    
    # ODM CRs (ibm-odm-operator)
    "operationaldecisionmanager"
    "icp4aoperationaldecisionmanager"
    
    # ADS CRs (ibm-ads-operator)
    "icp4aautomationdecisionservice"
	
	#Reddis  
	"rediscp"

    
    # DPE CRs (ibm-dpe-operator)
    "documentprocessingengine"
    "icp4adocumentprocessingengine"
	
	# Process Mining (processmining-operator)
	"processmining"
	
	# RPA (ibm-rpa-operator) + MQ Reddis
	"roboticprocessautomation"
	"queuemanager"
	
	
)

####################################################################################################
# Check user input and system capabilities required to run
####################################################################################################
unset NAMESPACE
LOGDIR=""

NAMESPACE="${1}"
shift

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
LOGDIR=${LOGDIR}/${NAMESPACE}/cp4baCR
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
echo "Storing diagnostics data in ${LOGDIR}"
mkdir -p "${LOGDIR}"

####################################################################################################
# Setup script variables and detect OpenShift-specific resources
####################################################################################################
RESOURCES=("${ALL_RESOURCES[@]}")

# Detect if this is OpenShift by checking for OpenShift-specific API resources
# Default to 0 (Kubernetes) if IS_OPENSHIFT is not set
IS_OPENSHIFT=${IS_OPENSHIFT:-0}
if [ "${IS_OPENSHIFT}" -eq 1 ]; then
    echo "Detected OpenShift environment - will collect OCP-specific resources" | printAndLog
else
    echo "Detected Kubernetes environment - will skip OCP-specific resources" | printAndLog
fi

####################################################################################################
# Final steps before starting
####################################################################################################
echo "CP4BA diagnostics collection v${VERSION} started at ${CURRENT_DATE} on namespace: ${NAMESPACE}" | printAndLog

####################################################################################################
# Gathering helper functions
####################################################################################################

get_resources () {
    local NAMESPACE="${1}"

    for RESOURCE in ${RESOURCES[@]}; do
        RESOURCE_DIR="${LOGDIR}/${RESOURCE}"
        mkdir -p "${RESOURCE_DIR}"

        # Log the names of all the specified resources
        ${EXE} get "${RESOURCE}" -n "${NAMESPACE}" -o wide > "${RESOURCE_DIR}/${RESOURCE}-get.log" 2>/dev/null

        ITEM_NAMES=$(${EXE} get ${RESOURCE} -n ${NAMESPACE} --no-headers -o custom-columns=":metadata.name" | cleanOutput)

        # Check if any resources were found
        RESOURCE_COUNT=0
        for ITEM_NAME in ${ITEM_NAMES[@]}; do
            get_resource_by_name "${RESOURCE}" "${ITEM_NAME}" "${NAMESPACE}" "${RESOURCE_DIR}"
            RESOURCE_COUNT=$((RESOURCE_COUNT + 1))
        done

        # If no resources were found, print message and remove the empty directory
        if [ ${RESOURCE_COUNT} -eq 0 ]; then
            echo "  No ${RESOURCE} found in namespace: ${NAMESPACE}" | printAndLog
            rm -rf "${RESOURCE_DIR}"
        fi
    done
}

get_resource_by_name () {
    RESOURCE=${1}
    ITEM_NAME=${2}
    NAMESPACE=${3}
    RESOURCE_DIR=${4}

    echo -n " Gathering diagnostics for ${RESOURCE}: ${ITEM_NAME}" | printAndLog
    mkdir -p ${RESOURCE_DIR}/${ITEM_NAME}
    
    ${EXE} describe "${RESOURCE}" "${ITEM_NAME}" -n "${NAMESPACE}" > "${RESOURCE_DIR}/${ITEM_NAME}/describe.yaml"
    ${EXE} get "${RESOURCE}" "${ITEM_NAME}" -n "${NAMESPACE}" -o yaml > "${RESOURCE_DIR}/${ITEM_NAME}/${ITEM_NAME}.yaml"
    printDoneAndLog
}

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
        ${EXE} cp -n "${NAMESPACE}" "${POD_NAME}:${SOURCE_PATH}" "${DEST_DIR}/" 2>/dev/null
        if [ $? -eq 0 ]; then
            echo "${INDENT}  Successfully copied ${SOURCE_PATH}" | printAndLog
        else
            echo "${INDENT}  Warning: Failed to copy ${SOURCE_PATH}" | printAndLog
        fi
    else
        echo "${INDENT}  Path ${SOURCE_PATH} does not exist in pod" | printAndLog
    fi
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
# Gather ansible logs from operators
# Output path: <output>/<namespace>/ansible-logs/<operator name>/<log data>
####################################################################################################
get_ansible_logs () {
    local ANSIBLE_LOGDIR="${LOGDIR%/cp4baCR}/ansible-logs"
    local OPERATORS=("cp4a-operator" "content-operator" "zen-operator" "insights-engine-operator" "foundation-operator")

    for OPERATOR in "${OPERATORS[@]}"; do
        echo "Checking for ${OPERATOR} pods..." | printAndLog
        local OPERATOR_POD=$(get_first_running_pod "${OPERATOR}")

        if [ -n "${OPERATOR_POD}" ]; then
            echo "  Found ${OPERATOR} pod: ${OPERATOR_POD}" | printAndLog
            local OPERATOR_DIR="${ANSIBLE_LOGDIR}/${OPERATOR}"
            mkdir -p "${OPERATOR_DIR}"

            # Ansible Runner hierarchy (EmptyDir runtime) - copy full runner path
            copy_files_from_pod "${OPERATOR_POD}" "/tmp/ansible-operator/runner" "${OPERATOR_DIR}" "    "

            printDoneAndLog
        else
            echo "  No ${OPERATOR} pods found" | printAndLog
        fi
    done

    # Sanitise - remove empty files and directories in the ansible-logs tree
    if [ -d "${ANSIBLE_LOGDIR}" ]; then
        find "${ANSIBLE_LOGDIR}" -type f -empty -delete
        find "${ANSIBLE_LOGDIR}" -type d -empty -delete
    fi
}

####################################################################################################
# Gather CP4BA resources
####################################################################################################
echo "Gathering CP4BA resources" | printAndLog
get_resources ${NAMESPACE}

echo "Gathering operator ansible logs" | printAndLog
get_ansible_logs


# NOTE: Cluster-level resources (catalogsources, nodes, storageclasses, etc.)
# and operations (all-namespace events, node logs, resource usage)
# have been moved to the 'cluster' mode. Use './mustgather.sh -m cluster' to collect them.

####################################################################################################
# Gathering finished package and finish
####################################################################################################

echo ""

# Sanitise - remove empty files and directories
find "${LOGDIR}" -type f -empty -delete
find "${LOGDIR}" -mindepth 1 -type d -empty -delete

# If nothing other than output.log was collected, remove the directory entirely.
# Print to the terminal only, as logging would recreate output.log.
if [ -z "$(find "${LOGDIR}" -mindepth 1 ! -path "${LOGDIR}/output.log" -print | head -1)" ]; then
    printYellow "No CP4BA resources found in namespace ${NAMESPACE} - removing empty output directory ${LOGDIR}"
    rm -rf "${LOGDIR}"
else
    printGreenAndLog "COMPLETE - Results are in ${LOGDIR}"
fi