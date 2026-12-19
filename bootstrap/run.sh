#!/usr/bin/env bash
set -euo pipefail

if [[ ! -t 0 ]]; then
    printf '%s\n' 'Bootstrap requires a terminal to enter the current admin password.' >&2
    exit 1
fi
read -r -s -p 'Current admin password: ' LLDAP_ADMIN_PASSWORD
printf '\n'
if [[ -z "$LLDAP_ADMIN_PASSWORD" ]]; then
    printf '%s\n' 'Admin password must not be empty.' >&2
    exit 1
fi
export LLDAP_ADMIN_PASSWORD

work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
patched_script=$work_dir/bootstrap.sh

# shellcheck source=bootstrap/render.sh
source /bootstrap/render.sh
render_bootstrap_config "$work_dir"
export GROUP_CONFIGS_DIR=$work_dir/groups
export USER_CONFIGS_DIR=$work_dir/users

# v0.6.3 can briefly return a null user after an update. Treat that as no current
# memberships so the declarative group assignments can still be applied.
sed 's/\[ \.data\.user\.groups\[\]\.displayName \]/[ (.data.user.groups \/\/ [])[] | .displayName ]/' \
    /app/bootstrap.sh > "$patched_script"

bash "$patched_script"

admin_password=$LLDAP_ADMIN_PASSWORD
token=$(curl --fail --silent --show-error \
    --request POST \
    --url "${LLDAP_URL}/auth/simple/login" \
    --header 'Content-Type: application/json' \
    --data "$(jo -- username="${LLDAP_ADMIN_USERNAME}" password="${admin_password}")" |
    jq --exit-status --raw-output '.token | select(type == "string" and length > 0)')

groups=$(curl --fail --silent --show-error \
    --request POST \
    --url "${LLDAP_URL}/api/graphql" \
    --header "Authorization: Bearer ${token}" \
    --header 'Content-Type: application/json' \
    --data "$(jq --null-input --arg id "$BACKEND_LOOKUP_USERNAME" '{
        query: "query ($id: String!) { user(userId: $id) { groups { displayName } } }",
        variables: {id: $id}
    }')" |
    jq --exit-status --compact-output '[.data.user.groups[].displayName] | sort')

if [[ "$groups" != '["lldap_strict_readonly"]' ]]; then
    printf 'Lookup user group verification failed: %s\n' "$groups" >&2
    exit 1
fi

printf 'Verified %s has only lldap_strict_readonly membership.\n' "$BACKEND_LOOKUP_USERNAME"
