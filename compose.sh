#!/usr/bin/env bash
set -euo pipefail

root_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=config.sh
source "$root_dir/config.sh"
load_config "$root_dir"

for argument in "$@"; do
    case "$argument" in
        *observability*|alloy)
            validate_observability_config
            ;;
    esac
done

exec docker compose --project-directory "$root_dir" --env-file "$root_dir/.env" "$@"
