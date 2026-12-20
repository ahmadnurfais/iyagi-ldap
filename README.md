# LLDAP Directory

Directory service with an administration audit proxy and optional log forwarding.

## Components

| Component               | Purpose                                                      |
| ----------------------- | ------------------------------------------------------------ |
| LLDAP                   | Stores identities, credentials, and groups                   |
| LLDAP admin audit proxy | Serves the admin UI and records HTTP administration activity |
| Bootstrap               | Creates required service accounts and groups                 |
| Alloy                   | Forwards container logs to Loki when enabled                 |

## Setup

Requirements: Docker Engine with Compose v2, Bash, and OpenSSL.

```sh
cp .env.example .env
chmod 600 .env
nano .env
./init-lldap.sh
./compose.sh --profile bootstrap run --rm bootstrap
```

The initialization script creates the private CA, server certificate, backend lookup password, data
directories, and the private Docker network. `LLDAP_PROJECT_NAME` names the LLDAP container. The
audit proxy uses `<project>-audit`, Alloy uses `<project>-alloy`, and the private network uses
`<project>-core`. The locally built proxy image is `<project>-audit:local`.

Successful bootstrap ends with:

```text
Verified <BACKEND_LOOKUP_USERNAME> has only lldap_strict_readonly membership.
```

## Configuration

`.env` contains deployment values. `.env.example` lists required settings and example values. Use
unquoted `KEY=value` entries with literal values. Internal spaces are allowed in display names;
leading or trailing whitespace, tabs, and inline comments are unsupported. Shell expansion, quoted
values, and `COMPOSE_*` entries are unsupported. The initial admin password, JWT secret, and key
seed live in `.env`, along with the audit account password; protect it with mode `600`. Only the
backend lookup password remains in `secrets/`.

Set `LLDAP_INITIAL_ADMIN_PASSWORD`, `LLDAP_JWT_SECRET`, and `LLDAP_KEY_SEED` before initialization.
Generate a separate value for each with `openssl rand -hex 32`. Set `SERVICE_ACCOUNT_PASSWORD` for
the audit account with another generated value.

Run Compose through `./compose.sh`. The wrapper loads `.env`, replaces inherited project variables,
and rejects missing, empty, or invalid required values before invoking Docker. Direct
`docker compose` commands bypass the wrapper's checks and allow shell overrides. The Compose files
also reject missing or empty required interpolation values.

`LLDAP_LDAPS_PORT` sets the host LDAP port. Production uses `16360`; local development can use
`16361`. Application connection settings must match that host's `.env` and CA certificate.
`AUDIT_PORT` sets the proxy's container port; `LLDAP_ADMIN_UI_PORT` sets its host port.
`LLDAP_UPSTREAM` points to the LLDAP HTTP endpoint inside the private network.

Set the project name, hostname, and certificate authority name in `.env`. `BACKEND_LOOKUP_*` and
`SERVICE_ACCOUNT_*` define bootstrap account identities and profile fields. `BOOTSTRAP_GROUPS` lists
application groups separated by commas. Bootstrap renders temporary configuration from these values
and keeps both service accounts in `lldap_strict_readonly`. Changing existing account IDs or the
base DN requires a directory migration.

Observability uses a separate Compose file so LDAP-only commands require no Loki settings:

```sh
./compose.sh -f docker-compose.yml -f docker-compose.observability.yml --profile observability config --quiet
```

For Loki on the same Docker host, add `-f docker-compose.same-host.yml` to that command. Set
`LOKI_WRITE_URL=http://loki:3100/loki/api/v1/push` in `.env` for this setup. The shared network
named by `GRAFANA_INGRESS_NETWORK_NAME` must exist. Required observability settings fail validation
when omitted or empty.

Start same-host log forwarding with `./enable-observability.sh -f docker-compose.same-host.yml`.

## Admin Access

The admin audit proxy binds to:

```text
http://127.0.0.1:18443
```

For temporary access, create an SSH tunnel:

```sh
ssh -L 18443:127.0.0.1:18443 <ldap-host>
```

Open `http://127.0.0.1:18443` and sign in as `admin`. `LLDAP_INITIAL_ADMIN_PASSWORD` sets the
password on first initialization. Later password changes live in the database. Bootstrap prompts for
the current admin password each time it runs.

For public HTTPS access, configure the host reverse proxy to forward to `127.0.0.1:18443`. Do not
proxy directly to LLDAP port `17170`; administrative traffic must pass through the admin audit
proxy.

## Application Connection

Applications running on the host or using host networking connect to the published loopback LDAPS
endpoint. Bridge-network containers cannot use their own loopback address to reach host LDAP.

```dotenv
ADMIN_LDAP_URL=ldaps://127.0.0.1:16360
ADMIN_LDAP_BASE_DN=dc=example,dc=com
ADMIN_LDAP_BIND_DN=uid=ldap_lookup,ou=people,dc=example,dc=com
ADMIN_LDAP_BIND_PASSWORD_FILE=/run/secrets/backend-lookup-password
ADMIN_LDAP_CA_FILE=/run/certs/lldap-ca.crt
ADMIN_LDAP_TLS_REJECT_UNAUTHORIZED=true
ADMIN_LDAP_TIMEOUT_MS=5000
```

Mount the lookup password and CA certificate into the application container:

```yaml
volumes:
  - /path/to/LDAP/secrets/backend-lookup-password:/run/secrets/backend-lookup-password:ro
  - /path/to/LDAP/certs/ca.crt:/run/certs/lldap-ca.crt:ro
```

The backend lookup account belongs only to `lldap_strict_readonly`.

## Directory Structure

| Entry                                                     | Purpose                    |
| --------------------------------------------------------- | -------------------------- |
| `LLDAP_BASE_DN`                                           | Base DN                    |
| `ou=people,<LLDAP_BASE_DN>`                               | User entries               |
| `ou=groups,<LLDAP_BASE_DN>`                               | Group entries              |
| `uid=<BACKEND_LOOKUP_USERNAME>,ou=people,<LLDAP_BASE_DN>` | Application lookup account |

## Groups

`BOOTSTRAP_GROUPS` defines application-specific service, role, and organization groups.

Create staff users in the admin UI and assign the required service, role, and organization groups.
The application remains responsible for permission enforcement.

## Certificates

The setup creates:

```text
certs/ca.crt
certs/ca.key
certs/lldap-server.crt
certs/lldap-server.key
```

Clients trust `certs/ca.crt`. Keep `certs/ca.key` private. The example server certificate covers:

```text
ldap.example.com
localhost
127.0.0.1
```

Set `LLDAP_CERT_DNS_NAMES` and `LLDAP_CERT_IP_ADDRESSES` before first initialization when clients
use other names or addresses.

Verify LDAPS:

```sh
openssl s_client -connect 127.0.0.1:16360 -servername ldap.example.com -CAfile certs/ca.crt -verify_return_error </dev/null
```

Expected output includes:

```text
Verification: OK
Verify return code: 0 (ok)
```

## Audit Logs

The admin audit proxy writes structured administration events to its container logs. Events include
the administrator, affected user or group, result, client address, and available before/after data.
LDAP and LDAPS activity remains in the LLDAP container logs.

Log forwarding is optional and disabled by default. To enable the collector, configure the log
destination and source labels in `.env`, then run:

```sh
./enable-observability.sh
```

The receiving endpoint is managed outside this repository. The collector sends requests without
authentication. Configure `LOKI_WRITE_URL` for a trusted Loki endpoint. Grafana dashboards and the
Telegram notifier belong to the separate monitoring deployment.

`ALLOY_ENVIRONMENT` and `ALLOY_HOST` set the `environment` and `host` labels on forwarded logs. They
affect dashboard filtering and alert matching, not LDAP behavior. This collector selects only the
project's LLDAP and audit proxy services using Docker Compose labels.

`LOKI_CA_HOST_FILE` selects the host CA bundle for HTTPS certificate verification. Alloy mounts it
read-only at `/etc/alloy/loki-ca.crt`. HTTP destinations do not use TLS verification.

## Formatting

Use two spaces for TypeScript, JSON, and YAML, and four spaces for Bash. Keep comments focused on
constraints and non-obvious behavior. `.editorconfig` and `.prettierrc.json` define the formatting
rules.

Check formatting with:

```sh
npx --yes prettier@3.8.1 --check .prettierrc.json README.md 'docker-compose*.yml' 'lldap-admin-audit-proxy/src/*.ts' lldap-admin-audit-proxy/package.json lldap-admin-audit-proxy/tsconfig.json
```

Bootstrap JSON files are generated inside the bootstrap container and removed when it exits.

## Backup And Restore

Back up these paths together:

```text
lldap-data/
certs/
secrets/
.env
```

Preserve `LLDAP_KEY_SEED` in `.env` with the database backup. Moving secrets between files and
environment variables must preserve their exact values.

Create a consistent backup:

```sh
mkdir -p backups
./compose.sh stop lldap
tar -czf backups/lldap-data.tar.gz -C lldap-data .
tar -czf backups/lldap-files.tar.gz certs secrets .env
./compose.sh start lldap
```

Restore into an empty data directory:

```sh
./compose.sh down
rm -rf lldap-data
mkdir lldap-data
tar -xzf backups/lldap-data.tar.gz -C lldap-data
tar -xzf backups/lldap-files.tar.gz
chown -R 1000:1000 lldap-data certs/lldap-server.crt certs/lldap-server.key secrets
./compose.sh up -d --build --wait
```

Protect backup archives as credentials and test restoration on an isolated host.
