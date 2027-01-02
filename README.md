# Moodle-Dockerized

[![Scheduled Version Check](https://github.com/fs1n/Moodle-Dockerized/actions/workflows/scheduled-version-check.yml/badge.svg)](https://github.com/fs1n/Moodle-Dockerized/actions/workflows/scheduled-version-check.yml)
[![Test and Update Versions](https://github.com/fs1n/Moodle-Dockerized/actions/workflows/test-and-update.yml/badge.svg)](https://github.com/fs1n/Moodle-Dockerized/actions/workflows/test-and-update.yml)
[![PHP Version](https://img.shields.io/badge/PHP-8.4-blue.svg)](https://www.php.net/)
[![Moodle Version](https://img.shields.io/badge/Moodle-5.3-green.svg)](https://moodle.org/)
[![Database Support](https://img.shields.io/badge/Database-MySQL_8.4%2B%20%7C%20MariaDB_11.4%2B-orange.svg)](https://docs.moodle.org/)

This repository provides a ready-to-use Docker environment for running Moodle with PHP, nginx, an external database and a cron job. The image contains Moodle 5.3 and PHP 8.4. Use MySQL 8.4 or MariaDB 11.4 as the database server.

## Requirements

- Docker with Docker Compose
- MySQL 8.4 or MariaDB 11.4
- A free port for the web server (8080 by default)

## Quick start

Clone the repository and change into it:

```bash
git clone https://github.com/fs1n/Moodle-Dockerized.git
cd Moodle-Dockerized
```

Create a `.env` file with two random database passwords. Compose refuses to start without them:

```bash
{
  echo "MOODLE_DB_PASSWORD=$(openssl rand -hex 32)"
  echo "MOODLE_DB_ROOT_PASSWORD=$(openssl rand -hex 32)"
} > .env
chmod 600 .env
```

`.env` is ignored by git. If you change the published port, also set `MOODLE_WWW_ROOT` to the URL users will open, for example `MOODLE_WWW_ROOT=http://localhost:9000`.

Build the image and start the application and its MariaDB database:

```bash
docker compose up -d --build
docker compose ps
```

Wait until both services are healthy. The entrypoint writes `config.php` from the `MOODLE_*` settings. Then install Moodle into the empty database and create the first administrator:

```bash
docker compose exec -u www-data app php \
  /usr/share/nginx/html/moodle/admin/cli/install_database.php \
  --agree-license \
  --lang=en \
  --adminuser=admin \
  --adminpass='ChangeMe-Admin-Password-123' \
  --adminemail=admin@example.com \
  --fullname='Moodle Dockerized' \
  --shortname=moodle
```

Open <http://localhost:8080/> and log in with the administrator user and password from the command above. Change the password after the first login.

Stop the containers with `docker compose down`. The database and `moodledata` are kept in named volumes. `docker compose down -v` also deletes those volumes, including uploaded files and the database.

## Configuration

The entrypoint reads these settings from the environment:

| Variable | Default | `_FILE` variant | Description |
|----------|---------|-----------------|-------------|
| `MOODLE_DB_TYPE` | `mariadb` | `MOODLE_DB_TYPE_FILE` | Database driver (`mariadb` or `mysqli`) |
| `MOODLE_DB_HOST` | `database` | `MOODLE_DB_HOST_FILE` | Database host name |
| `MOODLE_DB_PORT` | `3306` | `MOODLE_DB_PORT_FILE` | Database port |
| `MOODLE_DB_NAME` | `moodle` | `MOODLE_DB_NAME_FILE` | Database name |
| `MOODLE_DB_USER` | `root` | `MOODLE_DB_USER_FILE` | Database user |
| `MOODLE_DB_PASSWORD` | empty | `MOODLE_DB_PASSWORD_FILE` | Database password |
| `MOODLE_DB_PREFIX` | `mdl_` | `MOODLE_DB_PREFIX_FILE` | Table prefix |
| `MOODLE_WWW_ROOT` | `http://localhost` | `MOODLE_WWW_ROOT_FILE` | Public URL of the site, without a trailing slash |
| `MOODLE_DATA_ROOT` | `/usr/share/nginx/html/moodledata` | `MOODLE_DATA_ROOT_FILE` | Path to the Moodle data directory |

For every variable `NAME`, the entrypoint also accepts `NAME_FILE`, which points to a file that contains the value. Setting both `NAME` and `NAME_FILE` is an error. `MOODLE_DB_ROOT_PASSWORD` is only used by the Compose database service. It is not read by the entrypoint.

The Compose file sets the database type, host, name, user and prefix for its MariaDB service. It requires `MOODLE_DB_PASSWORD` and `MOODLE_DB_ROOT_PASSWORD` and has no default passwords. The data directory is stored in the named volume `moodledata`, so uploaded files survive a container restart.

The shipped Compose file uses MariaDB 11.4. To use MySQL 8.4 instead, replace the `db` service with an `mysql:8.4` image and its `MYSQL_DATABASE`, `MYSQL_USER`, `MYSQL_PASSWORD` and `MYSQL_ROOT_PASSWORD` variables, and adjust its health check.

## Version check

`scripts/update-versions.sh` is the only place with version logic:

```bash
# Show the current and latest versions and whether a strictly newer one exists
./scripts/update-versions.sh check

# Apply the detected latest versions
./scripts/update-versions.sh update

# Apply a specific PHP version and Moodle release
./scripts/update-versions.sh update 8.4 503
```

The script reads Moodle's latest final tag `vX.Y.Z` from <https://github.com/moodle/moodle> and reports it as `XYY` (Moodle 5.3.2 is `503`). It reads the supported PHP version from the "PHP version:" line of the matching file in <https://github.com/moodle/devdocs/tree/main/general/releases>. If a source cannot be read or parsed, the script exits non-zero with a clear message. It has no fallback versions.

`update` refuses downgrades and malformed version values. It updates the Dockerfile, `docker/supervisor/supervisord.conf` and the README badges.

The `Scheduled Version Check` workflow runs every Monday. A scheduled run opens or updates an issue with the label `version-update` when a newer version exists; it does not push to the repository. A manual run reports only by default, including the issue it would post. Set the `post_issue` input to `true` to post from a manual run.

GitHub automatically disables scheduled workflows in a public repository after 60 days without repository activity. To switch the check on again, open the repository's **Actions** tab, select **Scheduled Version Check** and click **Enable workflow**. You can then use **Run workflow** with `post_issue` left at `false` to check the result before posting an issue. See [Disabling and enabling a workflow](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows).

## Upgrading from the old 4.4 image (untested)

The old image `ghlix/moodle-dockerized:latest` (August 2025) ran Moodle 4.4 on PHP 8.3. Its Dockerfile in git history placed:

- Moodle code in `/usr/share/nginx/html/moodle`
- `config.php` in `/usr/share/nginx/html/moodle/config.php`
- the data directory in `/usr/share/nginx/html/moodledata`
- the site at `/` on port 80

This upgrade path has **not been tested**. Back up the database and the data directory first. Moodle 5.3 requires MySQL 8.4 or MariaDB 11.4, so upgrade the database server before starting the new image. Upgrading from Moodle 4.4 is allowed; see the [Moodle 5.3 release notes](https://moodledev.io/general/releases/5.3).

1. Stop the old container. Back up the database and the old data directory.
2. Upgrade the database server to MySQL 8.4 or MariaDB 11.4 and restore the backup there.
3. Make the old data directory available to the new container. If it was a bind mount, temporarily replace the `moodledata` volume in `docker-compose.yml` with that host path:

   ```yaml
   volumes:
     - /path/to/old/moodledata:/usr/share/nginx/html/moodledata
   ```

   If it was inside an old container or volume, copy it out with `docker cp` or `docker run --rm -v ...` first.
4. Create `.env` with the new database settings. Do not copy the old `config.php`: the new entrypoint writes a fresh one from the `MOODLE_*` settings. Set `MOODLE_WWW_ROOT` to the URL the old site used, or to the new URL if you are changing it.
5. Start the new image and run the Moodle upgrade:

   ```bash
   docker compose up -d --build
   docker compose exec -u www-data app php \
     /usr/share/nginx/html/moodle/admin/cli/upgrade.php --non-interactive
   ```

6. Log in and check the site, plugins and uploaded files. Once you are satisfied, copy the data directory into the `moodledata` named volume or keep the bind mount.

## License

Apache-2.0. See [LICENSE](LICENSE).
