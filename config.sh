#!/usr/bin/env bash

# Shared by the project entry points. Values use unquoted KEY=value syntax.
load_config() {
    local root=$1
    local key value line
    local -A seen=()
    local -a required=(
        LLDAP_CONTAINER_NAME
        LLDAP_LDAPS_BIND_ADDRESS
        LLDAP_LDAPS_PORT
        LLDAP_ADMIN_UI_BIND_ADDRESS
        LLDAP_ADMIN_UI_PORT
        LLDAP_CERT_DNS_NAMES
        LLDAP_CERT_IP_ADDRESSES
        LLDAP_BASE_DN
        AUDIT_PORT
        LLDAP_UPSTREAM
        SERVICE_ACCOUNT_USERNAME
        SERVICE_ACCOUNT_PASSWORD_FILE
        LLDAP_INITIAL_ADMIN_PASSWORD
        LLDAP_JWT_SECRET
        LLDAP_KEY_SEED
        HEARTBEAT_INTERVAL_MS
        MAX_BODY_BYTES
        UPSTREAM_TIMEOUT_MS
        LLDAP_PROJECT_NAME
        LLDAP_HOSTNAME
        LLDAP_CORE_NETWORK_NAME
        LLDAP_CA_COMMON_NAME
        AUDIT_IMAGE
        AUDIT_CONTAINER_NAME
        BOOTSTRAP_GROUPS
        BACKEND_LOOKUP_USERNAME
        BACKEND_LOOKUP_EMAIL
        BACKEND_LOOKUP_DISPLAY_NAME
        BACKEND_LOOKUP_FIRST_NAME
        BACKEND_LOOKUP_LAST_NAME
        SERVICE_ACCOUNT_EMAIL
        SERVICE_ACCOUNT_DISPLAY_NAME
        SERVICE_ACCOUNT_FIRST_NAME
        SERVICE_ACCOUNT_LAST_NAME
    )

    if [[ ! -f "$root/.env" ]]; then
        printf 'Missing %s/.env. Copy .env.example to .env and configure it.\n' "$root" >&2
        return 1
    fi

    # Remove inherited project values, including Compose control variables.
    for key in "${!LLDAP_@}" "${!LOKI_@}" "${!DEPLOYMENT_@}" "${!COMPOSE_@}" \
        "${!AUDIT_@}" "${!BACKEND_LOOKUP_@}" "${!SERVICE_ACCOUNT_@}" \
        BOOTSTRAP_GROUPS ALLOY_CONTAINER_NAME GRAFANA_INGRESS_NETWORK_NAME \
        HEARTBEAT_INTERVAL_MS MAX_BODY_BYTES UPSTREAM_TIMEOUT_MS; do
        [[ -z "$key" ]] || unset "$key"
    done

    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ -z "$line" || "$line" == \#* ]]; then
            continue
        fi
        if [[ ! "$line" =~ ^([A-Z][A-Z0-9_]*)=(.*)$ ]]; then
            printf 'Invalid .env entry. Use unquoted KEY=value syntax: %s\n' "${line%%=*}" >&2
            return 1
        fi
        key=${BASH_REMATCH[1]}
        value=${BASH_REMATCH[2]}
        case "$key" in
            LLDAP_CONTAINER_NAME|LLDAP_LDAPS_BIND_ADDRESS|LLDAP_LDAPS_PORT|\
            LLDAP_ADMIN_UI_BIND_ADDRESS|LLDAP_ADMIN_UI_PORT|\
            LLDAP_CERT_DNS_NAMES|LLDAP_CERT_IP_ADDRESSES|LLDAP_BASE_DN|\
            AUDIT_PORT|LLDAP_UPSTREAM|SERVICE_ACCOUNT_USERNAME|\
            SERVICE_ACCOUNT_PASSWORD_FILE|LLDAP_INITIAL_ADMIN_PASSWORD|LLDAP_JWT_SECRET|LLDAP_KEY_SEED|\
            HEARTBEAT_INTERVAL_MS|MAX_BODY_BYTES|UPSTREAM_TIMEOUT_MS|\
            DEPLOYMENT_ENVIRONMENT|DEPLOYMENT_HOST|LOKI_WRITE_URL|\
            LOKI_CA_HOST_FILE|LOKI_CA_FILE|LLDAP_LOG_CONTAINER_REGEX|\
            LLDAP_PROJECT_NAME|LLDAP_HOSTNAME|LLDAP_CORE_NETWORK_NAME|LLDAP_CA_COMMON_NAME|\
            AUDIT_IMAGE|AUDIT_CONTAINER_NAME|ALLOY_CONTAINER_NAME|GRAFANA_INGRESS_NETWORK_NAME|\
            BOOTSTRAP_GROUPS|BACKEND_LOOKUP_USERNAME|BACKEND_LOOKUP_EMAIL|\
            BACKEND_LOOKUP_DISPLAY_NAME|BACKEND_LOOKUP_FIRST_NAME|BACKEND_LOOKUP_LAST_NAME|\
            SERVICE_ACCOUNT_EMAIL|SERVICE_ACCOUNT_DISPLAY_NAME|\
            SERVICE_ACCOUNT_FIRST_NAME|SERVICE_ACCOUNT_LAST_NAME)
                ;;
            *)
                printf 'Unknown variable %s in .env. See .env.example for supported settings.\n' "$key" >&2
                return 1
                ;;
        esac
        if [[ -v "seen[$key]" ]]; then
            printf 'Duplicate variable %s in .env. Keep one value per variable.\n' "$key" >&2
            return 1
        fi
        seen[$key]=1
        if [[ "$value" == *\$* || "$value" == *\`* ||
            "$value" == *\"* || "$value" == *\'* ||
            "$value" == [[:space:]]* || "$value" == *[[:space:]] ||
            "$value" == *$'\t'* || "$value" == *\#* ]]; then
            printf 'Unsupported .env entry: %s. Use literal, unquoted values; pass Compose options to compose.sh.\n' "$key" >&2
            return 1
        fi
        export "$key=$value"
    done < "$root/.env"

    for key in "${required[@]}"; do
        if [[ ! -v "$key" || -z "${!key}" ]]; then
            printf 'Required variable %s is missing or empty in .env. See .env.example for its value.\n' "$key" >&2
            return 1
        fi
    done

    for key in LLDAP_LDAPS_PORT LLDAP_ADMIN_UI_PORT AUDIT_PORT \
        HEARTBEAT_INTERVAL_MS MAX_BODY_BYTES UPSTREAM_TIMEOUT_MS; do
        value=${!key}
        if [[ ! "$value" =~ ^[1-9][0-9]{0,9}$ ]] || (( value > 2147483647 )); then
            printf '%s in .env must be an integer from 1 to 2147483647.\n' "$key" >&2
            return 1
        fi
        if [[ "$key" == *PORT ]] && (( value > 65535 )); then
            printf '%s in .env must be a port from 1 to 65535.\n' "$key" >&2
            return 1
        fi
    done

    if [[ ! "$LLDAP_UPSTREAM" =~ ^https?://[^[:space:]/]+ ]]; then
        printf 'LLDAP_UPSTREAM in .env must be an HTTP or HTTPS URL.\n' >&2
        return 1
    fi

    if [[ ! "$BOOTSTRAP_GROUPS" =~ ^[A-Za-z0-9_.-]+(,[A-Za-z0-9_.-]+)*$ ]]; then
        printf 'BOOTSTRAP_GROUPS in .env must contain comma-separated group names without spaces.\n' >&2
        return 1
    fi

    if [[ "$LLDAP_CA_COMMON_NAME" == */* ]]; then
        printf 'LLDAP_CA_COMMON_NAME in .env must not contain /.\n' >&2
        return 1
    fi
}

validate_observability_config() {
    local key
    for key in DEPLOYMENT_ENVIRONMENT DEPLOYMENT_HOST LOKI_WRITE_URL \
        LOKI_CA_HOST_FILE LOKI_CA_FILE \
        ALLOY_CONTAINER_NAME LLDAP_LOG_CONTAINER_REGEX; do
        if [[ ! -v "$key" || -z "${!key}" ]]; then
            printf 'Required observability variable %s is missing or empty in .env. See .env.example.\n' "$key" >&2
            return 1
        fi
    done
    if [[ ! "$LOKI_WRITE_URL" =~ ^https?://[^[:space:]/]+ ]]; then
        printf 'LOKI_WRITE_URL in .env must be an HTTP or HTTPS URL.\n' >&2
        return 1
    fi
}
