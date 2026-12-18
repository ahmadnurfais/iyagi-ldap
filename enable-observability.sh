#!/usr/bin/env bash
set -euo pipefail

root_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cd "$root_dir"

# shellcheck source=config.sh
source "$root_dir/config.sh"
load_config "$root_dir"
validate_observability_config
"$root_dir/compose.sh" -f docker-compose.yml -f docker-compose.observability.yml "$@" --profile observability config --quiet

mkdir -p secrets alloy-data
chmod 700 secrets

if [[ ! -s secrets/loki-ingest-token ]]; then
    printf '%s\n' 'Missing secrets/loki-ingest-token. Copy the matching credential from the Loki server.' >&2
    exit 1
fi

chmod 600 secrets/loki-ingest-token
"$root_dir/compose.sh" -f docker-compose.yml -f docker-compose.observability.yml "$@" --profile observability up -d alloy

printf '%s\n' 'Alloy log shipping is running.'
