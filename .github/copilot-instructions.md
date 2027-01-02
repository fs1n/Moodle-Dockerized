# Moodle-Dockerized Development Instructions

Always reference these instructions first and fall back to search or the files themselves only when you need information that is not here.

## Working Effectively

### Prerequisites

- Docker must be installed and running for the image and install tests
- PHP 8.1+ and Composer for the PHPUnit text tests
- Bash
- Internet access for Docker builds (packages.sury.org, download.moodle.org) and for the version check (github.com/moodle, raw.githubusercontent.com)

### Bootstrap and Test the Repository

1. Clone and enter the repository:

   ```bash
   git clone https://github.com/fs1n/Moodle-Dockerized.git
   cd Moodle-Dockerized
   ```

2. Install the PHPUnit dependencies and run the text tests (a few seconds):

   ```bash
   composer install --no-interaction
   ./vendor/bin/phpunit --configuration phpunit.xml
   ```

   The tests validate configuration files, the Dockerfile structure, the version script and the workflow files. They do not build an image.

3. Check the current versions against the sources:

   ```bash
   ./scripts/update-versions.sh check
   ```

   The command reads the current versions from the Dockerfile, the latest final Moodle tag from `github.com/moodle/moodle` and the PHP version from the matching Moodle release notes. It fails with a non-zero exit status when a source cannot be read; there are no fallback versions.

### Docker Build and Install Test

Docker builds need external internet access and can take 15-45 minutes. Do not cancel them early.

```bash
# Build and run the full install test (build, install, login, upload/download, cron)
./tests/install-test.sh
```

The install test sets its own random database passwords. It first checks that `docker compose config` refuses to run without `MOODLE_DB_PASSWORD` and `MOODLE_DB_ROOT_PASSWORD`, then starts its own Compose project and removes it afterwards.

For a manual container test:

```bash
MOODLE_DB_PASSWORD=... MOODLE_DB_ROOT_PASSWORD=... docker compose up -d --build
curl -fsS http://localhost:8080/
docker compose down -v
```

Never use GitHub Actions to try something out. Run long tests locally or on the project's test machine, commit first, and push only after the test is green.

## Version Management

`scripts/update-versions.sh` is the only place with the version update logic.

- `./scripts/update-versions.sh check` reports current and latest versions and whether a strictly newer version exists.
- `./scripts/update-versions.sh update [php] [moodle]` applies the detected or requested versions to `Dockerfile`, `docker/supervisor/supervisord.conf` and the README badges and version text. It refuses downgrades and malformed values.
- There is no `update-bleeding-edge` command and no `test` command. Use `./tests/install-test.sh` for the install test.

The scheduled workflow (`.github/workflows/scheduled-version-check.yml`) only checks and opens or updates an issue with the label `version-update`. It has `contents: read` and `issues: write`; it does not commit badges and does not push. A manual run reports only by default (`post_issue: false`).

The manual workflow (`.github/workflows/test-and-update.yml`) runs only PHPUnit on `pull_request`. A manual run applies the requested versions with the script, runs the install test on the updated files, and only then creates the update pull request when `create_pr` is true.

The release workflow (`.github/workflows/docker-image.yml`) runs when a release is published. It builds the image, pushes it as `<DOCKER_USERNAME>/moodle-dockerized:<release tag>` and also updates the `latest` tag. It needs the `DOCKER_USERNAME` and `DOCKER_PASSWORD` repository secrets.

## Validation Requirements

Run these before committing:

1. `shellcheck scripts/update-versions.sh tests/install-test.sh tests/upgrade-test.sh tests/pulled-image-test.sh`
2. `./vendor/bin/phpunit --configuration phpunit.xml`
3. `./scripts/update-versions.sh check`
4. For changes to the image or Compose setup: `./tests/install-test.sh`

For a version update, also test on a temporary copy that an older Dockerfile is updated correctly and that a downgrade is refused.

## Key Files

- `Dockerfile` - Image definition, PHP packages and Moodle download URL
- `docker-compose.yml` - Application and MariaDB services; requires the database passwords and stores `moodledata` in a named volume
- `docker/entrypoint.sh` - Writes `config.php` from the `MOODLE_*` settings and supports `_FILE` variants
- `docker/supervisor/supervisord.conf` - Starts nginx, PHP-FPM and cron; contains the PHP version
- `nginx/default.conf` - Web server and FastCGI configuration
- `php/moodle.ini` - PHP limits and upload settings
- `cron/crontab` - Moodle cron job
- `scripts/update-versions.sh` - Version check and update
- `tests/install-test.sh` - End-to-end install test
- `tests/upgrade-test.sh` - End-to-end upgrade test from the old 4.4 image
- `tests/pulled-image-test.sh` - Builds the image, pushes it to a local registry and runs the install test against the pulled image
- `tests/helpers/` - PHP helper scripts used by the install and upgrade tests
- `tests/*.php` - PHPUnit text tests
- `.github/workflows/` - CI workflows: release image publishing (`docker-image.yml`), weekly version check (`scheduled-version-check.yml`) and pull request tests plus manual updates (`test-and-update.yml`)

## Common Development Tasks

### Change the PHP or Moodle Version

Use the script rather than editing versions by hand:

```bash
./scripts/update-versions.sh update 8.4 503
./tests/install-test.sh
```

The script updates the Dockerfile, supervisord.conf and the README badges and version text together.

### Timing Expectations

- PHPUnit tests: a few seconds
- Version check: a few seconds, depending on the network
- Docker build: 15-45 minutes
- Install test including build and install: often 5-15 minutes after the image is cached
- Container startup: 30-60 seconds

## Troubleshooting

- **Docker build fails at a package download**: check internet access to packages.sury.org and download.moodle.org.
- **Compose fails with a required variable**: set `MOODLE_DB_PASSWORD` and `MOODLE_DB_ROOT_PASSWORD` in `.env` or the environment. There are no default passwords.
- **PHP-FPM does not start**: the PHP version in `Dockerfile` and `docker/supervisor/supervisord.conf` must match.
- **Moodle is not reachable**: Compose waits for the database health check before it starts the app, and the app health check waits until the login page responds. When you start the container without Compose, wait for the database yourself.
- **Version check fails**: the script intentionally has no fallback. Read the error, check network access, and fix the source or parser.

## Project Structure Quick Reference

```
.
├── Dockerfile
├── docker/
│   ├── entrypoint.sh
│   └── supervisor/supervisord.conf
├── docker-compose.yml
├── nginx/default.conf
├── php/moodle.ini
├── cron/crontab
├── scripts/update-versions.sh
├── tests/
│   ├── install-test.sh
│   ├── upgrade-test.sh
│   ├── pulled-image-test.sh
│   ├── helpers/
│   │   ├── moodle.php
│   │   └── upgrade-seed.php
│   └── *.php
└── .github/workflows/
    ├── docker-image.yml
    ├── scheduled-version-check.yml
    └── test-and-update.yml
```
