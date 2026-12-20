<!-- markdownlint-configure-file
{"MD013":{"code_blocks":false,"tables":false}}
-->

# LLDAP Directory

Directory service with an administration audit proxy and optional log
forwarding.

## Components

| Component               | Purpose                                                       |
| ----------------------- | ------------------------------------------------------------- |
| LLDAP                   | Stores identities, credentials, and groups                    |
| LLDAP admin audit proxy | Forwards the admin UI and audits mutations and authentication |
| Bootstrap               | Creates required service accounts and groups                  |
| Alloy                   | Forwards container logs to Loki when enabled                  |

## Setup

Requirements: Docker Engine with Compose v2, Bash, and OpenSSL.

```sh
cp .env.example .env
chmod 600 .env
nano .env
./init-lldap.sh
./compose.sh --profile bootstrap run --rm bootstrap
```

The initialization script creates the private CA, server certificate, data
directories, and the private Docker network. `LLDAP_PROJECT_NAME` names the
LLDAP container. The audit proxy uses `<project>-audit`, Alloy uses
`<project>-alloy`, and the private network uses `<project>-core`. The locally
built proxy image is `<project>-audit:local`.

Bootstrap requires a terminal and verifies the lookup account's membership:

```text
Verified <BACKEND_LOOKUP_USERNAME> has only lldap_strict_readonly membership.
```

## Configuration

`.env` contains deployment values. `.env.example` lists required settings and
example values. Use unquoted `KEY=value` entries with literal values. Internal
spaces are allowed in display names; leading or trailing whitespace, tabs, and
inline comments are unsupported. Shell expansion, quoted values, and `COMPOSE_*`
entries are unsupported. The initial admin password, JWT secret, and key seed
live in `.env`, along with the audit and backend lookup account passwords;
protect it with mode `600`.

Set `LLDAP_INITIAL_ADMIN_PASSWORD`, `LLDAP_JWT_SECRET`, and `LLDAP_KEY_SEED`
before initialization. Generate a separate value for each with
`openssl rand -hex 32`. Set `SERVICE_ACCOUNT_PASSWORD` for the audit account
with another generated value. Generate a separate `BACKEND_LOOKUP_PASSWORD`.

Run Compose through `./compose.sh`. The wrapper loads `.env`, replaces inherited
project variables, and rejects missing, empty, or invalid required values before
invoking Docker. Direct `docker compose` commands bypass the wrapper's checks
and allow shell overrides. The Compose files also reject missing or empty
required interpolation values.

`LLDAP_LDAPS_PORT` sets the host LDAPS port (`16360` in `.env.example`).
Application connection settings must match the deployment's `.env` and CA
certificate. `AUDIT_PORT` sets the proxy's container port; `LLDAP_ADMIN_UI_PORT`
sets its host port. `LLDAP_UPSTREAM` points to the LLDAP HTTP endpoint inside
the private network.

Set the project name, hostname, and certificate authority name in `.env`.
`BACKEND_LOOKUP_*` and `SERVICE_ACCOUNT_*` define bootstrap account identities
and profile fields. `BOOTSTRAP_GROUPS` lists application groups separated by
commas. Bootstrap renders temporary configuration from these values and keeps
both service accounts in `lldap_strict_readonly`. Changing existing account IDs
or the base DN requires a directory migration.

Observability uses a separate Compose file so LDAP-only commands require no Loki
settings:

```sh
./compose.sh -f docker-compose.yml -f docker-compose.observability.yml --profile observability config --quiet
```

For Loki on the same Docker host, add `-f docker-compose.same-host.yml` to that
command. Set `LOKI_WRITE_URL=http://loki:3100/loki/api/v1/push` in `.env` for
this setup. The shared network named by `GRAFANA_INGRESS_NETWORK_NAME` must
exist. Required observability settings fail validation when omitted or empty.

Start same-host log forwarding with
`./enable-observability.sh -f docker-compose.same-host.yml`.

## Admin Access

With the example bind address and port, the admin audit proxy serves HTTP at:

```text
http://127.0.0.1:18443
```

For temporary access, create an SSH tunnel:

```sh
ssh -L 18443:127.0.0.1:18443 <ldap-host>
```

Open `http://127.0.0.1:18443` and sign in as `admin`.
`LLDAP_INITIAL_ADMIN_PASSWORD` sets the password on first initialization. Later
password changes live in the database. Bootstrap prompts for the current admin
password each time it runs.

`LLDAP_ADMIN_UI_BIND_ADDRESS` and `LLDAP_ADMIN_UI_PORT` set this endpoint. For
public HTTPS, terminate TLS at the host reverse proxy and forward to this
endpoint. Administrative traffic must pass through the audit proxy rather than
LLDAP port `17170`.

## Application Connection

Applications running on the host or using host networking connect to the
published loopback LDAPS endpoint. Bridge-network containers cannot use their
own loopback address to reach host LDAP. The following consuming-application
settings are examples; adapt variable names to the application.

```dotenv
ADMIN_LDAP_URL=ldaps://127.0.0.1:16360
ADMIN_LDAP_BASE_DN=dc=example,dc=com
ADMIN_LDAP_BIND_DN=uid=ldap_lookup,ou=people,dc=example,dc=com
ADMIN_LDAP_BIND_PASSWORD=<BACKEND_LOOKUP_PASSWORD>
ADMIN_LDAP_CA_FILE=/run/certs/lldap-ca.crt
ADMIN_LDAP_TLS_REJECT_UNAUTHORIZED=true
ADMIN_LDAP_TIMEOUT_MS=5000
```

Set the application's `ADMIN_LDAP_BIND_PASSWORD` to the matching
`BACKEND_LOOKUP_PASSWORD` and mount the CA certificate into the application
container:

```yaml
volumes:
  - /path/to/LDAP/certs/ca.crt:/run/certs/lldap-ca.crt:ro
```

## Directory Structure

| Entry                                                     | Purpose                    |
| --------------------------------------------------------- | -------------------------- |
| `LLDAP_BASE_DN`                                           | Base DN                    |
| `ou=people,<LLDAP_BASE_DN>`                               | User entries               |
| `ou=groups,<LLDAP_BASE_DN>`                               | Group entries              |
| `uid=<BACKEND_LOOKUP_USERNAME>,ou=people,<LLDAP_BASE_DN>` | Application lookup account |

## Groups

Create staff users in the admin UI and assign the required service, role, and
organization groups. The application remains responsible for permission
enforcement.

## Certificates

Initialization creates these files under `certs/` with RSA-3072 keys:

| File               | Role                                                |
| ------------------ | --------------------------------------------------- |
| `ca.crt`           | Client trust anchor; valid for 3,650 days           |
| `ca.key`           | Private CA signing key; keep on the LDAP host       |
| `lldap-server.crt` | Server identity sent to clients; valid for 825 days |
| `lldap-server.key` | Private server key; proves certificate ownership    |

`LLDAP_CA_COMMON_NAME` names the CA. Comma-separated `LLDAP_CERT_DNS_NAMES` and
`LLDAP_CERT_IP_ADDRESSES` set the server's Subject Alternative Name (SAN)
entries. Clients verify the CA signature, validity, and URL hostname or IP
against those entries before LDAP authentication. `LLDAP_HOSTNAME` sets the
container hostname; DNS or hosts-file configuration handles name resolution.

Initialization reuses existing certificate/key pairs and rejects incomplete
pairs. Changes to `.env` do not update existing certificates. Renewal is manual.
These certificates protect LDAPS only.

Inspect the server certificate's identity, issuer, dates, and SAN entries:

```sh
openssl x509 -in certs/lldap-server.crt -noout -subject -issuer -dates -ext subjectAltName
```

Verify a live LDAPS connection, using the deployment's port and expected
certificate identity:

```sh
openssl s_client -connect 127.0.0.1:16360 -servername ldap.example.com -verify_hostname ldap.example.com -CAfile certs/ca.crt -verify_return_error </dev/null
```

Expect `Verify return code: 0 (ok)`. For an IP identity check, use
`-verify_ip 127.0.0.1` instead of `-verify_hostname ldap.example.com`;
`-servername` alone does not enable hostname verification.

## Audit Logs

The proxy logs detected GraphQL mutations and handled authentication requests,
including actor verification, target, result, client address, and available
snapshots. Unrecognized mutations produce `admin.unknown`; queries and
static-file requests have no administration audit events. LDAP/LDAPS bypasses
the proxy; diagnostics come from LLDAP logs. `audit.heartbeat` follows
`HEARTBEAT_INTERVAL_MS` and confirms proxy liveness, not LDAP authentication or
log delivery.

Log forwarding is optional and disabled by default. To enable the collector,
configure the log destination and source labels in `.env`, then run:

```sh
./enable-observability.sh
```

The receiving endpoint is managed outside this repository. The collector sends
requests without authentication. Configure `LOKI_WRITE_URL` for a trusted Loki
endpoint. Grafana dashboards and the Telegram notifier belong to the separate
monitoring deployment.

`ALLOY_ENVIRONMENT` and `ALLOY_HOST` set the `environment` and `host` labels on
forwarded logs. They affect dashboard filtering and alert matching, not LDAP
behavior. This collector selects only the project's LLDAP and audit proxy
services using Docker Compose labels.

`LOKI_CA_HOST_FILE` selects the host CA bundle for HTTPS certificate
verification. Alloy mounts it read-only at `/etc/alloy/loki-ca.crt`. HTTP
destinations do not use TLS verification.

## Formatting

Use two spaces for TypeScript, JSON, and YAML, and four spaces for Bash. Keep
comments focused on constraints and non-obvious behavior. `.editorconfig` and
`.prettierrc.json` define the formatting rules.

Check formatting with:

```sh
npx --yes prettier@3.8.1 --check .prettierrc.json README.md 'docker-compose*.yml' 'lldap-admin-audit-proxy/src/*.ts' lldap-admin-audit-proxy/package.json lldap-admin-audit-proxy/tsconfig.json
```

## Backup And Restore

Back up directory state and credentials together:

```text
lldap-data/
certs/
.env
```

Preserve `.env` values, including `LLDAP_KEY_SEED` and service-account
passwords, with the matching database and certificates. Collector state in
`alloy-data/` requires a separate backup with Alloy stopped.

Create a consistent backup:

```sh
mkdir -p backups
./compose.sh stop lldap
tar -czf backups/lldap-data.tar.gz -C lldap-data .
tar -czf backups/lldap-files.tar.gz certs .env
./compose.sh start lldap
```

Restore into an empty data directory:

```sh
./compose.sh down
rm -rf lldap-data
mkdir lldap-data
tar -xzf backups/lldap-data.tar.gz -C lldap-data
tar -xzf backups/lldap-files.tar.gz
chown -R 1000:1000 lldap-data certs/lldap-server.crt certs/lldap-server.key
./compose.sh up -d --build --wait
```

For an observability deployment, include its Compose files and profile in the
shutdown command. After restoration, run `./enable-observability.sh`, adding
`-f docker-compose.same-host.yml` when used. Protect backup archives as
credentials and test restoration on an isolated host.
