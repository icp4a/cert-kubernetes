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
PRODUCT_NAME="cluster"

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
# Cluster-Level Resources (Require Cluster Admin)
####################################################################################################
declare -a CLUSTER_RESOURCES=(
    "clusterversion"
    "clusteroperator"
    "apiservice"
    "clusterissuer"
    "node"
    "persistentvolume"
    "storageclass"
    "mutatingwebhookconfiguration"
    "validatingwebhookconfiguration"
    "imagecontentsourcepolicy"
    "imagedigestmirrorset"
    "machineconfigpool"
)

####################################################################################################
# Check user input and system capabilities required to run
####################################################################################################
LOGDIR=""
NAMESPACES=""
NOLOGS=0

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

# Parse arguments
while [ "${#}" -gt 0 ]; do
    arg="${1}"
    case "${1}" in
        -*"="*) shift; set - "${arg%%=*}" "${arg#*=}" "${@}"; continue;;
        -o) shift; LOGDIR="${1}";;
        -n) shift; NAMESPACES="${1}";;
        -nologs) NOLOGS=1;;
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
LOGDIR=${LOGDIR}/cluster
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

# Check that the user running the script is a cluster-admin
echo -n "Checking cluster-admin authorization"
${EXE} auth can-i describe nodes &> /dev/null
AUTHORIZED=$(echo ${?})
if [ "${AUTHORIZED}" -ne 0 ]; then
    printRed 'You must be logged in as cluster-admin to run cluster diagnostics'
    printRed 'Current user does not have permission to describe nodes'
    exit 1
fi
printDone

# make the output directory so we can start storing information using printAndLog
echo "Storing cluster diagnostics data in ${LOGDIR}"
mkdir -p "${LOGDIR}"

####################################################################################################
# Setup script variables and detect OpenShift-specific resources
####################################################################################################
# Detect if routes are available (OpenShift-specific)
# Suppress errors to avoid confusing output when not authenticated
HAS_ROUTES=$(${EXE} api-resources 2>/dev/null | cleanOutput | grep route.openshift.io 2>/dev/null; echo ${?})

# Detect if this is OpenShift by checking for OpenShift-specific API resources
# Default to 0 (Kubernetes) if IS_OPENSHIFT is not set
IS_OPENSHIFT=${IS_OPENSHIFT:-0}
if [ "${IS_OPENSHIFT}" -eq 1 ]; then
    echo "Detected OpenShift environment - will collect OCP-specific resources"
else
    echo "Detected Kubernetes environment - will skip OCP-specific resources"
fi

####################################################################################################
# Final steps before starting
####################################################################################################
echo "Cluster diagnostics collection v${VERSION} started at ${CURRENT_DATE}" | printAndLog

####################################################################################################
# Gather cluster-level resources
####################################################################################################
echo "Gathering cluster-level resources (requires cluster-admin)" | printAndLog
for RESOURCE in ${CLUSTER_RESOURCES[@]}; do
    RESOURCE_DIR="${LOGDIR}/${RESOURCE}"
    mkdir -p "${RESOURCE_DIR}"

    echo -n "  Gathering ${RESOURCE}" | printAndLog
    ${EXE} get "${RESOURCE}" -o wide > "${RESOURCE_DIR}/${RESOURCE}-get.log" 2>/dev/null
    ITEM_NAMES=$(${EXE} get ${RESOURCE} --no-headers -o custom-columns=":metadata.name" 2>/dev/null | cleanOutput)
    printDoneAndLog
    
    # Check if any resources were found
    if [ -z "${ITEM_NAMES}" ]; then
        echo "    No ${RESOURCE} found in cluster" | printAndLog
        rm -rf "${RESOURCE_DIR}"
    else
        for ITEM_NAME in ${ITEM_NAMES[@]}; do
            SAFE_ITEM_NAME="${ITEM_NAME%\.}"
            mkdir -p ${RESOURCE_DIR}/${SAFE_ITEM_NAME}
            echo -n "    Gathering diagnostics for ${RESOURCE}: ${ITEM_NAME}" | printAndLog
            ${EXE} describe "${RESOURCE}" "${ITEM_NAME}" > "${RESOURCE_DIR}/${SAFE_ITEM_NAME}/describe.yaml" 2>/dev/null
            ${EXE} get "${RESOURCE}" "${ITEM_NAME}" -o yaml > "${RESOURCE_DIR}/${SAFE_ITEM_NAME}/${SAFE_ITEM_NAME}.yaml" 2>/dev/null
            printDoneAndLog
        done
    fi
done

####################################################################################################
# Gather CRDs (CustomResourceDefinitions) - cluster-scoped resources
####################################################################################################
echo "Gathering CustomResourceDefinitions (CRDs)" | printAndLog
CRD_DIR="${LOGDIR}/crds"
mkdir -p "${CRD_DIR}"

# Get all CRDs in the cluster
echo -n "  Listing all CRDs" | printAndLog
${EXE} get crds -o wide > "${CRD_DIR}/crds-get.log" 2>/dev/null
printDoneAndLog

# Get detailed YAML for each CRD
CRD_NAMES=$(${EXE} get crds --no-headers -o custom-columns=":metadata.name" 2>/dev/null | cleanOutput)
for CRD_NAME in ${CRD_NAMES[@]}; do
    echo -n "  Gathering CRD: ${CRD_NAME}" | printAndLog
    mkdir -p "${CRD_DIR}/${CRD_NAME}"
    ${EXE} get crd ${CRD_NAME} -o yaml > "${CRD_DIR}/${CRD_NAME}/${CRD_NAME}.yaml" 2>/dev/null
    ${EXE} describe crd ${CRD_NAME} > "${CRD_DIR}/${CRD_NAME}/describe.yaml" 2>/dev/null
    printDoneAndLog
done

####################################################################################################
# Gather events from all namespaces (requires cluster-admin)
####################################################################################################
echo -n "Gathering events in all namespaces" | printAndLog
${EXE} get events --all-namespaces -o wide > "${LOGDIR}/all-events.log" 2>/dev/null
printDoneAndLog

####################################################################################################
# Gather ConfigMaps from kube-public namespace
####################################################################################################
echo "Gathering ConfigMaps from kube-public namespace" | printAndLog
RESOURCE="configmaps"
NAMESPACE="kube-public"
RESOURCE_DIR="${LOGDIR}/kube-public-configmaps"
mkdir -p "${RESOURCE_DIR}"

echo -n "  Listing ConfigMaps in ${NAMESPACE}" | printAndLog
${EXE} get ${RESOURCE} -n ${NAMESPACE} -o wide > "${RESOURCE_DIR}/${RESOURCE}-get.log" 2>/dev/null
ITEM_NAMES=$(${EXE} get ${RESOURCE} -n ${NAMESPACE} --no-headers -o custom-columns=":metadata.name" 2>/dev/null | cleanOutput)
printDoneAndLog

# Check if any ConfigMaps were found
if [ -z "${ITEM_NAMES}" ]; then
    echo "    No ConfigMaps found in ${NAMESPACE} namespace" | printAndLog
else
    for ITEM_NAME in ${ITEM_NAMES[@]}; do
        mkdir -p ${RESOURCE_DIR}/${ITEM_NAME}
        echo -n "    Gathering ConfigMap: ${ITEM_NAME}" | printAndLog
        ${EXE} describe ${RESOURCE} ${ITEM_NAME} -n ${NAMESPACE} > "${RESOURCE_DIR}/${ITEM_NAME}/describe.yaml" 2>/dev/null
        ${EXE} get ${RESOURCE} ${ITEM_NAME} -n ${NAMESPACE} -o yaml > "${RESOURCE_DIR}/${ITEM_NAME}/${ITEM_NAME}.yaml" 2>/dev/null
        printDoneAndLog
    done
fi

####################################################################################################
# Gather node logs (OpenShift-specific: requires oc adm node-logs)
####################################################################################################
echo "Gather node logs if applicable" | printAndLog
if [ "${NOLOGS}" -eq 1 ]; then
    echo "  Skipping node logs (-nologs flag set)" | printAndLog
elif [ "${IS_OPENSHIFT}" -eq 1 ]; then
    RESOURCE_DIR="${LOGDIR}/node-logs"
    mkdir -p "${RESOURCE_DIR}"
    ITEM_NAMES=$(${EXE} get nodes --no-headers -o custom-columns=":metadata.name" | cleanOutput)
    for ITEM_NAME in ${ITEM_NAMES[@]}; do
        echo -n "  Gathering logs for node: ${ITEM_NAME}" | printAndLog
        # Only get last 12 hours. oc adm node-logs is strange. If you specify too much time or no time. It will just cut out at somepoint
        # causing it to miss the most recent and arguably relevant logs. 12h is arbitrary but I have seen it complete with a healthy system
        ${EXE} adm node-logs "${ITEM_NAME}" --since=-12h > "${RESOURCE_DIR}/${ITEM_NAME}.log" 2>/dev/null
        printDoneAndLog
    done
else
    echo "  Skipping node logs (requires OpenShift 'oc adm node-logs' command)" | printAndLog
fi

####################################################################################################
# Gather resource usage (requires cluster-admin)
####################################################################################################
echo -n "Gather resource usage diagnostics" | printAndLog
if [ "${IS_OPENSHIFT}" -eq 1 ]; then
    ${EXE} adm top nodes > "${LOGDIR}/nodes-resource-usage.log" 2>/dev/null
else
    ${EXE} top nodes > "${LOGDIR}/nodes-resource-usage.log" 2>/dev/null
fi
printDoneAndLog

####################################################################################################
# Gather OLM (Operator Lifecycle Manager) data
####################################################################################################
echo "Gathering OLM (Operator Lifecycle Manager) data" | printAndLog

# Gather ClusterServiceVersions (CSVs) from all namespaces
echo -n "  Gathering ClusterServiceVersions (CSVs) from all namespaces" | printAndLog
OLM_DATA_DIR="${LOGDIR}/olm-data"
mkdir -p "${OLM_DATA_DIR}"
${EXE} get csv -A -o wide > "${OLM_DATA_DIR}/csv-all-namespaces.log" 2>/dev/null
printDoneAndLog

# Gather Subscriptions from all namespaces
echo -n "  Gathering Subscriptions from all namespaces" | printAndLog
${EXE} get sub -A -o wide > "${OLM_DATA_DIR}/subscriptions-all-namespaces.log" 2>/dev/null
printDoneAndLog

# Gather OLM namespace data
# Try OpenShift namespace first, then fall back to generic olm namespace
echo "  Gathering data from OLM namespace" | printAndLog
OLM_NS=""
if [ "${IS_OPENSHIFT}" -eq 1 ]; then
    # Check for OpenShift OLM namespace
    ${EXE} get namespace openshift-operator-lifecycle-manager &> /dev/null
    if [ $? -eq 0 ]; then
        OLM_NS="openshift-operator-lifecycle-manager"
        echo "    Found OpenShift OLM namespace: ${OLM_NS}" | printAndLog
    fi
fi

# If not found, try generic olm namespace (for non-OpenShift Kubernetes)
if [ -z "${OLM_NS}" ]; then
    ${EXE} get namespace olm &> /dev/null
    if [ $? -eq 0 ]; then
        OLM_NS="olm"
        echo "    Found OLM namespace: ${OLM_NS}" | printAndLog
    fi
fi

# Collect data if OLM namespace was found
if [ -n "${OLM_NS}" ]; then
    OLM_NS_DIR="${LOGDIR}/olm-data/olm-namespace"
    mkdir -p "${OLM_NS_DIR}"
    # Gather pod logs from olm namespace
    echo -n "    Gathering pod logs from ${OLM_NS} namespace" | printAndLog
    POD_LOGS_DIR="${OLM_NS_DIR}/pod-logs"
    mkdir -p "${POD_LOGS_DIR}"
    OLM_PODS=$(${EXE} get pods -n ${OLM_NS} --no-headers -o custom-columns=":metadata.name" 2>/dev/null | cleanOutput)
    for POD_NAME in ${OLM_PODS[@]}; do
        ${EXE} logs ${POD_NAME} -n ${OLM_NS} --all-containers=true > "${POD_LOGS_DIR}/${POD_NAME}.log" 2>/dev/null
    done
    printDoneAndLog
    
    # Gather pod descriptions from olm namespace
    echo -n "    Gathering pod descriptions from ${OLM_NS} namespace" | printAndLog
    ${EXE} get pods -n ${OLM_NS} -o wide > "${OLM_NS_DIR}/pods-get.log" 2>/dev/null
    for POD_NAME in ${OLM_PODS[@]}; do
        mkdir -p "${OLM_NS_DIR}/pods/${POD_NAME}"
        ${EXE} describe pod ${POD_NAME} -n ${OLM_NS} > "${OLM_NS_DIR}/pods/${POD_NAME}/describe.yaml" 2>/dev/null
        ${EXE} get pod ${POD_NAME} -n ${OLM_NS} -o yaml > "${OLM_NS_DIR}/pods/${POD_NAME}/${POD_NAME}.yaml" 2>/dev/null
    done
    printDoneAndLog
else
    echo "    olm namespace not found, skipping" | printAndLog
fi

# Gather openshift-marketplace namespace data
echo "  Gathering data from openshift-marketplace namespace" | printAndLog
MARKETPLACE_NS="openshift-marketplace"
MARKETPLACE_DIR="${LOGDIR}/olm-data/openshift-marketplace"
mkdir -p "${MARKETPLACE_DIR}"

# Check if openshift-marketplace namespace exists
${EXE} get namespace ${MARKETPLACE_NS} &> /dev/null
if [ $? -eq 0 ]; then
    # Gather Jobs
    echo -n "    Gathering Jobs from ${MARKETPLACE_NS}" | printAndLog
    JOBS_DIR="${MARKETPLACE_DIR}/jobs"
    mkdir -p "${JOBS_DIR}"
    ${EXE} get jobs -n ${MARKETPLACE_NS} -o wide > "${JOBS_DIR}/jobs-get.log" 2>/dev/null
    JOB_NAMES=$(${EXE} get jobs -n ${MARKETPLACE_NS} --no-headers -o custom-columns=":metadata.name" 2>/dev/null | cleanOutput)
    for JOB_NAME in ${JOB_NAMES[@]}; do
        mkdir -p "${JOBS_DIR}/${JOB_NAME}"
        ${EXE} describe job ${JOB_NAME} -n ${MARKETPLACE_NS} > "${JOBS_DIR}/${JOB_NAME}/describe.yaml" 2>/dev/null
        ${EXE} get job ${JOB_NAME} -n ${MARKETPLACE_NS} -o yaml > "${JOBS_DIR}/${JOB_NAME}/${JOB_NAME}.yaml" 2>/dev/null
    done
    printDoneAndLog
    
    # Gather ConfigMaps
    echo -n "    Gathering ConfigMaps from ${MARKETPLACE_NS}" | printAndLog
    CM_DIR="${MARKETPLACE_DIR}/configmaps"
    mkdir -p "${CM_DIR}"
    ${EXE} get configmaps -n ${MARKETPLACE_NS} -o wide > "${CM_DIR}/configmaps-get.log" 2>/dev/null
    CM_NAMES=$(${EXE} get configmaps -n ${MARKETPLACE_NS} --no-headers -o custom-columns=":metadata.name" 2>/dev/null | cleanOutput)
    for CM_NAME in ${CM_NAMES[@]}; do
        mkdir -p "${CM_DIR}/${CM_NAME}"
        ${EXE} describe configmap ${CM_NAME} -n ${MARKETPLACE_NS} > "${CM_DIR}/${CM_NAME}/describe.yaml" 2>/dev/null
        ${EXE} get configmap ${CM_NAME} -n ${MARKETPLACE_NS} -o yaml > "${CM_DIR}/${CM_NAME}/${CM_NAME}.yaml" 2>/dev/null
    done
    printDoneAndLog
    
    # Gather CatalogSources
    echo -n "    Gathering CatalogSources from ${MARKETPLACE_NS}" | printAndLog
    CS_DIR="${MARKETPLACE_DIR}/catalogsource"
    mkdir -p "${CS_DIR}"
    ${EXE} get catalogsources -n ${MARKETPLACE_NS} -o wide > "${CS_DIR}/catalogsource-get.log" 2>/dev/null
    CS_NAMES=$(${EXE} get catalogsources -n ${MARKETPLACE_NS} --no-headers -o custom-columns=":metadata.name" 2>/dev/null | cleanOutput)
    for CS_NAME in ${CS_NAMES[@]}; do
        mkdir -p "${CS_DIR}/${CS_NAME}"
        ${EXE} describe catalogsource ${CS_NAME} -n ${MARKETPLACE_NS} > "${CS_DIR}/${CS_NAME}/describe.yaml" 2>/dev/null
        ${EXE} get catalogsource ${CS_NAME} -n ${MARKETPLACE_NS} -o yaml > "${CS_DIR}/${CS_NAME}/${CS_NAME}.yaml" 2>/dev/null
    done
    printDoneAndLog
    
    # Gather pod logs from openshift-marketplace namespace
    echo -n "    Gathering pod logs from ${MARKETPLACE_NS} namespace" | printAndLog
    POD_LOGS_DIR="${MARKETPLACE_DIR}/pod-logs"
    mkdir -p "${POD_LOGS_DIR}"
    MARKETPLACE_PODS=$(${EXE} get pods -n ${MARKETPLACE_NS} --no-headers -o custom-columns=":metadata.name" 2>/dev/null | cleanOutput)
    for POD_NAME in ${MARKETPLACE_PODS[@]}; do
        ${EXE} logs ${POD_NAME} -n ${MARKETPLACE_NS} --all-containers=true > "${POD_LOGS_DIR}/${POD_NAME}.log" 2>/dev/null
    done
    printDoneAndLog
    
    # Gather pod descriptions from openshift-marketplace namespace
    echo -n "    Gathering pod descriptions from ${MARKETPLACE_NS} namespace" | printAndLog
    ${EXE} get pods -n ${MARKETPLACE_NS} -o wide > "${MARKETPLACE_DIR}/pods-get.log" 2>/dev/null
    for POD_NAME in ${MARKETPLACE_PODS[@]}; do
        mkdir -p "${MARKETPLACE_DIR}/pods/${POD_NAME}"
        ${EXE} describe pod ${POD_NAME} -n ${MARKETPLACE_NS} > "${MARKETPLACE_DIR}/pods/${POD_NAME}/describe.yaml" 2>/dev/null
        ${EXE} get pod ${POD_NAME} -n ${MARKETPLACE_NS} -o yaml > "${MARKETPLACE_DIR}/pods/${POD_NAME}/${POD_NAME}.yaml" 2>/dev/null
    done
    printDoneAndLog
else
    echo "    openshift-marketplace namespace not found, skipping" | printAndLog
fi

####################################################################################################
# Gather OpenShift Ingress Router logs (OpenShift-specific)
####################################################################################################
if [ "${IS_OPENSHIFT}" -eq 1 ]; then
    echo "Gathering OpenShift Ingress Router logs" | printAndLog
    INGRESS_NS="openshift-ingress"
    
    # Check if openshift-ingress namespace exists
    ${EXE} get namespace ${INGRESS_NS} &> /dev/null
    if [ $? -eq 0 ]; then
        INGRESS_DIR="${LOGDIR}/openshift-ingress-logs"
        mkdir -p "${INGRESS_DIR}"
        
        # Gather router pod logs
        echo -n "  Gathering router pod logs from ${INGRESS_NS} namespace" | printAndLog
        ROUTER_PODS=$(${EXE} get pods -n ${INGRESS_NS} --no-headers -o custom-columns=":metadata.name" 2>/dev/null | cleanOutput)
        for POD_NAME in ${ROUTER_PODS[@]}; do
            ${EXE} logs ${POD_NAME} -n ${INGRESS_NS} --all-containers=true > "${INGRESS_DIR}/${POD_NAME}.log" 2>/dev/null
            # Also get previous logs if pod has restarted
            ${EXE} logs ${POD_NAME} -n ${INGRESS_NS} --all-containers=true --previous > "${INGRESS_DIR}/${POD_NAME}-previous.log" 2>/dev/null
        done
        printDoneAndLog
    else
        echo "  openshift-ingress namespace not found, skipping" | printAndLog
    fi
else
    echo "Skipping OpenShift Ingress Router logs (not an OpenShift environment)" | printAndLog
fi

####################################################################################################
# Gathering finished package and finish
####################################################################################################
echo ""

# Sanitise - remove empty files
find "${LOGDIR}" -type f -empty -delete
printGreenAndLog "COMPLETE - Results are in ${LOGDIR}"