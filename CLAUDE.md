# CLAUDE.md

Squid web proxy on Alpine Linux, shipped as a Docker image (`alatas/squid-alpine-ssl`, `ghcr.io/alatas/squid-alpine-ssl`). Port **3128** is a plain forward proxy. Port **4128** does SSL-Bump (HTTPS interception) with a CA generated on first start.

## Layout

- `Dockerfile`: `alpine:3.25`, with `squid openssl ca-certificates` **unpinned**. Pinned versions are what broke the r3 build once Alpine dropped them. HEALTHCHECK uses busybox `wget` against squid's internal icon, because Alpine's squid has no `squidclient`.
- `start.sh`: the entrypoint (POSIX sh, `set -eu`). It runs in this order: `prepare_folders` → `create_cert` → `check_config` → `init_cert_db` → `init_cache` → `exec squid -N -d 1`.
  - It runs as root only to prepare the folders. Squid then drops to the `squid` user by itself.
  - `check_config` exits **78** with a message pointing to README "Upgrading from r3". It does this when `nobump.txt` is missing or not a file, when the config fails `squid -k parse`, or when it contains `ssl_bump server-first`/`client-first`. Squid 7 still accepts those last two, so they are grepped for explicitly.
- `conf/squid.conf`: Squid 7 syntax with `tls-cert=`/`tls-key=` and `security_file_certgen`. Bumping is `peek step1` → `splice nobump` → `bump all`.
- `conf/nobump.txt`: domains that are never intercepted (`ssl::server_name` ACL). Squid rejects an empty ACL file, so it always keeps the dummy `.invalid` entry.
- `docker-compose.yml`: what users run. It mounts `./log` → `/var/log/squid`, `./cache` → `/var/cache/squid`, `./cert` → `/etc/squid-cert` (must be writable), and both conf files read-only.
- `tests/smoke.sh` + `tests/fixtures/`: black-box Docker tests.
- `.github/workflows/ci.yml`: smoke tests plus an amd64/arm64 build on every push to master and every PR.
- `.github/workflows/release.yml`: runs on semver tags `vX.Y.Z`.
- `.github/workflows/dockerhub-description.yml`: copies `README.md` to the Docker Hub overview on each `vX.Y.Z` tag, or when run by hand. It needs a Docker Hub token with Read, Write, Delete; if the token lacks that, only this job fails.
- `master` is protected by rulesets: no force push or deletion for anyone, and the `smoke` and `multiarch-build` checks must pass (admins can bypass). Changes go through PRs.
- `LICENSE`: MIT for this repo's files. The image's packages (Squid GPL-2.0+, etc.) keep their own licenses, as the README's License section says.

## Commands

```sh
sh tests/smoke.sh                       # build image + run all tests (needs Docker + internet: hits example.com)
sh tests/smoke.sh nobump_splices        # run selected tests (t_ prefix optional)
SKIP_BUILD=1 sh tests/smoke.sh          # reuse existing squid-alpine-ssl:test image
docker compose up -d                    # run as a user would (pulls alatas/squid-alpine-ssl:latest)
```

Validate the workflows with actionlint: `docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint:latest`. In Git Bash, prefix it with `MSYS_NO_PATHCONV=1` and use `$(pwd -W)`.

## Tests

- Each test is a `t_<name>` function in `tests/smoke.sh`. Add new ones to `ALL_TESTS`.
- Use the helpers: `start_proxy <name> [docker args]`, which puts the container on the `squid-smoke` network with a fresh CA volume and waits for it to be healthy. Also `client_curl`, `client_issuer`, `issuer_not_squid`, `fetch_ca`, `host_path`, `skip`.
- Label every container or volume a test creates with `$LABEL`, so the EXIT trap removes it.
- Negated checks must not pass on empty output. Use `issuer_not_squid`, which fails if it got no `issuer=` line, and never a bare `! ... | grep`.
- Pass every host path given to `docker -v` through `host_path`, so the script works in Git Bash on Windows as well as on Linux CI.
- Write a failing test first for behaviour changes in `start.sh`/`squid.conf`, and run the full suite before pushing.

## Conventions

- Shell is POSIX `sh`, not bash. It must run under dash (ubuntu-latest) and busybox ash (inside the image).
- `.gitattributes` forces LF on `*.sh`, `conf/**`, `tests/**` and `Dockerfile`. This checkout uses `core.autocrlf=true`, and a CRLF `start.sh` breaks the image.
- Never overwrite an existing CA in `/etc/squid-cert`. Users trust it on their clients. If only `private.pem` exists, derive `CA.pem`/`CA.der` from it. `private.pem` stays mode 600.
- Releases are semver git tags `vX.Y.Z`, starting at `v4.0.0`. Releases r1 to r3 predate semver, and 4.0.0 continues their count. Bump the major version when users must change their config or folders.
  - Pushing the git tag `v4.0.0` publishes the image tags `4.0.0`, `4.0`, `4`, `r4` and `latest` to both registries. A pre-release (`v4.1.0-rc.1`) gets only its exact version tag.
  - It also attaches `squid-alpine-ssl-v4.0.0-docker.zip`: the compose file with the image tag set to `4.0.0`, `conf/`, and empty `cache/ cert/ log/`.
  - Image tags have no `v`. The README Quick Start downloads the zip by grepping for `docker.zip`, so keep that suffix.
- Publishing needs the repo secrets `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN`. GHCR uses `GITHUB_TOKEN`.
- Keep the README's "Legal Warning" section verbatim.
- `log/`, `cache/` and `cert/` hold only a tracked `.placeholder`. Everything else in them is runtime output and is git/docker-ignored.
