#!/usr/bin/env bash

# Licensed Materials - Property of IBM
# Copyright IBM Corporation 2023. All Rights Reserved
# US Government Users Restricted Rights -
# Use, duplication or disclosure restricted by GSA ADP Schedule Contract with IBM Corp.
#
# This is an internal component, bundled with an official IBM product.
# Please refer to that particular license for additional information.

set -o nounset

# ---------- Command arguments ----------

OC=oc
YQ=yq
ENABLE_LICENSING=0
MINIMAL_RBAC_ENABLED=0
MINIMAL_RBAC=""
CHANNEL="v4.13"
MAINTAINED_CHANNEL="v4.2"
SOURCE="opencloud-operators"
SOURCE_NS="openshift-marketplace"
OPERATOR_NS=""
SERVICES_NS=""
TETHERED_NS=""
EXCLUDED_NS=""
SIZE_PROFILE=""
INSTALL_MODE="Automatic"
PREVIEW_MODE=0
ENABLE_PRIVATE_CATALOG=0
OC_CMD="oc"
DEBUG=0
LICENSE_ACCEPT=0
RETRY_CONFIG_CSCR=0
IS_UPGRADE=0
IS_NOT_COMPLEX_TOPOLOGY=0

# ---------- Command variables ----------

# script base directory
BASE_DIR=$(cd $(dirname "$0")/$(dirname "$(readlink $0)") && pwd -P)

#log file
LOG_FILE="setup_tenant_log_$(date +'%Y%m%d%H%M%S').log"

# counter to keep track of installation steps
STEP=0

# preview mode directory
PREVIEW_DIR="/tmp/setup-tenant-$(date +'%Y%m%d%H%M%S')-preview"

# ---------- Main functions ----------

. ${BASE_DIR}/common/utils.sh
. ${BASE_DIR}/common/cli_compat.sh

function main() {
    parse_arguments "$@"
    save_log "logs" "setup_tenant_log" "$DEBUG"
    trap cleanup_log EXIT
    pre_req
    prepare_preview_mode
    setup_topology
    check_singleton_service
    upgrade_mitigation
    setup_nss
    install_cs_operator
}

function parse_arguments() {
    script_name=`basename ${0}`
    echo "All arguments passed into the ${script_name}: $@"
    echo ""

    # process options
    while [[ "$@" != "" ]]; do
        case "$1" in
        --oc)
            shift
            OC=$1
            ;;
        --yq)
            shift
            YQ=$1
            ;;
        --enable-licensing)
            ENABLE_LICENSING=1
            ;;
        --with-minimal-rbac)
            shift
            MINIMAL_RBAC_ENABLED=1
            MINIMAL_RBAC=$1
            ;;
        --operator-namespace)
            shift
            OPERATOR_NS=$1
            ;;
        --services-namespace)
            shift
            SERVICES_NS=$1
            ;;
        --tethered-namespaces)
            shift
            TETHERED_NS=$1
            ;;
        --excluded-namespaces)
            shift
            EXCLUDED_NS=$1
            ;;
        --license-accept)
            LICENSE_ACCEPT=1
            ;;
        --enable-private-catalog)
            ENABLE_PRIVATE_CATALOG=1
            ;;
        -c | --channel)
            shift
            CHANNEL=$1
            ;;
        -s | --source)
            shift
            SOURCE=$1
            ;;
        -i | --install-mode)
            shift
            INSTALL_MODE=$1
            ;;
        -n | --source-namespace)
            shift
            SOURCE_NS=$1
            ;;
        -p | --size-profile)
            shift
            SIZE_PROFILE=$1
            ;;
        --preview)
            PREVIEW_MODE=1
            ;;
        -v | --debug)
            shift
            DEBUG=$1
            ;;
        -h | --help)
            print_usage
            exit 1
            ;;
        *)
            echo "wildcard"
            ;;
        esac
        shift
    done
    echo ""
}

function print_usage() {
    script_name=`basename ${0}`
    echo "Usage: ${script_name} --license-accept --operator-namespace <bedrock-namespace> [OPTIONS]..."
    echo ""
    echo "Set up an advanced topology tenant for Cloud Pak 3.0 Foundational services."
    echo "The --license-accept and --operator-namespace must be provided."
    echo "See https://www.ibm.com/docs/en/cloud-paks/foundational-services/4.0?topic=online-installing-foundational-services-by-using-script for more information."
    echo ""
    echo "Options:"
    echo "   --oc string                    Optional. File path to oc/kubectl CLI. Default uses oc in your PATH"
    echo "   --yq string                    Optional. File path to yq CLI. Default uses yq in your PATH"
    echo "   --enable-licensing             Optional. Set this flag to install ibm-licensing-operator"
    echo "   --operator-namespace string    Required. Namespace to install Foundational services operator"
    echo "   --services-namespace           Optional. Namespace to install operands of Foundational services, i.e. 'dataplane'. Default is the same as operator-namespace"
    echo "   --tethered-namespaces string   Optional. Add namespaces to this tenant, comma-delimited, e.g. 'ns1,ns2'"
    echo "   --excluded-namespaces string   Optional. Remove namespaces from this tenant, comma-delimited, e.g. 'ns1,ns2'"
    echo "   --license-accept               Required. Set this flag to accept the license agreement"
    echo "   --enable-private-catalog       Optional. Set this flag to use namespace scoped CatalogSource. Default is in openshift-marketplace namespace"
    echo "   --with-minimal-rbac string     Optional. Provide "skip" or file path to the minimal RBAC permissions required by the namespace scope operator for all to be deployed services"
    echo "   -c, --channel string           Optional. Channel for Subscription(s). Default is v4.6"
    echo "   -i, --install-mode string      Optional. InstallPlan Approval Mode. Default is Automatic. Set to Manual for manual approval mode"
    echo "   -s, --source string            Optional. CatalogSource name. This assumes your CatalogSource is already created. Default is opencloud-operators"
    echo "   -n, --namespace string         Optional. Namespace of CatalogSource. Default is openshift-marketplace"
    echo "   --preview                      Optional. Enable preview mode (dry run)"
    echo "   -v, --debug integer            Optional. Verbosity of logs. Default is 0. Set to 1 for debug logs"
    echo "   -h, --help                     Print usage information"
    echo "   -p, --size-profile             Optional. The default profile is starterset. Change the profile to starter, small, medium, or large, if required"
    echo ""
}

function pre_req() {
    title "Start to validate the parameters passed into script... "
    # Check the value of DEBUG
    if [[ "$DEBUG" != "1" && "$DEBUG" != "0" ]]; then
        error "Invalid value for DEBUG. Expected 0 or 1."
    fi

    if [ $PREVIEW_MODE -eq 1 ]; then
        info "Running in preview mode. No actual changes will be made."
    fi

    check_command "${OC}"
    check_command "${YQ}"
    check_yq_version

    # Checking cluster CLI command logged in
    user=$(get_current_user "$OC")
    if [ $? -ne 0 ] || [ -z "$user" ]; then
        error "You must be logged into the Kubernetes cluster from the $OC command line"
    else
        success "$OC command logged in as ${user}"
    fi

    if [ $LICENSE_ACCEPT -ne 1 ]; then
        error "License not accepted. Rerun script with --license-accept flag set. See https://ibm.biz/integration-licenses for more details"
    fi

    # Check INSTALL_MODE
    if [[ "$INSTALL_MODE" != "Automatic" && "$INSTALL_MODE" != "Manual" ]]; then
        error "Invalid INSTALL_MODE: $INSTALL_MODE, allowed values are 'Automatic' or 'Manual'"
    fi

    # Check if channel is semantic vx.y
    if [[ $CHANNEL =~ ^v[0-9]+\.[0-9]+$ ]]; then
        # Check if channel is equal or greater than v4.0
        if [[ $CHANNEL == v[4-9].* || $CHANNEL == v[4-9] ]]; then
            success "Channel $CHANNEL is valid"
        else
            error "Channel $CHANNEL is less than v4.0"
        fi
    elif [[ $CHANNEL == "null" ]]; then
        warning "Channel is not set, default channel from operator bundle will be used"
    else
        error "Channel $CHANNEL is not semantic vx.y"
    fi

    # Check original configurations in main CommonService CR
    default_arguments
    # Block unsupported direct upgrade to v4.19+
    check_upgrade_channel
    # Determine deployment topology
    determine_topology

    # Check profile size
    case "$SIZE_PROFILE" in
    "starterset"|"starter"|"small"|"medium"|"large")
        success "Profile size is valid."
        ;;
    "")
        SIZE_PROFILE="starterset"
        success "Profile size is not specified. Use default value: $SIZE_PROFILE"
        ;;
    *)
        error " '$SIZE_PROFILE' is not a valid value for profile. Allowed values are 'starterset', 'starter', 'small', 'medium', and 'large'."
        ;;
    esac

    if [ "$OPERATOR_NS" == "" ]; then
        error "Must provide operator namespace, please specify argument --operator-namespace"
    fi

    if [[ "$SERVICES_NS" == "" && "$TETHERED_NS" == "" && "$EXCLUDED_NS" == "" && $IS_UPGRADE -eq 0 ]]; then
        error "Must provide additional namespaces, either --services-namespace, --tethered-namespaces, or --excluded-namespaces"
    fi

    if [[ "$SERVICES_NS" == "$OPERATOR_NS" && "$TETHERED_NS" == "" && "$EXCLUDED_NS" == "" && $IS_UPGRADE -eq 0 ]]; then
        error "Must provide additional namespaces for --tethered-namespaces or --excluded-namespaces when services-namespace is the same as operator-namespace"
    fi

    if [[ "$TETHERED_NS" == "$OPERATOR_NS" || "$TETHERED_NS" == "$SERVICES_NS" ]]; then
        error "Must provide additional namespaces for --tethered-namespaces, different from operator-namespace and services-namespace"
    fi

    # When Common Service channel is less than v4.2, maintained channel is the same as CS channel (e.g., v4.1 or v4.0)
    # When Common Service channel is between v4.2 and v4.12, maintained channel is pinned at v4.2
    # When Common Service  channel is greater than v4.12, maintained channel is pinned at v4.3
    IFS='.' read -r channel_major channel_minor <<< "${CHANNEL#v}"
    IFS='.' read -r maintained_major maintained_minor <<< "${MAINTAINED_CHANNEL#v}"

    if (( channel_major < maintained_major )) || { (( channel_major == maintained_major )) && (( channel_minor < maintained_minor )); }; then
        MAINTAINED_CHANNEL="$CHANNEL"
    elif (( channel_major == 4 )) && (( channel_minor > 12 )); then
        MAINTAINED_CHANNEL="v4.3"
    fi

    # Check if the file path to the minimal RBAC permissions exists
    if [[ $MINIMAL_RBAC_ENABLED -eq 1 ]]; then
        if [[ ! -f "$MINIMAL_RBAC" ]] && [[ "$MINIMAL_RBAC" != "skip" ]] ; then
            error "File $MINIMAL_RBAC does not exist"
        fi
    fi

    # Check public CatalogSource and CatalogSource Namespace
    validate_cs_catalogsource
    echo ""
}

# Block upgrade to v4.19+ if the existing ibm-common-service-operator channel is v3.x or lower than v4.6
function check_upgrade_channel() {
    if [[ "$CHANNEL" == "null" ]]; then
        return
    fi

    local cs_sub=$(fetch_sub_from_package ibm-common-service-operator ${OPERATOR_NS})
    if [[ -z "$cs_sub" ]]; then
        return
    fi

    local existing_cs_channel=$(${OC} get subscription.operators.coreos.com "$cs_sub" -n "${OPERATOR_NS}" -o jsonpath='{.spec.channel}' --ignore-not-found)
    if [[ -z "$existing_cs_channel" ]]; then
        return
    fi

    IFS='.' read -r _ex_major _ex_minor <<< "${existing_cs_channel#v}"
    IFS='.' read -r _tgt_major _tgt_minor <<< "${CHANNEL#v}"

    local _is_old_channel=0
    # existing channel is v3.x or any major < 4
    if (( _ex_major < 4 )); then
        _is_old_channel=1
    # existing channel is v4.0 through v4.5
    elif (( _ex_major == 4 )) && (( _ex_minor < 6 )); then
        _is_old_channel=1
    fi

    # target channel is v4.19 or higher
    local _is_target_419plus=0
    if (( _tgt_major > 4 )); then
        _is_target_419plus=1
    elif (( _tgt_major == 4 )) && (( _tgt_minor >= 19 )); then
        _is_target_419plus=1
    fi

    if [[ $_is_old_channel -eq 1 && $_is_target_419plus -eq 1 ]]; then
        error "Upgrade blocked: existing ibm-common-service-operator channel '${existing_cs_channel}' is v3.x or lower than v4.6. Direct upgrade to ${CHANNEL} is not supported. Please upgrade incrementally to at least v4.6 before upgrading to ${CHANNEL}."
    fi
}

function default_arguments() {
    # check if CommonService CRD exists in cluster
    local is_CS_CRD_exist=$((${OC} get commonservice -n ${OPERATOR_NS} --ignore-not-found > /dev/null && echo exists) || echo fail)
    if [[ "$is_CS_CRD_exist" == "exists" ]]; then
        local result=$("${OC}" get commonservice common-service -n ${OPERATOR_NS} -o yaml --ignore-not-found)
        if [[ ! -z "$result" ]]; then

            tmp_services_ns=$("${YQ}" eval '.spec.servicesNamespace' - <<< "$result")
            tmp_size_profile=$("${YQ}" eval '.spec.size' - <<< "$result")

            if [[ "$SERVICES_NS" == "" ]] && [[ "$tmp_services_ns" != "" ]] && [[ "$tmp_services_ns" != "null" ]]; then
                SERVICES_NS=$("${YQ}" eval '.spec.servicesNamespace' - <<< "$result")
            fi
            if [[ "$SIZE_PROFILE" == "" ]] && [[ "$tmp_size_profile" != "" ]] && [[ "$tmp_size_profile" != "null" ]]; then
                SIZE_PROFILE=$("${YQ}" eval '.spec.size' - <<< "$result")
            fi
            # if main CommonService CR exists, then defaulting from it, and it is a upgrade scenario, simple topology will be accepted
            IS_UPGRADE=1
        else
            info "CommonService CRD exists but main CommonService CR does not exist, skipping defaulting from original CommonService CR\n"
        fi

        # if CommonService CRD exists and subscription of common-service-operator exists, simple topology will be accepted
        local cs_sub=$(fetch_sub_from_package ibm-common-service-operator ${OPERATOR_NS})
        if [[ "$cs_sub" != "" ]]; then
            info "ibm-common-service-operator subscription exists, it is upgrade scenario\n"
            IS_UPGRADE=1
        fi
    else
        info "CommonService CRD does not exist, skipping defaulting from original CommonService CR\n"
    fi

    # Assign default values when not specified
    if [[ "$SERVICES_NS" == "" ]]; then
        SERVICES_NS=$OPERATOR_NS
    fi
}

# It is a simple topology if and only if:
# operator namespace is the same as services namespace or services namespace is empty
# there is no tethered namespaces, then it is a simple topology
# there is no excluded namespaces, then it is a simple topology

# It is a complex topology as long as:
# number of nss in ConfigMap is greater than 1
function determine_topology() {
    local is_all_ns=0
    local nss_cm=$(${OC} get configmap namespace-scope -n ${OPERATOR_NS} -o yaml --ignore-not-found)
    if [[ ! -z "$nss_cm" ]]; then
        local nss=$("${YQ}" eval '.data.namespaces' - <<< "$nss_cm")
        if [[ "$nss" == "" ]]; then
            is_all_ns=1
        fi
        # check number of elements in nss string which is comma separated
        local nss_count=$(echo $nss | tr "," "\n" | wc -l)
        # if nss_count is greater than 1, then it is a complex topology
        if [[ $nss_count -gt 1 ]]; then
            IS_NOT_COMPLEX_TOPOLOGY=0
            return
        fi
    fi

    # if nss is empty, nss_count is not greater than 1 and services namespace is different operator namespace, then it is a all namespaces topology
    if [[ $is_all_ns -eq 1 ]] && [[ "$SERVICES_NS" != "$OPERATOR_NS" ]]; then
        IS_NOT_COMPLEX_TOPOLOGY=1
        warning "It is all namespaces topology\n"
        # TETHERED_NS or EXCLUDED_NS is not allowed in all namespaces topology
        if [[ "$TETHERED_NS" != "" ]]; then
            error "--tethered-namespaces is not allowed in all namespaces topology\n"
        fi
        if [[ "$EXCLUDED_NS" != "" ]]; then
            error "--excluded-namespaces is not allowed in all namespaces topology\n"
        fi
        return
    fi

    # if nss_count is not greater than 1 and services namespace is the same as operator namespace, then it is a simple topology
    if [[ "$SERVICES_NS" == "$OPERATOR_NS" || "$SERVICES_NS" == "" ]] && [[ "$TETHERED_NS" == "" ]] && [[ "$EXCLUDED_NS" == "" ]]; then
        IS_NOT_COMPLEX_TOPOLOGY=1
        warning "It is simple namespace topology\n"
        return
    fi
}

# Validate ibm-common-service-operator CatalogSource and CatalogSourceNamespace
function validate_cs_catalogsource() {
    if [ $ENABLE_PRIVATE_CATALOG -eq 1 ]; then
        SOURCE_NS=$OPERATOR_NS
    fi

    validate_operator_catalogsource "ibm-common-service-operator" $OPERATOR_NS $SOURCE $SOURCE_NS $CHANNEL SOURCE SOURCE_NS
}

function create_ns_list() {
    for ns in $OPERATOR_NS $SERVICES_NS ${TETHERED_NS//,/ }; do
        create_namespace $ns
        if [ $? -ne 0 ]; then
            error "Namespace $ns cannot be created, please ensure user $user has proper permission to create namepace\n"
        fi
    done
}

function setup_topology() {
    create_ns_list
    target=$(cat <<EOF

  targetNamespaces:
    - $OPERATOR_NS
EOF
)
    create_operator_group "common-service" "$OPERATOR_NS" "$target"
    if [ $? -ne 0 ]; then
        error "Operatorgroup cannot be created in namespace $OPERATOR_NS, please ensure user $user has proper permission to create Operatorgroup\n"
    fi
}

function check_singleton_service() {
    check_cert_manager "cert-manager" "$OPERATOR_NS"
    if [ $ENABLE_LICENSING -eq 1 ]; then
        check_licensing
        if [ $? -ne 0 ]; then
            error "ibm-licensing is not found or having more than one\n"
        fi
    fi
}

function install_nss() {
    title "Checking whether Namespace Scope operator exist..."

    is_sub_exist "ibm-namespace-scope-operator" "$OPERATOR_NS"
    if [ $? -eq 0 ]; then
        warning "There is an ibm-namespace-scope-operator subscription already deployed\n"
        if [ $PREVIEW_MODE -eq 0 ]; then
            update_operator "ibm-namespace-scope-operator" "$OPERATOR_NS" $MAINTAINED_CHANNEL $SOURCE $SOURCE_NS $INSTALL_MODE
            wait_for_operator_upgrade $OPERATOR_NS "ibm-namespace-scope-operator" $MAINTAINED_CHANNEL $INSTALL_MODE
        fi
    else
        create_subscription "ibm-namespace-scope-operator" "$OPERATOR_NS" "$MAINTAINED_CHANNEL" "ibm-namespace-scope-operator" "${SOURCE}" "${SOURCE_NS}" "${INSTALL_MODE}"
    fi

    if [ $PREVIEW_MODE -eq 0 ]; then
        wait_for_csv "$OPERATOR_NS" "ibm-namespace-scope-operator"
        wait_for_operator "$OPERATOR_NS" "ibm-namespace-scope-operator"

        # NSS operator only caches ConfigMaps with label managedby-namespace-scope=true.
        # If namespace-scope ConfigMap was pre-created without the label, NSS fails with 'already exists'.
        if [[ ! -z "$(${OC} get configmap namespace-scope -n ${OPERATOR_NS} --ignore-not-found -o name)" ]]; then
            ${OC} label configmap namespace-scope -n ${OPERATOR_NS} managedby-namespace-scope=true --overwrite
        fi
    fi

    # namespaceMembers should at least have Bedrock operators' namespace
    local ns=$(cat <<EOF

    - $OPERATOR_NS
EOF
    )

    title "Adding the tethered optional namespaces and removing excluded namespaces for a tenant to namespaceMembers..."
    # add the tethered optional namespaces for a tenant to namespaceMembers
    # ${TETHERED_NS} is comma delimited, so need to replace commas with space
    if [ $PREVIEW_MODE -eq 0 ]; then
        nss_exists=$(${OC} get nss common-service -n $OPERATOR_NS --ignore-not-found)
    fi

    if [[ ! -z "$nss_exists" ]]; then
        debug1 "NamspaceScope common-service exists in namespace $OPERATOR_NS."
        existing_ns=$(${OC} get nss common-service -n $OPERATOR_NS -o=jsonpath='{.spec.namespaceMembers}' | tr -d \" | tr -d [ | tr -d ])
        existing_ns="${existing_ns//,/ }"

        # remove the excluded namespaces from the list
        if [[ $EXCLUDED_NS != "" ]]; then
            info "Removing excluded namespaces from common-service NamespaceScope"
            remove_ns="${EXCLUDED_NS//,/ }"
            tmp_ns_list=""
            for namespace in $existing_ns
            do
                # check if namespace is in the list of excluded namespaces
                contains_ns=$([[ ${remove_ns[@]} =~ $namespace ]] || echo "false")
                if [[ $contains_ns == "false" ]]; then
                    if [[ $tmp_ns_list == "" ]]; then
                        tmp_ns_list="${namespace}"
                    else
                        tmp_ns_list="${tmp_ns_list} ${namespace}"
                    fi
                fi
            done
            existing_ns="${tmp_ns_list}"
        fi
        new_ns_list=$(echo ${existing_ns} ${TETHERED_NS//,/ } ${SERVICES_NS} | tr ' ' '\n' | sort -u | tr '\n' ' ' | sed 's/ $//')
    else
        new_ns_list=$(echo ${TETHERED_NS//,/ } ${SERVICES_NS} | tr ' ' '\n' | sort -u | tr '\n' ' ' | sed 's/ $//')
    fi
    debug1 "List of namespaces for common-service NSS ${new_ns_list}"

    # add the new namespaces from list of common-service NSS to namespaceMembers
    for n in ${new_ns_list}; do
        if [[ $n == $OPERATOR_NS ]]; then
            continue
        fi
        local ns=$ns$(cat <<EOF

    - $n
EOF
    )
    done

    debug1 "Format of namespaceMembers to be added: $ns\n"

    configure_nss_kind "$ns"
    if [ $? -ne 0 ]; then
        error "Failed to create NSS CR in ${OPERATOR_NS}"
    fi
    accept_license "namespacescope" "$OPERATOR_NS" "common-service"
}

function authorize_nss() {

    if [ $MINIMAL_RBAC_ENABLED -eq 0 ]; then
        cat <<EOF > ${PREVIEW_DIR}/role.yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: nss-managed-role-from-$OPERATOR_NS
  namespace: ns_to_replace
rules:
- apiGroups:
  - "*"
  resources:
  - "*"
  verbs:
  - create
  - delete
  - get
  - list
  - patch
  - update
  - watch
  - deletecollection
EOF
    else
        if [[ "$MINIMAL_RBAC" == "skip" ]]; then
            warning "Skipping creating minimal RBAC for NSS\n"
            return
        fi
        debug1 "Creating nss minimal rbac role from $MINIMAL_RBAC:\n"
        cat ${MINIMAL_RBAC} | sed "s/^.*name: .*/  name: nss-managed-role-from-$OPERATOR_NS/g" > ${PREVIEW_DIR}/role.yaml
    fi

    cat <<EOF > ${PREVIEW_DIR}/rolebinding.yaml
kind: RoleBinding
apiVersion: rbac.authorization.k8s.io/v1
metadata:
  name: nss-managed-role-from-$OPERATOR_NS
  namespace: ns_to_replace
subjects:
- kind: ServiceAccount
  name: ibm-namespace-scope-operator
  namespace: $OPERATOR_NS
roleRef:
  kind: Role
  name: nss-managed-role-from-$OPERATOR_NS
  apiGroup: rbac.authorization.k8s.io
EOF

    title "Checking and authorizing NSS to all namespaces in tenant..."
    existing_ns=$(${OC} get nss common-service -n $OPERATOR_NS -o=jsonpath='{.spec.namespaceMembers}' | tr -d \" | tr -d [ | tr -d ])
    for ns in ${existing_ns//,/ }; do
        if [[ $($OC get RoleBinding nss-managed-role-from-$OPERATOR_NS -n $ns 2>/dev/null) != "" ]] && [[ $($OC get Role nss-managed-role-from-$OPERATOR_NS -n $ns 2>/dev/null) != "" ]];then
            if [ $MINIMAL_RBAC_ENABLED -eq 1 ]; then
                debug1 "Overwriting existing Role nss-managed-role-from-$OPERATOR_NS in $ns\n"
                local role=$(cat ${PREVIEW_DIR}/role.yaml | sed "s/ns_to_replace/$ns/g")
                debug1 "$role"
                echo ""
                echo "$role" | ${OC_CMD} apply -f -
                if [[ $? -ne 0 ]]; then
                    error "Failed to update Role for NSS in namespace $ns, please check if user has proper permission\n"
                fi
            else
                info "Role and RoleBinding nss-managed-role-from-$OPERATOR_NS is already existed in $ns, skip creating\n"
            fi
        else
            debug1 "Creating following Role:\n"
            local role=$(cat ${PREVIEW_DIR}/role.yaml | sed "s/ns_to_replace/$ns/g")
            debug1 "$role"
            echo ""
            echo "$role" | ${OC_CMD} apply -f -
            if [[ $? -ne 0 ]]; then
                error "Failed to create Role for NSS in namespace $ns, please check if user has proper permission to create role\n"
            fi

            if [ $PREVIEW_MODE -eq 0 ]; then
                wait_for_role $ns nss-managed-role-from-$OPERATOR_NS
            else
                info "Preview mode is on, skip waiting for role\n"
            fi

            debug1 "Creating following RoleBinding:\n"
            local rb=$(cat ${PREVIEW_DIR}/rolebinding.yaml | sed "s/ns_to_replace/$ns/g")
            debug1 "$rb"
            echo ""
            echo "$rb" | ${OC_CMD} apply -f -
            if [[ $? -ne 0 ]]; then
                error "Failed to create RoleBinding for NSS in namespace $ns, please check if user has proper permission to create rolebinding\n"
            fi

            if [ $PREVIEW_MODE -eq 0 ]; then
                wait_for_role_binding $ns nss-managed-role-from-$OPERATOR_NS
            else
                info "Preview mode is on, skip waiting for role binding\n"
            fi
        fi
    done
}

function setup_nss() {
    if [[ "$IS_NOT_COMPLEX_TOPOLOGY" -eq 1 ]]; then
        warning "NamespaceScope Configuration is not needed for simple or all namespaces topology, skip NamespaceScope setup\n"
        return
    fi
    install_nss
    authorize_nss
}

function install_cs_operator() {
    title "Installing IBM Foundational services operator into operator namespace ${OPERATOR_NS}..."

    title "Checking if CommonService CRD exists in the cluster..."
    local is_CS_CRD_exist=$(($OC get commonservice -n "$OPERATOR_NS" --ignore-not-found > /dev/null && echo exists) || echo fail)

    if [ "$is_CS_CRD_exist" == "exists" ]; then
        info "CommonService CRD exist\n"
        configure_cs_kind $OPERATOR_NS
    else
        info "CommonService CRD does not exist, installing ibm-common-service-operator first\n"
    fi

    title "Checking whether IBM Common Service operator exist..."
    local pm="ibm-common-service-operator"
    # Fresh install or upgrade CS operator in operator namespace
    is_sub_exist "ibm-common-service-operator" "$OPERATOR_NS"
    if [ $? -eq 0 ]; then
        if [ $PREVIEW_MODE -eq 0 ]; then
            info "There is an ibm-common-service-operator Subscription already\n"
            update_operator $pm $OPERATOR_NS $CHANNEL $SOURCE $SOURCE_NS $INSTALL_MODE
            wait_for_operator_upgrade $OPERATOR_NS $pm $CHANNEL $INSTALL_MODE
        fi
    else
        create_subscription "ibm-common-service-operator" "$OPERATOR_NS" "$CHANNEL" "ibm-common-service-operator" "${SOURCE}" "${SOURCE_NS}" "${INSTALL_MODE}"
    fi

    # Handle the upgrade for CS operator namespace in other namespaces in the tenant
    local ns_list=$(${OC} get configmap namespace-scope -n ${OPERATOR_NS} -o jsonpath='{.data.namespaces}' --ignore-not-found)
    if [[ -z "$ns_list" ]]; then
        warning "Not found ConfigMap namespace-scope in namespace ${OPERATOR_NS}"
    else
        for ns in ${ns_list//,/ }; do
            if [[ "$ns" != "$OPERATOR_NS" ]]; then
                local key="${pm}.${ns}"
                local length_limited_key=$(echo ${key:0:63})
                local sub_name=$(${OC} get subscription.operators.coreos.com -n ${ns} -l operators.coreos.com/${length_limited_key}='' --no-headers | awk '{print $1}')
                if [ ! -z "$sub_name" ]; then
                    op_source=$SOURCE
                    op_source_ns=$SOURCE_NS
                    if [ $ENABLE_PRIVATE_CATALOG -eq 1 ]; then
                        op_source_ns=$ns
                    fi
                    # config commonservice operator_namespace and service_namespace
                    configure_cs_kind $ns
                    # upgrade operator
                    warning "Found another ibm-common-service-operator subscription in namespace $ns, please make sure it is needed for CloudPak, checking upgrade...\n"
                    validate_operator_catalogsource $pm $ns $op_source $op_source_ns $CHANNEL op_source op_source_ns
                    update_operator $pm $ns $CHANNEL $op_source $op_source_ns $INSTALL_MODE
                    wait_for_operator_upgrade $ns $pm $CHANNEL $INSTALL_MODE
                fi
            fi
        done
    fi

    if [ $PREVIEW_MODE -eq 0 ]; then
        wait_for_csv "$OPERATOR_NS" "ibm-common-service-operator"
        if [[ $IS_NOT_COMPLEX_TOPOLOGY -eq 0 ]]; then
            wait_for_nss_patch "$OPERATOR_NS" "ibm-common-service-operator"
        fi
        wait_for_operator "$OPERATOR_NS" "ibm-common-service-operator"
        accept_license "commonservice" "$OPERATOR_NS" "common-service"
    else
        info "Preview mode is on, skip waiting for operator and webhook being ready\n"
    fi

    if [ "$is_CS_CRD_exist" == "fail" ] || [ $RETRY_CONFIG_CSCR -eq 1 ]; then
        RETRY_CONFIG_CSCR=1
        configure_cs_kind $OPERATOR_NS
    fi

    # Checking master CommonService CR status
    if [ $PREVIEW_MODE -eq 0 ]; then
        wait_for_csv "$OPERATOR_NS" "ibm-odlm"
        wait_for_operator "$OPERATOR_NS" "operand-deployment-lifecycle-manager"
        wait_for_cscr_status "$OPERATOR_NS" "common-service"
    fi
}

function configure_nss_kind() {
    local members=$1

    title "Configuring NamespaceScope CR in $OPERATOR_NS..."
    if [[ $($OC get NamespaceScope common-service -n $OPERATOR_NS 2>/dev/null) != "" ]];then
        info "NamespaceScope CR is already deployed in $OPERATOR_NS\n"
    else
        info "Creating the NamespaceScope object:\n"
    fi

    cat <<EOF > ${PREVIEW_DIR}/namespacescope.yaml
apiVersion: operator.ibm.com/v1
kind: NamespaceScope
metadata:
  name: common-service
  namespace: $OPERATOR_NS
spec:
  csvInjector:
    enable: true
  namespaceMembers: $members
  restartLabels:
    intent: projected
EOF

    cat ${PREVIEW_DIR}/namespacescope.yaml
    echo ""
    cat "${PREVIEW_DIR}/namespacescope.yaml" | ${OC_CMD} apply -f -
}

function configure_cs_kind() {
    local ns=$1
    local retries=10
    local delay=30

    title "Configuring CommonService CR in $ns..."
    result=$("${OC}" get commonservice common-service -n ${ns} -o yaml --ignore-not-found)
    if [[ ! -z "${result}" ]]; then
        info "Configuring CommonService CR common-service in $ns\n"
        ${OC} get commonservice common-service -n "${ns}" -o yaml | ${YQ} eval '.spec += {"operatorNamespace": "'${OPERATOR_NS}'", "servicesNamespace": "'${SERVICES_NS}'", "size": "'${SIZE_PROFILE}'"}' > ${PREVIEW_DIR}/commonservice.yaml
        ${YQ} -i eval 'select(.kind == "CommonService") | del(.metadata.resourceVersion) | del(.metadata.uid) | del(.metadata.creationTimestamp) | del(.metadata.generation)' ${PREVIEW_DIR}/commonservice.yaml
    else
        info "Creating the CommonService object:\n"
        cat <<EOF > ${PREVIEW_DIR}/commonservice.yaml
apiVersion: operator.ibm.com/v3
kind: CommonService
metadata:
  name: common-service
  namespace: $ns
spec:
  operatorNamespace: $OPERATOR_NS
  servicesNamespace: $SERVICES_NS
  size: $SIZE_PROFILE
EOF
    fi

    cat ${PREVIEW_DIR}/commonservice.yaml
    echo ""

    while [ $retries -gt 0 ]; do
        # Wait for the operator pod to be ready by 60s if ibm-common-service-operator subscription exists
        is_sub_exist "ibm-common-service-operator" "$OPERATOR_NS"
        if [ $? -eq 0 ]; then
            ${OC} -n ${OPERATOR_NS} wait --for=condition=Ready pod -l name=ibm-common-service-operator --timeout=60s 2> /dev/null
            if [[ $? -eq 0 ]]; then
                debug1 "ibm-common-service-operator pod is ready\n"
            else
                warning "ibm-common-service-operator pod is not ready, retry it in ${delay} seconds...\n"
                sleep ${delay}
                retries=$((retries-1))
                continue
            fi
        fi

        # Get the resource version of the CommonService CR from the cluster
        # and update the resource version in the file
        local resource_version=$(${OC} get commonservice common-service -n ${OPERATOR_NS} -o jsonpath='{.metadata.resourceVersion}' --ignore-not-found)
        if [[ -n "${resource_version}" ]]; then
            debug1 "Updating resourceVersion in commonservice.yaml to ${resource_version}\n"
            ${YQ} -i eval '.metadata.resourceVersion = "'${resource_version}'"' ${PREVIEW_DIR}/commonservice.yaml    
        fi

        cat "${PREVIEW_DIR}/commonservice.yaml" | ${OC_CMD} apply -f -

        # Check if the patch was successful
        if [[ $? -eq 0 ]]; then
            operator_ns_in_cr=$(${OC} get commonservice common-service -n ${ns} -o yaml | "${YQ}" '.spec.operatorNamespace')
            services_ns_in_cr=$(${OC} get commonservice common-service -n ${ns} -o yaml | "${YQ}" '.spec.servicesNamespace')
            if [[ "$operator_ns_in_cr" == "$OPERATOR_NS" ]] && [[ "$services_ns_in_cr" == "$SERVICES_NS" ]]; then
                success "Successfully patched CommonService CR in ${ns}"
                break
            else
                warning "Expected OperatorNamespace is ${OPERATOR_NS}, but existing value is ${operator_ns_in_cr} in CommonService CR, retry it in ${delay} seconds..."
                warning "Expected ServicesNamespace is ${SERVICES_NS}, but existing value is ${services_ns_in_cr} in CommonService CR, retry it in ${delay} seconds..."
                retries=$((retries-1))
            fi
        else
            warning "Failed to patch CommonService CR in ${ns}, retry it in ${delay} seconds..."
            sleep ${delay}
            retries=$((retries-1))
        fi

    done

    if [ $retries -eq 0 ] && [ $RETRY_CONFIG_CSCR -eq 1 ]; then
        error "Fail to patch CommonService CR in ${OPERATOR_NS}\n"
    fi

    if [ $retries -eq 0 ] && [ $RETRY_CONFIG_CSCR -eq 0 ]; then
        warning "Fail to patch CommonService CR in ${OPERATOR_NS}, try to install cs-operator first"
        RETRY_CONFIG_CSCR=1
    fi
}

# Delete release 4.0.x CSV to unblock the upgrade from v4.0.0 -> v4.0.1 -> v4.1.0
function upgrade_mitigation() {
    # When it is upgrade scenario, and it is complex toppology, then do the mitigation
    if [[ $IS_UPGRADE -eq 1 && $IS_NOT_COMPLEX_TOPOLOGY -eq 0 ]]; then
        local package_name="ibm-common-service-operator"
        local key="${package_name}.${OPERATOR_NS}"
        local length_limited_key=$(echo ${key:0:63})
        local sub_name=$(${OC} get subscription.operators.coreos.com -n ${OPERATOR_NS} -l operators.coreos.com/${length_limited_key}='' --no-headers | awk '{print $1}')
        local csv_name=$(${OC} get subscription.operators.coreos.com ${sub_name} -n ${OPERATOR_NS} --ignore-not-found -o jsonpath={.status.installedCSV})
        if [[ ! -z ${csv_name} ]]; then
            local csv_deleted=$(${OC} get csv -n ${OPERATOR_NS} --ignore-not-found -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | grep ibm-common-service-operator | grep -v ${csv_name})
            for csv in ${csv_deleted}; do
                # only delete csv named ibm-common-service-operator.v4.0.1 or ibm-common-service-operator.v4.0.0 for upgrade mitigation
                if [[ ${csv} == *"ibm-common-service-operator.v4.0.1"* ]] || [[ ${csv} == *"ibm-common-service-operator.v4.0.0"* ]]; then
                    warning "Delete CSV ${csv} in ${OPERATOR_NS} for upgrade mitigation\n"
                    ${OC} delete csv ${csv} -n ${OPERATOR_NS}
                fi
            done
        fi
    fi
}

main $*
