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

# ── Cross-platform base64 decode ─────────────────────────────────────────────
_BASE64_DECODE_FLAG=""
if printf "dGVzdAo=" | base64 -d >/dev/null 2>&1; then
    _BASE64_DECODE_FLAG="-d"
elif printf "dGVzdAo=" | base64 -D >/dev/null 2>&1; then
    _BASE64_DECODE_FLAG="-D"
elif printf "dGVzdAo=" | base64 --decode >/dev/null 2>&1; then
    _BASE64_DECODE_FLAG="--decode"
fi
base64_decode() { base64 "${_BASE64_DECODE_FLAG}"; }
# ─────────────────────────────────────────────────────────────────────────────

####################################################################################################
# OpenShift Resources
####################################################################################################
declare -a ALL_RESOURCES=(
	
    "commonwebui"
    "commonservice"
    "mongodb"
    "namespacescope"
    "navconfiguration"
    "operandbindinfo"
    "operandconfig"
    "operandrequest"
    "operandregistry"
    "switcheritem"
	
	
    "authentication.operator.ibm.com"
    "client.oidc.security.ibm.com"
    "oidcclientwatcher"
	
    "businessteamsservice"
	
    "nodepool.opensearch"
    "cluster.opensearch"
    "elasticsearch"
    "elasticsearchcluster"
	
    "flinkcluster"
    "flinkdeployment"
    "flinksessionjob"
 
    #kafka
    "kafka"
    "kafkauser"
    "kafkanodepool"
    "kafkatopic"
    "strimzipodset"
   #not used	
    "kafkarebalance"
	"kafkaconnect"
	"kafkabridge"
	"kafkaconnector"
	"kafkamirrormaker2"
	
    "zenextension"
    "zenservice"
	
	#Postgre old
    "backup.postgresql"
    "cluster.postgresql"
    "scheduledbackup"
	
	#Postgre new
	"backup.pg.ibm"
	"clusterimagecatalog.pg.ibm"
	"cluster.pg.ibm"
	"database.pg.ibm"
	"failoverquorum.pg.ibm"
	"imagecatalog.pg.ibm"
	"pooler.pg.ibm"
	"publication.pg.ibm"
	"scheduledbackup.pg.ibm"
	"subscription.pg.ibm"
	
	
    "automationbase"
    "automationuiconfig"
    "cartridgerequirement"
    "cartridge"
   "eventprocessingtask"
    "eventprocessor"
	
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
LOGDIR=${LOGDIR}/${NAMESPACE}/cpfsCR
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

if [ "${IS_OPENSHIFT}" -eq 1 ]; then
    echo "Detected OpenShift environment - will collect OCP-specific resources" | printAndLog
else
    echo "Detected Kubernetes environment - will skip OCP-specific resources" | printAndLog
fi

####################################################################################################
# Final steps before starting
####################################################################################################
echo "CPFS diagnostics collection v${VERSION} started at ${CURRENT_DATE} on namespace: ${NAMESPACE}" | printAndLog

####################################################################################################
# Gathering helper functions
####################################################################################################

get_resources () {
    local NAMESPACE="${1}"

    for RESOURCE in ${ALL_RESOURCES[@]}; do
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
# Gather CPFS resources
####################################################################################################
echo "Gathering CPFS resources" | printAndLog
get_resources ${NAMESPACE}


# NOTE: Cluster-level resources (catalogsources, nodes, storageclasses, etc.)
# and operations (all-namespace events, node logs, resource usage)
# have been moved to the 'cluster' mode. Use './mustgather.sh -m cluster' to collect them.

####################################################################################################
# Gather IAM configuration via API (IDPconfigs, SCIM attribute mappings, SCIM attributes)
####################################################################################################
IMCONFIG_DIR="${LOGDIR}/IMconfig"
if [ "${IS_OPENSHIFT}" -eq 1 ]; then
    # Identity Management is only present if both the credentials secret and the id-mgmt route exist
    iamadmin=$(${EXE} get secret platform-auth-idp-credentials -n "${NAMESPACE}" -o jsonpath='{.data.admin_username}' 2>/dev/null | base64_decode)
    iampass=$(${EXE} get secret platform-auth-idp-credentials -n "${NAMESPACE}" -o jsonpath='{.data.admin_password}' 2>/dev/null | base64_decode)
    iamroute=$(${EXE} get route id-mgmt -n "${NAMESPACE}" -o jsonpath="{.spec.host}" 2>/dev/null)
fi

if [ "${IS_OPENSHIFT}" -ne 1 ]; then
    echo "Skipping IAM configuration collection (not an OpenShift environment)" | printAndLog
elif [ -z "${iamadmin}" ] || [ -z "${iampass}" ] || [ -z "${iamroute}" ]; then
    echo "Skipping IAM configuration collection (Identity Management not found in namespace ${NAMESPACE})" | printAndLog
else
    echo "Gathering IAM configuration (IMconfig)" | printAndLog
    iamhost="https://${iamroute}"

    echo -n "  Obtaining IAM access token" | printAndLog
    _iam_token_url="${iamhost}/idprovider/v1/auth/identitytoken"
    _iam_token_response=$(curl -sk -w "\n__HTTP_STATUS__:%{http_code}" \
        -X POST -H "Content-Type: application/x-www-form-urlencoded;charset=UTF-8" \
        -d "grant_type=password&username=${iamadmin}&password=${iampass}&scope=openid" \
        "${_iam_token_url}")
    _iam_http_status=$(echo "${_iam_token_response}" | grep "__HTTP_STATUS__:" | sed 's/.*__HTTP_STATUS__://')
    _iam_token_body=$(echo "${_iam_token_response}" | grep -v "__HTTP_STATUS__:")
    iamaccesstoken=$(echo "${_iam_token_body}" | jq -r .access_token 2>/dev/null)
    if [ -z "${iamaccesstoken}" ] || [ "${iamaccesstoken}" = "null" ]; then
        mkdir -p "${IMCONFIG_DIR}"
        {
            echo "IAM token acquisition failed at $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
            echo "URL: ${_iam_token_url}"
            echo "HTTP status: ${_iam_http_status:-<no response>}"
            echo "Response body:"
            echo "${_iam_token_body}" | jq . 2>/dev/null || echo "${_iam_token_body}"
        } > "${IMCONFIG_DIR}/token-failure.txt"
        printYellowAndLog "  Could not obtain IAM access token (HTTP ${_iam_http_status:-<no response>}) - skipping IMconfig collection     [SKIP]"
    else
        printDoneAndLog
        mkdir -p "${IMCONFIG_DIR}"

        echo -n "  Gathering IDP configurations" | printAndLog
        curl -sk -X GET --header "Authorization: Bearer ${iamaccesstoken}" \
            "${iamhost}/idprovider/v3/auth/idsource" | jq > "${IMCONFIG_DIR}/IDPconfigs.txt"
        printDoneAndLog

        echo -n "  Gathering SCIM attribute mappings" | printAndLog
        curl -sk -X GET --header "Authorization: Bearer ${iamaccesstoken}" \
            "${iamhost}/idmgmt/identity/api/v1/scim/attributemappings" | jq > "${IMCONFIG_DIR}/scimAttributeMappings.txt"
        printDoneAndLog

        echo -n "  Gathering SCIM attributes" | printAndLog
        curl -sk -X GET --header "Authorization: Bearer ${iamaccesstoken}" \
            "${iamhost}/idmgmt/identity/api/v2/scim/attributes" | jq > "${IMCONFIG_DIR}/scimAttributes.txt"
        printDoneAndLog
    fi
fi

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
    printYellow "No CPFS resources found in namespace ${NAMESPACE} - removing empty output directory ${LOGDIR}"
    rm -rf "${LOGDIR}"
else
    printGreenAndLog "COMPLETE - Results are in ${LOGDIR}"
fi
