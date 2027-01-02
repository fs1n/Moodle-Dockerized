#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# Published August 2025 image, Moodle 4.4 on PHP 8.2. Pinned by the digest of
# its multi-arch index so the test keeps working when :latest moves on.
OLD_IMAGE_DIGEST="sha256:864c7ba04babc77fcb4070df0cd6c665b1802cf7739e17f98ab3a49a09b0d74c"
OLD_IMAGE="ghlix/moodle-dockerized@${OLD_IMAGE_DIGEST}"
OLD_DB_IMAGE="mariadb:10.11.20"
NEW_DB_IMAGE="mariadb:11.4.14"
NEW_IMAGE="moodle-dockerized:ult13-upgrade-test"
# The old image hardcodes the public port to 80. Reaching it over a fixed
# container address keeps the old image unchanged and keeps wwwroot in sync.
APP_IP="${MOODLE_UPGRADE_TEST_IP:-172.31.213.10}"
BASE_URL="http://${APP_IP}"
export MOODLE_WWW_ROOT="$BASE_URL"

PREFIX="moodle-ult13-$$"
NETWORK="${PREFIX}-net"
SUBNET="${MOODLE_UPGRADE_TEST_SUBNET:-172.31.213.0/24}"
OLD_DB_VOLUME="${PREFIX}-olddb"
NEW_DB_VOLUME="${PREFIX}-newdb"
OLD_DB="${PREFIX}-olddb"
OLD_APP="${PREFIX}-oldapp"
NEW_DB="${PREFIX}-newdb"
NEW_APP="${PREFIX}-newapp"

ADMIN_USER="admin"
ADMIN_PASS="MoodleUlt13-AdminPass"
STUDENT_USER="student"
STUDENT_PASS="MoodleUlt13-StudentPass"

WORKDIR="$(mktemp -d)"
UPLOAD_FILE="$WORKDIR/ult13-upgrade.bin"
DOWNLOAD_FILE="$WORKDIR/ult13-download.bin"
DUMP_FILE="$WORKDIR/moodle.sql"
ADMIN_JAR="$WORKDIR/admin-cookies.txt"
STUDENT_JAR="$WORKDIR/student-cookies.txt"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

cleanup() {
    status=$?
    if [ "$status" -ne 0 ]; then
        for c in "$NEW_APP" "$OLD_APP" "$NEW_DB" "$OLD_DB"; do
            if docker inspect "$c" >/dev/null 2>&1; then
                echo "==> Logs of $c" >&2
                docker logs --tail 80 "$c" >&2 || true
            fi
        done
    fi
    for c in "$NEW_APP" "$OLD_APP" "$NEW_DB" "$OLD_DB"; do
        docker rm -f "$c" >/dev/null 2>&1 || true
    done
    docker network rm "$NETWORK" >/dev/null 2>&1 || true
    docker volume rm "$OLD_DB_VOLUME" "$NEW_DB_VOLUME" >/dev/null 2>&1 || true
    docker rmi "$NEW_IMAGE" >/dev/null 2>&1 || true
    rm -rf "$WORKDIR"
    exit "$status"
}
trap cleanup EXIT

random_password() {
    dd if=/dev/urandom bs=32 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n'
}

wait_for_db() {
    local container="$1"
    local tries="${2:-90}"
    for _ in $(seq 1 "$tries"); do
        if docker exec "$container" mariadb -u root -p"$ROOT_PASS" -e 'SELECT 1' >/dev/null 2>&1; then
            return 0
        fi
        sleep 2
    done
    return 1
}

wait_for_config() {
    local container="$1"
    for _ in $(seq 1 60); do
        if docker exec "$container" test -f /usr/share/nginx/html/moodle/config.php &&
            docker exec "$container" grep -q "dataroot.*usr/share/nginx/html/moodledata" /usr/share/nginx/html/moodle/config.php &&
            docker exec "$container" grep -q "wwwroot.*$BASE_URL" /usr/share/nginx/html/moodle/config.php; then
            return 0
        fi
        sleep 2
    done
    return 1
}

wait_for_http() {
    local url="$1"
    for _ in $(seq 1 60); do
        if curl -fsS --max-redirs 5 -o /dev/null "$url"; then
            return 0
        fi
        sleep 2
    done
    return 1
}

http_login() {
    local username="$1"
    local password="$2"
    local jar="$3"
    local label="$4"
    local page="$WORKDIR/${label}-login.html"
    local after="$WORKDIR/${label}-loggedin.html"
    local token

    token=
    for _ in $(seq 1 30); do
        curl -fsSL --max-redirs 5 -b "$jar" -c "$jar" "$BASE_URL/login/index.php" -o "$page" \
            || { echo "could not load the login page for $username" >&2; return 1; }
        token="$(grep -oE 'name="logintoken"[^>]*value="[^"]+"' "$page" | sed -E 's/.*value="([^"]+)"/\1/' | head -1)"
        [ -n "$token" ] && break
        sleep 2
    done
    if [ -z "$token" ]; then
        echo "login page for $username has no logintoken; title: $(grep -oE '<title>[^<]*' "$page" | head -1 | sed 's/<title>//'); body: $(sed -e 's/<[^>]*>/ /g' "$page" | tr -s ' \n' ' ' | cut -c1-300)" >&2
        return 1
    fi

    curl -fsS -L -b "$jar" -c "$jar" \
        --data-urlencode "username=$username" \
        --data-urlencode "password=$password" \
        --data-urlencode "logintoken=$token" \
        --data "anchor=" \
        "$BASE_URL/login/index.php" -o "$after" \
        || { echo "login request for $username failed" >&2; return 1; }
    grep -qiE 'logout\.php|log out' "$after" \
        || { echo "user $username is not logged in after the login request" >&2; return 1; }
}

json_field() {
    python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"
}

echo "==> Checking Docker"
docker info >/dev/null 2>&1 || fail "Docker is not available"

DB_PASS="$(random_password)"
ROOT_PASS="$(random_password)"

echo "==> Preparing the network, volumes and sample file"
docker network create --subnet "$SUBNET" "$NETWORK" >/dev/null
docker volume create "$OLD_DB_VOLUME" >/dev/null
docker volume create "$NEW_DB_VOLUME" >/dev/null
mkdir -p "$WORKDIR/moodledata"
head -c 32768 /dev/urandom > "$UPLOAD_FILE"
UPLOAD_SIZE="$(stat -c%s "$UPLOAD_FILE")"

echo "==> Starting the old MariaDB container ($OLD_DB_IMAGE)"
docker run -d --name "$OLD_DB" --network "$NETWORK" --network-alias db \
    -e MARIADB_DATABASE=moodle \
    -e MARIADB_USER=moodle \
    -e MARIADB_PASSWORD="$DB_PASS" \
    -e MARIADB_ROOT_PASSWORD="$ROOT_PASS" \
    -v "$OLD_DB_VOLUME:/var/lib/mysql" \
    "$OLD_DB_IMAGE" >/dev/null
wait_for_db "$OLD_DB" || fail "the old MariaDB container did not become ready"
OLD_DB_VERSION="$(docker exec "$OLD_DB" mariadb -u root -p"$ROOT_PASS" -N -B -e 'SELECT VERSION()' 2>/dev/null)"
echo "Old database server: $OLD_DB_VERSION"

echo "==> Pulling the pinned old image $OLD_IMAGE"
docker pull "$OLD_IMAGE" >/dev/null

echo "==> Starting the old Moodle 4.4 container"
docker run -d --name "$OLD_APP" --network "$NETWORK" --ip "$APP_IP" \
    -e MOODLE_DB_TYPE=mariadb \
    -e MOODLE_DB_HOST=db \
    -e MOODLE_DB_PORT=3306 \
    -e MOODLE_DB_NAME=moodle \
    -e MOODLE_DB_USER=moodle \
    -e MOODLE_DB_PASSWORD="$DB_PASS" \
    -e MOODLE_DB_PREFIX=mdl_ \
    -e MOODLE_WWW_ROOT="$BASE_URL" \
    -e MOODLE_DATA_ROOT=/usr/share/nginx/html/moodledata \
    -v "$WORKDIR/moodledata:/usr/share/nginx/html/moodledata" \
    "$OLD_IMAGE" >/dev/null
wait_for_config "$OLD_APP" || fail "the old container did not generate config.php"

echo "==> Installing Moodle 4.4"
docker exec -u www-data "$OLD_APP" php -d max_input_vars=5000 \
    /usr/share/nginx/html/moodle/admin/cli/install_database.php \
    --agree-license \
    --lang=en \
    --adminuser="$ADMIN_USER" \
    --adminpass="$ADMIN_PASS" \
    --adminemail=admin@example.com \
    --fullname="ULT-13 Upgrade Test" \
    --shortname=ult13
wait_for_http "$BASE_URL/login/index.php" || fail "the old site did not serve the login page"

echo "==> Creating a second user, a course, an enrolment and a file"
docker cp tests/helpers/upgrade-seed.php "$OLD_APP:/tmp/upgrade-seed.php" >/dev/null
docker cp "$UPLOAD_FILE" "$OLD_APP:/tmp/ult13-upgrade.bin" >/dev/null
SEED_JSON="$(docker exec -u www-data "$OLD_APP" php /tmp/upgrade-seed.php seed /tmp/ult13-upgrade.bin)"
echo "Seed result: $SEED_JSON"
COURSE_ID="$(json_field courseid <<<"$SEED_JSON")"
DRAFT_ITEM="$(json_field draftitemid <<<"$SEED_JSON")"
FILE_URL="$(json_field fileurl <<<"$SEED_JSON")"

echo "==> Checking the old site before the upgrade"
http_login "$ADMIN_USER" "$ADMIN_PASS" "$ADMIN_JAR" old-admin \
    || fail "the old site rejected the admin login"
http_login "$STUDENT_USER" "$STUDENT_PASS" "$STUDENT_JAR" old-student \
    || fail "the old site rejected the second user login"
curl -fsS -b "$ADMIN_JAR" "$FILE_URL" -o "$DOWNLOAD_FILE" \
    || fail "the old site did not serve the uploaded file"
cmp "$UPLOAD_FILE" "$DOWNLOAD_FILE" || fail "the old site changed the uploaded file"
echo "Old site: admin and student log in, the file downloads byte-identical"

echo "==> Stopping the old application and dumping the database"
docker stop "$OLD_APP" >/dev/null
docker exec "$OLD_DB" mariadb-dump -u root -p"$ROOT_PASS" \
    --single-transaction --routines --triggers --default-character-set=utf8mb4 \
    moodle > "$DUMP_FILE" 2>/dev/null
[ -s "$DUMP_FILE" ] || fail "the database dump is empty"
docker rm -f "$OLD_DB" >/dev/null
docker rm -f "$OLD_APP" >/dev/null
docker volume rm "$OLD_DB_VOLUME" >/dev/null

echo "==> Starting MariaDB 11.4 and restoring the dump"
docker run -d --name "$NEW_DB" --network "$NETWORK" --network-alias db \
    -e MARIADB_DATABASE=moodle \
    -e MARIADB_USER=moodle \
    -e MARIADB_PASSWORD="$DB_PASS" \
    -e MARIADB_ROOT_PASSWORD="$ROOT_PASS" \
    -v "$NEW_DB_VOLUME:/var/lib/mysql" \
    "$NEW_DB_IMAGE" >/dev/null
wait_for_db "$NEW_DB" || fail "the new MariaDB container did not become ready"
NEW_DB_VERSION="$(docker exec "$NEW_DB" mariadb -u root -p"$ROOT_PASS" -N -B -e 'SELECT VERSION()' 2>/dev/null)"
echo "New database server: $NEW_DB_VERSION"
docker exec -i "$NEW_DB" mariadb -u root -p"$ROOT_PASS" moodle < "$DUMP_FILE" 2>/dev/null
IMPORTED_TABLES="$(docker exec "$NEW_DB" mariadb -u root -p"$ROOT_PASS" -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='moodle'" 2>/dev/null)"
[ "$IMPORTED_TABLES" -gt 0 ] || fail "the dump was not imported"
echo "Imported tables: $IMPORTED_TABLES"

echo "==> Building the Moodle 5.3 image from this branch"
docker build -t "$NEW_IMAGE" .

echo "==> Starting Moodle 5.3 on the old database without running the upgrade"
docker run -d --name "$NEW_APP" --network "$NETWORK" --ip "$APP_IP" \
    -e MOODLE_DB_TYPE=mariadb \
    -e MOODLE_DB_HOST=db \
    -e MOODLE_DB_PORT=3306 \
    -e MOODLE_DB_NAME=moodle \
    -e MOODLE_DB_USER=moodle \
    -e MOODLE_DB_PASSWORD="$DB_PASS" \
    -e MOODLE_DB_PREFIX=mdl_ \
    -e MOODLE_WWW_ROOT="$BASE_URL" \
    -e MOODLE_DATA_ROOT=/usr/share/nginx/html/moodledata \
    -v "$WORKDIR/moodledata:/usr/share/nginx/html/moodledata" \
    "$NEW_IMAGE" >/dev/null
wait_for_config "$NEW_APP" || fail "the new container did not generate config.php"

PROBE_STATUS="$(curl -sS -L --max-redirs 10 -o "$WORKDIR/pre-upgrade.html" -w '%{http_code}' "$BASE_URL/" || true)"
PROBE_TITLE="$(grep -oE '<title>[^<]*' "$WORKDIR/pre-upgrade.html" | head -1 | sed 's/<title>//')"
echo "5.3 started on the unupgraded 4.4 database: HTTP $PROBE_STATUS, title: ${PROBE_TITLE:-none}"
if ! grep -qiE 'upgrade|maintenance|not available' "$WORKDIR/pre-upgrade.html"; then
    fail "5.3 on the old database neither asked for an upgrade nor refused to run: $(sed -e 's/<[^>]*>/ /g' "$WORKDIR/pre-upgrade.html" | tr -s ' \n' ' ' | cut -c1-400)"
fi
echo "5.3 refuses to serve the site until admin/cli/upgrade.php has run"

echo "==> Running the Moodle upgrade"
UPGRADE_EPOCH="$(date +%s)"
docker exec -u www-data "$NEW_APP" php /usr/share/nginx/html/moodle/admin/cli/upgrade.php --non-interactive \
    || fail "admin/cli/upgrade.php failed"
MAINTENANCE_FLAGS="$(docker exec "$NEW_DB" mariadb -u root -p"$ROOT_PASS" -N -B -e \
    "SELECT CONCAT(name, '=', value) FROM moodle.mdl_config WHERE name IN ('maintenance_enabled', 'outagelessupgrade', 'upgraderunning')" 2>/dev/null | tr '\n' ' ')"
echo "Maintenance flags after upgrade: ${MAINTENANCE_FLAGS:-none}"

echo "==> Checking the upgraded site"
docker cp tests/helpers/upgrade-seed.php "$NEW_APP:/tmp/upgrade-seed.php" >/dev/null
CHECK_JSON="$(docker exec -u www-data "$NEW_APP" php /tmp/upgrade-seed.php check "$DRAFT_ITEM")" \
    || fail "the upgraded site could not read the sample data"
echo "Check result: $CHECK_JSON"
CHECK_RELEASE="$(json_field release <<<"$CHECK_JSON")"
CHECK_COURSE_ID="$(json_field courseid <<<"$CHECK_JSON")"
CHECK_COURSE_NAME="$(json_field coursefullname <<<"$CHECK_JSON")"
CHECK_ENROLLED="$(json_field enrolled <<<"$CHECK_JSON")"
CHECK_FILEEXIST="$(json_field fileexist <<<"$CHECK_JSON")"
CHECK_FILESIZE="$(json_field filesize <<<"$CHECK_JSON")"
CHECK_FILE_URL="$(json_field fileurl <<<"$CHECK_JSON")"
case "$CHECK_RELEASE" in
    5.3*) ;;
    *) fail "the upgraded site reports Moodle '$CHECK_RELEASE', not 5.3" ;;
esac
[ "$CHECK_COURSE_ID" = "$COURSE_ID" ] || fail "the course id changed during the upgrade"
[ "$CHECK_ENROLLED" = "True" ] || fail "the second user is no longer enrolled"
[ "$CHECK_FILEEXIST" = "True" ] || fail "the uploaded file is missing after the upgrade"
[ "$CHECK_FILESIZE" = "$UPLOAD_SIZE" ] || fail "the uploaded file has $CHECK_FILESIZE bytes, expected $UPLOAD_SIZE"

rm -f "$ADMIN_JAR" "$STUDENT_JAR"
http_login "$ADMIN_USER" "$ADMIN_PASS" "$ADMIN_JAR" new-admin \
    || fail "the upgraded site rejected the admin login"
http_login "$STUDENT_USER" "$STUDENT_PASS" "$STUDENT_JAR" new-student \
    || fail "the upgraded site rejected the second user login"

curl -fsSL -b "$ADMIN_JAR" "$BASE_URL/course/view.php?id=$COURSE_ID" -o "$WORKDIR/course-admin.html" \
    || fail "the admin could not open the course"
grep -q "$CHECK_COURSE_NAME" "$WORKDIR/course-admin.html" || fail "the course page does not show the course name"
curl -fsSL -b "$STUDENT_JAR" "$BASE_URL/course/view.php?id=$COURSE_ID" -o "$WORKDIR/course-student.html" \
    || fail "the second user could not open the enrolled course"
grep -q "$CHECK_COURSE_NAME" "$WORKDIR/course-student.html" || fail "the second user does not see the course"

curl -fsS -b "$ADMIN_JAR" "$CHECK_FILE_URL" -o "$DOWNLOAD_FILE" \
    || fail "the upgraded site did not serve the uploaded file"
cmp "$UPLOAD_FILE" "$DOWNLOAD_FILE" || fail "the upgraded site changed the uploaded file"
echo "Upgraded site: Moodle $CHECK_RELEASE, both users log in, course and enrolment intact, file byte-identical"

echo "==> Checking that cron runs after the upgrade"
EXECUTED_TASKS=0
for _ in $(seq 1 90); do
    EXECUTED_TASKS="$(docker exec -u www-data "$NEW_APP" php /tmp/upgrade-seed.php scheduled-runtime "$UPGRADE_EPOCH" 2>/dev/null | tr -d '\r' || true)"
    if [ "${EXECUTED_TASKS:-0}" -gt 0 ]; then
        break
    fi
    sleep 2
done
[ "${EXECUTED_TASKS:-0}" -gt 0 ] || fail "no scheduled task ran after the upgrade"
echo "Scheduled tasks executed by cron: $EXECUTED_TASKS"

ROOT_OWNED="$(docker exec "$NEW_APP" find /usr/share/nginx/html/moodledata -user root -print -quit)"
[ -z "$ROOT_OWNED" ] || fail "cron left root-owned files in moodledata: $ROOT_OWNED"

echo
echo "Upgrade summary"
echo "  old image:  $OLD_IMAGE"
echo "  old DB:     $OLD_DB_VERSION"
echo "  new DB:     $NEW_DB_VERSION"
echo "  new image:  $NEW_IMAGE"
echo "  result:     Moodle $CHECK_RELEASE, admin and student login, course and enrolment intact, file byte-identical, cron ran"
echo "All checks passed"
