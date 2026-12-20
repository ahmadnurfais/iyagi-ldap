#!/usr/bin/env bash

render_bootstrap_config() {
    local output_dir=$1
    local key prefix
    local -a required=(
        BOOTSTRAP_GROUPS
        BACKEND_LOOKUP_USERNAME
        BACKEND_LOOKUP_PASSWORD
        BACKEND_LOOKUP_EMAIL
        BACKEND_LOOKUP_DISPLAY_NAME
        BACKEND_LOOKUP_FIRST_NAME
        BACKEND_LOOKUP_LAST_NAME
        SERVICE_ACCOUNT_USERNAME
        SERVICE_ACCOUNT_PASSWORD
        SERVICE_ACCOUNT_EMAIL
        SERVICE_ACCOUNT_DISPLAY_NAME
        SERVICE_ACCOUNT_FIRST_NAME
        SERVICE_ACCOUNT_LAST_NAME
    )

    for key in "${required[@]}"; do
        if [[ ! -v "$key" || -z "${!key}" ]]; then
            printf 'Required bootstrap variable %s is missing or empty. Set it in .env.\n' "$key" >&2
            return 1
        fi
    done

    mkdir -p "$output_dir/groups" "$output_dir/users"
    # The upstream bootstrap reader accepts passwords through file paths.
    printf '%s' "$SERVICE_ACCOUNT_PASSWORD" > "$output_dir/audit-password"
    chmod 600 "$output_dir/audit-password"
    printf '%s' "$BACKEND_LOOKUP_PASSWORD" > "$output_dir/lookup-password"
    chmod 600 "$output_dir/lookup-password"
    jq --null-input --arg groups "$BOOTSTRAP_GROUPS" \
        '$groups | split(",")[] | {name: .}' > "$output_dir/groups/groups.json"

    for prefix in BACKEND_LOOKUP SERVICE_ACCOUNT; do
        local username_key=${prefix}_USERNAME
        local email_key=${prefix}_EMAIL
        local display_name_key=${prefix}_DISPLAY_NAME
        local first_name_key=${prefix}_FIRST_NAME
        local last_name_key=${prefix}_LAST_NAME
        local password_file

        case "$prefix" in
            BACKEND_LOOKUP)
                password_file=$output_dir/lookup-password
                ;;
            SERVICE_ACCOUNT)
                password_file=$output_dir/audit-password
                ;;
        esac

        jq --null-input \
            --arg id "${!username_key}" \
            --arg email "${!email_key}" \
            --arg password_file "$password_file" \
            --arg display_name "${!display_name_key}" \
            --arg first_name "${!first_name_key}" \
            --arg last_name "${!last_name_key}" \
            '{
                id: $id,
                email: $email,
                password_file: $password_file,
                displayName: $display_name,
                firstName: $first_name,
                lastName: $last_name,
                groups: ["lldap_strict_readonly"]
            }' > "$output_dir/users/${prefix}.json"
    done
}
