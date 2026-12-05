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

# ── Cross-platform base64 decode ─────────────────────────────────────────────
_BASE64_DECODE_FLAG=""
if printf "dGVzdAo=" | base64 -d >/dev/null 2>&1; then
    _BASE64_DECODE_FLAG="-d"
elif printf "dGVzdAo=" | base64 -D >/dev/null 2>&1; then
    _BASE64_DECODE_FLAG="-D"
elif printf "dGVzdAo=" | base64 --decode >/dev/null 2>&1; then
    _BASE64_DECODE_FLAG="--decode"
fi
base64_decode()      { base64 "${_BASE64_DECODE_FLAG}"; }
# Read the input file via stdin: macOS base64 does not accept a positional file argument (it needs -i)
base64_decode_file() { base64 "${_BASE64_DECODE_FLAG}" < "${1}" > "${2}" 2>/dev/null; }
# ─────────────────────────────────────────────────────────────────────────────

####################################################################################################
# OpenShift Resources
####################################################################################################
declare -a ALL_RESOURCES=(
    "catalogsource"
    "certificate"
    "certificaterequest"
    "certmanagerconfig"
    "configmap"
    "clusterserviceversion"
    "cronjob"
    "daemonset"
    "deployment"
    "horizontalpodautoscaler"
    "ibmlicensing"
    "ibmlicenseservicereporter"
	"ibmservicemeterdefinition"
	"ibmusagemetering"
    "ingress"
    "installplan"
    "issuer"
    "job"
    "networkpolicy"
    "persistentvolumeclaim"
    "poddisruptionbudget"
    "replicaset"
    "resourcequota"
    "rolebinding"
    "role"
    "route"
    "secret"
	"secretproviderclass"
    "serviceaccount"
    "service"
    "statefulset"
    "subscription"
    "pod"
)

####################################################################################################
# Check user input and system capabilities required to run
####################################################################################################
unset NAMESPACE
SINCE=120
LOGDIR=""
NOLOGS=0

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
        -s) shift; SINCE="${1}";;
        -o) shift; LOGDIR="${1}";;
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
LOGDIR=${LOGDIR}/${NAMESPACE}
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
# Check user input and system capabilities that are optional
####################################################################################################
# Check to see if the user has openssl available
echo -n "Checking for presence of openssl" | printAndLog
command -v openssl > /dev/null
OPENSSL_PRESENCE=$(echo ${?})
if [ "${OPENSSL_PRESENCE}" -ne 0 ]; then
    printYellowAndLog '  openssl is desirable for diagnostics but absent on this system - continuing...    [SKIP]'
else
    printDoneAndLog
fi

####################################################################################################
# Final steps before starting
####################################################################################################
echo "Diagnostics collection v${VERSION} started at ${CURRENT_DATE} on namespace: ${NAMESPACE}" | printAndLog

####################################################################################################
# Gathering helper functions
####################################################################################################

get_pod_logs () {
    NS="${1}"
    POD="${2}"
    local INDENT="${3}  "
    PARAMS="${4}"

    POD_DIR="${LOGDIR}/pod/${POD}"
    CONTAINERS=$(${EXE} get pod ${POD} -n ${NS} -o jsonpath="{.spec.containers[*].name}" | cleanOutput)
    INIT_CONTAINERS=$(${EXE} get pod ${POD} -n ${NS} -o jsonpath="{.spec.initContainers[*].name}" | cleanOutput)
    
    # Collect logs from all containers (including Job pods)
    for CONTAINER in ${CONTAINERS[@]}; do
        echo "${INDENT} Gathering diagnostics for container: ${CONTAINER}" | printAndLog
        get_container_logs "${NS}" "${POD}" "${CONTAINER}" "${POD_DIR}" "${PARAMS}" "${INDENT}"
    done
    
    # Collect logs from all init containers (including Job pods)
    for CONTAINER in ${INIT_CONTAINERS[@]}; do
        echo "${INDENT} Gathering diagnostics for init container: ${CONTAINER}" | printAndLog
        get_init_container_logs "${NS}" "${POD}" "${CONTAINER}" "${POD_DIR}" "${PARAMS}" "${INDENT}"
    done
}

get_container_logs () {
    NS="${1}"
    POD="${2}"
    CONTAINER="${3}"
    DIR="${4}"
    PARAMS="${5}"
    local INDENT="${6}  "

    echo -n "${INDENT} Gathering container logs" | printAndLog
    ${EXE} logs "${POD}" -n "${NS}" -c "${CONTAINER}" --since="${SINCE}h" ${PARAMS} > "${DIR}/container_log-${CONTAINER}.log"
    printDoneAndLog
    RESTART_COUNT=$(${EXE} get pod ${POD} -n ${NS} -o jsonpath="{.status.containerStatuses[?(@.name == \"${CONTAINER}\")].restartCount}" | cleanOutput)
    if [ "${RESTART_COUNT}" -ne 0 ]; then
        echo -n "${INDENT} Gathering previous container logs" | printAndLog
        ${EXE} logs "${POD}" -n "${NS}" -c "${CONTAINER}" --previous --limit-bytes=10000000 ${PARAMS} > "${DIR}/previous_container_log-${CONTAINER}.log"
        printDoneAndLog
    fi
}

get_init_container_logs () {
    NS="${1}"
    POD="${2}"
    CONTAINER="${3}"
    DIR="${4}"
    PARAMS="${5}"
    local INDENT="${6}  "
    echo -n "${INDENT} Gathering init container logs" | printAndLog
    # Init containers don't support --since flag, use --tail or full logs
    ${EXE} logs "${POD}" -n "${NS}" -c "${CONTAINER}" --tail=-1 ${PARAMS} > "${DIR}/init_container_log-${CONTAINER}.log" 2>&1
    printDoneAndLog
    RESTART_COUNT=$(${EXE} get pod ${POD} -n ${NS} -o jsonpath="{.status.initContainerStatuses[?(@.name == \"${CONTAINER}\")].restartCount}" | cleanOutput)
    if [ "${RESTART_COUNT}" -ne 0 ]; then
        echo -n "${INDENT} Gathering previous init container logs" | printAndLog
        ${EXE} logs "${POD}" -n "${NS}" -c "${CONTAINER}" --previous --limit-bytes=10000000 ${PARAMS} > "${DIR}/previous_init_container_log-${CONTAINER}.log" 2>&1
        printDoneAndLog
    fi
}

get_resources () {
    local NAMESPACE="${1}"
    local INDENT="${2}"
    LABEL="${3}"

    for RESOURCE in ${RESOURCES[@]}; do
        RESOURCE_DIR="${LOGDIR}/${RESOURCE}"
        mkdir -p "${RESOURCE_DIR}"

        # Log the names of all the specified resources
        ${EXE} get "${RESOURCE}" -n "${NAMESPACE}" -o wide > "${RESOURCE_DIR}/${RESOURCE}-get.log" 2>/dev/null
        
        # Get the names of all the specified resource
        if [ "${LABEL}" == "" ]; then
            ITEM_NAMES=$(${EXE} get ${RESOURCE} -n ${NAMESPACE} --no-headers -o custom-columns=":metadata.name" | cleanOutput)
        else
            ITEM_NAMES=$(${EXE} get ${RESOURCE} -n ${NAMESPACE} -l ${LABEL} --no-headers -o custom-columns=":metadata.name" | cleanOutput)
        fi

        # Check if any resources were found
        if [ -z "${ITEM_NAMES}" ]; then
            echo "  No ${RESOURCE} found in namespace: ${NAMESPACE}" | printAndLog
            rm -rf "${RESOURCE_DIR}"
        else
            for ITEM_NAME in ${ITEM_NAMES[@]}; do
                get_resource_by_name "${RESOURCE}" "${ITEM_NAME}" "${NAMESPACE}" "${RESOURCE_DIR}" "${INDENT}"
            done
        fi
    done
}

get_resource_by_name () {
    RESOURCE=${1} 
    ITEM_NAME=${2} 
    NAMESPACE=${3}
    RESOURCE_DIR=${4}
    local INDENT="${5}  "

    echo -n "${INDENT} Gathering diagnostics for ${RESOURCE}: ${ITEM_NAME}" | printAndLog
    mkdir -p ${RESOURCE_DIR}/${ITEM_NAME}
    
    ${EXE} describe "${RESOURCE}" "${ITEM_NAME}" -n "${NAMESPACE}" > "${RESOURCE_DIR}/${ITEM_NAME}/describe.yaml"
    case ${RESOURCE} in
        secret)
            printDoneAndLog
            gather_cert "${NAMESPACE}" "${ITEM_NAME}" "${RESOURCE_DIR}" "${INDENT}"
            ;;
        pod)
            ${EXE} get "${RESOURCE}" "${ITEM_NAME}" -n "${NAMESPACE}" -o yaml > "${RESOURCE_DIR}/${ITEM_NAME}/${ITEM_NAME}.yaml"
            printDoneAndLog
            if [ "${NOLOGS}" -eq 1 ]; then
                echo "${INDENT}  Skipping pod logs (-nologs flag set)" | printAndLog
            else
                get_pod_logs "${NAMESPACE}" "${ITEM_NAME}" "${INDENT}"
            fi
            ;;
        route)
            ${EXE} get "${RESOURCE}" "${ITEM_NAME}" -n "${NAMESPACE}" -o yaml > "${RESOURCE_DIR}/${ITEM_NAME}/${ITEM_NAME}.yaml"
            printDoneAndLog
            # Collect route certificates (OpenShift only)
            if [ "${IS_OPENSHIFT}" -eq 1 ]; then
                get_cert_from_routes "${ITEM_NAME}" "${RESOURCE_DIR}" "${INDENT}"
            fi
            ;;
        *)
            ${EXE} get "${RESOURCE}" "${ITEM_NAME}" -n "${NAMESPACE}" -o yaml > "${RESOURCE_DIR}/${ITEM_NAME}/${ITEM_NAME}.yaml"
            printDoneAndLog
            ;;
    esac
}

gather_cert () {
    NAMESPACE=${1}
    ITEM_NAME=${2}
    RESOURCE_DIR=${3}
    local INDENT="${4}  "

    CERT_DIR="${RESOURCE_DIR}/${ITEM_NAME}/certificates"

    DATA_MAP=($(${EXE} get secret -n ${NAMESPACE} ${ITEM_NAME} -o go-template='{{ range $key, $value := .data }} {{ $key }}:{{ $value }}{{" "}}{{ end }}' | cleanOutput))
    for DATUM in ${DATA_MAP[@]}; do
        NAME=$(cut -d ':' -f1 <<< ${DATUM} | tr -d '"')
        VALUE=$(cut -d ':' -f2 <<< ${DATUM}| tr -d '"')
        case ${NAME} in
            *.crt|*.cert|*.cacert)
                echo -n "${INDENT}  Got encoded certificate: ${NAME}" | printAndLog
                mkdir -p "${CERT_DIR}"
                echo "${VALUE}" > "${CERT_DIR}/${NAME}"
                printDoneAndLog
                analyse_cert "${CERT_DIR}" "${NAME}" "${INDENT}"
                ;;
            *)
                # Skip keys and all other secret data
                ;;
        esac
    done
}

analyse_cert () {
    DIR="${1}"
    NAME="${2}"
    local INDENT="${3}  "

    if [ -s "${DIR}/${NAME}" ]; then
        # Attempt decode
        echo -n "${INDENT} Decode certificate: ${NAME}" | printAndLog
        base64_decode_file "${DIR}/${NAME}" "${DIR}/decoded-${NAME}"
        printDoneAndLog
        if [ "${OPENSSL_PRESENCE}" -eq 0 ]; then
            # Attempt openssl
            echo -n "${INDENT} Inspect certificate: ${NAME}" | printAndLog
            # The decoded file may be a chain (several PEM blocks); 'openssl x509' only reads the
            # first one, so feed each BEGIN/END CERTIFICATE block to openssl separately.
            : > "${DIR}/openssl-${NAME}"
            awk '
                /-----BEGIN CERTIFICATE-----/ { pem = ""; inpem = 1 }
                inpem { pem = pem $0 "\n" }
                /-----END CERTIFICATE-----/ && inpem {
                    printf "%s", pem | "openssl x509 -text"
                    close("openssl x509 -text")
                    inpem = 0
                }
            ' "${DIR}/decoded-${NAME}" >> "${DIR}/openssl-${NAME}"
            printDoneAndLog
        else
            printYellowAndLog 'openssl not available on this system - skipping certificate inspection...     [SKIP]'
        fi
    else
        echo "No Certicate at ${DIR}/${NAME}, removing"
        rm -f "${DIR}/${NAME}"
    fi
}

get_cert_from_routes () {
    ROUTE=${1}
    RESOURCE_DIR=${2}
    local INDENT="${3}  "

    echo "${INDENT} Extracting certificate details from route ${ROUTE}" | printAndLog
    TLS_ENABLED=$(${EXE} get route -n ${NAMESPACE} ${ROUTE} -o jsonpath="{.spec.tls}" | cleanOutput)
    
    if [ "${TLS_ENABLED}" != "<none>" ] && [ "${TLS_ENABLED}" != "" ]; then
        CERT_DIR="${RESOURCE_DIR}/${ROUTE}/certificates"
        mkdir -p "${CERT_DIR}"
        
        # Extract route certificate
        ROUTE_CERT=$(${EXE} get route -n ${NAMESPACE} ${ROUTE} -o jsonpath="{.spec.tls.certificate}" | cleanOutput)
        if [ "${ROUTE_CERT}" != "" ] && [ "${ROUTE_CERT}" != "<none>" ]; then
            echo "${ROUTE_CERT}" > "${CERT_DIR}/route-certificate.crt"
            if [ "${OPENSSL_PRESENCE}" -eq 0 ]; then
                echo -n "${INDENT}  Analyzing route certificate" | printAndLog
                openssl x509 -text -noout -in "${CERT_DIR}/route-certificate.crt" > "${CERT_DIR}/route-certificate-details.txt" 2>&1
                printDoneAndLog
            fi
        fi
        
        # Extract CA certificate
        CA_CERT=$(${EXE} get route -n ${NAMESPACE} ${ROUTE} -o jsonpath="{.spec.tls.caCertificate}" | cleanOutput)
        if [ "${CA_CERT}" != "" ] && [ "${CA_CERT}" != "<none>" ]; then
            echo "${CA_CERT}" > "${CERT_DIR}/ca-certificate.crt"
            if [ "${OPENSSL_PRESENCE}" -eq 0 ]; then
                echo -n "${INDENT}  Analyzing CA certificate" | printAndLog
                openssl x509 -text -noout -in "${CERT_DIR}/ca-certificate.crt" > "${CERT_DIR}/ca-certificate-details.txt" 2>&1
                printDoneAndLog
            fi
        fi
        
        # Extract destination CA certificate (for reencrypt routes)
        DEST_CA_CERT=$(${EXE} get route -n ${NAMESPACE} ${ROUTE} -o jsonpath="{.spec.tls.destinationCACertificate}" | cleanOutput)
        if [ "${DEST_CA_CERT}" != "" ] && [ "${DEST_CA_CERT}" != "<none>" ]; then
            echo "${DEST_CA_CERT}" > "${CERT_DIR}/destination-ca-certificate.crt"
            if [ "${OPENSSL_PRESENCE}" -eq 0 ]; then
                echo -n "${INDENT}  Analyzing destination CA certificate" | printAndLog
                openssl x509 -text -noout -in "${CERT_DIR}/destination-ca-certificate.crt" > "${CERT_DIR}/destination-ca-certificate-details.txt" 2>&1
                printDoneAndLog
            fi
        fi
    fi
}

####################################################################################################
# Gather information about the namespaces as a whole - pods etc.
####################################################################################################
echo -n "Gathering namespace overview information" | printAndLog
mkdir -p "${LOGDIR}/pod"
${EXE} get pods -n "${NAMESPACE}" -o wide -L zone > "${LOGDIR}/pod/pods-zone.log"
printDoneAndLog

####################################################################################################
# Gather events from the namespace (namespace-scoped permissions)
####################################################################################################
echo -n "Gathering events in namespace: ${NAMESPACE}" | printAndLog
${EXE} get events -n "${NAMESPACE}" -o wide > "${LOGDIR}/events.log" 2>/dev/null
printDoneAndLog

####################################################################################################
# Gather NSresources
####################################################################################################
echo "Gathering NSresources" | printAndLog
get_resources ${NAMESPACE} "" ""


# NOTE: Cluster-level resources (catalogsources, nodes, storageclasses, etc.)
# have been moved to the 'cluster' mode. Use './mustgather.sh -m cluster' to collect them.

HOST="localhost"
# determine the external hostname of cluster. Currently only routes for operator so doesn't matter
echo -n "Gathering external host address" | printAndLog
PROXY_CM_MAP=$(${EXE} get cm -n ${NAMESPACE} -l component=proxy --no-headers -o custom-columns=":metadata.name" | cleanOutput)
HOST=$(${EXE} get cm -n ${NAMESPACE} ${PROXY_CM_MAP} -o jsonpath="{.data.externalHostOrIP}" | cleanOutput)
printDoneAndLog


# NOTE: Cluster-level operations (all-namespace events, node logs, resource usage)
# have been moved to the 'cluster' mode. Use './mustgather.sh -m cluster' to collect them.

####################################################################################################
# Gathering finished package and finish
####################################################################################################

echo ""

# Sanitise - remove empty files
find "${LOGDIR}" -type f -empty -delete
printGreenAndLog "COMPLETE - Results are in ${LOGDIR}"