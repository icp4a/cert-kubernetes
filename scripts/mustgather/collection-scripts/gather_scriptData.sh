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

# print the supplied text in red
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

# print the standard green done message and write it to the log
printDoneAndLog () {
    printGreenAndLog "    [DONE]"
}

####################################################################################################
# Check user input and system capabilities required to run
####################################################################################################
LOGDIR=""

# Parse arguments
while [ "${#}" -gt 0 ]; do
    arg="${1}"
    case "${1}" in
        -*"="*) shift; set - "${arg%%=*}" "${arg#*=}" "${@}"; continue;;
        -o) shift; LOGDIR="${1}";;
        *) break;;
    esac
    shift
done

# Normalize output directory
if [[ "$LOGDIR" != /* ]]; then
    LOGDIR="${LOGDIR#./}"
    LOGDIR=$(pwd)/${LOGDIR}
fi
LOGDIR=${LOGDIR}/scriptData
# Normalize the path to remove any /./ sequences
LOGDIR=$(echo "${LOGDIR}" | sed 's#/\./#/#g')
if [ -d "${LOGDIR}" ]; then
    printYellow "The output directory \"${LOGDIR}\" already exists!"
    printYellow "Continuing with existing directory to allow multiple collection modes..."
fi

mkdir -p "${LOGDIR}"

####################################################################################################
# Final steps before starting
####################################################################################################
echo "Script data collection v${VERSION} started at ${CURRENT_DATE}" | printAndLog

####################################################################################################
# Gather cp4a-script-logs from the parent scripts directory (one level up from collection-scripts/)
####################################################################################################
SCRIPTS_DIR="$(cd "$(dirname "${0}")/../.." && pwd)"
SCRIPT_LOGS_DIR="${SCRIPTS_DIR}/cp4a-script-logs"

echo -n "Checking for scripts directory at ${SCRIPTS_DIR}" | printAndLog
if [ -d "${SCRIPTS_DIR}" ]; then
    printDoneAndLog
    echo -n "Checking for cp4a-script-logs at ${SCRIPT_LOGS_DIR}" | printAndLog
    if [ -d "${SCRIPT_LOGS_DIR}" ]; then
        printDoneAndLog
        echo -n "Gathering cp4a-script-logs" | printAndLog
        cp -r "${SCRIPT_LOGS_DIR}" "${LOGDIR}/cp4a-script-logs"
        printDoneAndLog
    else
        printYellowAndLog "  cp4a-script-logs not found at ${SCRIPT_LOGS_DIR} - skipping    [SKIP]"
    fi
else
    printYellowAndLog "  scripts directory not found at ${SCRIPTS_DIR} - skipping    [SKIP]"
fi

####################################################################################################
# Gather tool version information
####################################################################################################
echo "Gathering tool version information" | printAndLog
VERSION_FILE="${LOGDIR}/tool-versions.log"

# List of simple single-binary tools and their version flags
record_tool_version () {
    local LABEL="${1}"
    local CMD="${2}"
    shift 2
    # remaining args are the version command arguments

    printf -- "----------------------------------------------\n" >> "${VERSION_FILE}"
    if command -v "${CMD}" > /dev/null 2>&1; then
        printf "%s version:\n" "${LABEL}" >> "${VERSION_FILE}"
        "${CMD}" "${@}" >> "${VERSION_FILE}" 2>&1
    else
        printf "Tool %s not found.\n" "${LABEL}" >> "${VERSION_FILE}"
    fi
    printf "\n" >> "${VERSION_FILE}"
}

# Simple tools
record_tool_version "kubectl"  kubectl  version --client
record_tool_version "oc"       oc       version --client
record_tool_version "podman"   podman   version
record_tool_version "docker"   docker   version
record_tool_version "skopeo"   skopeo   --version
record_tool_version "helm"     helm     version
record_tool_version "java"     java     -version
record_tool_version "keytool"  keytool  -version

# oc subcommands — check whether the plugin/built-in exists before running
printf -- "----------------------------------------------\n" >> "${VERSION_FILE}"
if command -v oc > /dev/null 2>&1 && oc mirror version > /dev/null 2>&1; then
    printf "oc mirror version:\n" >> "${VERSION_FILE}"
    oc mirror version >> "${VERSION_FILE}" 2>&1
else
    printf "Tool oc mirror not found.\n" >> "${VERSION_FILE}"
fi
printf "\n" >> "${VERSION_FILE}"

printf -- "----------------------------------------------\n" >> "${VERSION_FILE}"
if command -v oc > /dev/null 2>&1 && oc ibm-pak --version > /dev/null 2>&1; then
    printf "oc ibm-pak version:\n" >> "${VERSION_FILE}"
    oc ibm-pak --version >> "${VERSION_FILE}" 2>&1
else
    printf "Tool oc ibm-pak not found.\n" >> "${VERSION_FILE}"
fi
printf "\n" >> "${VERSION_FILE}"

echo "  Tool version info written to ${VERSION_FILE}" | printAndLog

####################################################################################################
# Gathering finished
####################################################################################################
echo ""

# Sanitise - remove empty files
find "${LOGDIR}" -type f -empty -delete
printGreenAndLog "COMPLETE - Results are in ${LOGDIR}"
