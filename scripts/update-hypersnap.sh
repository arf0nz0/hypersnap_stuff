#!/usr/bin/env bash
#
# Author: arfonzo [AT] imgnai [DOT] com
#
# Automatically update Hypersnap validators.toml and Docker images.
#
# Installation:
#   chmod +x ~/hypersnap/update-hypersnap.sh
#
# Test without modifying production state:
#   ~/hypersnap/update-hypersnap.sh --dry-run
#   ~/hypersnap/update-hypersnap.sh --dry-run --test-archive
#
# Run manually:
#   ~/hypersnap/update-hypersnap.sh
#
# Run every 15 minutes via cron:
#   */15 * * * * $HOME/hypersnap/update-hypersnap.sh >> $HOME/hypersnap/update.log 2>&1
#
# View log:
#   tail -f ~/hypersnap/update.log
#
# Requirements:
#   Docker Engine, Docker Compose v2.1+, curl with ETag support,
#   Python 3.11+, flock, pigz (or gzip fallback) and standard GNU utilities.
#
# Safety:
#   - Uses conditional HTTP requests to avoid downloading unchanged validators.toml.
#   - Backs up the previous validators.toml before replacing it.
#   - Validates TOML before installation.
#   - Replaces validators.toml atomically.
#   - Pulls updated images before stopping any container.
#   - Archives recent Hypersnap logs while the old container runs, with a live
#     follow stream through container exit so no pre-recreate logs are lost.
#   - Only restarts Hypersnap when validators.toml changes and Hypersnap was not
#     already recreated in the same run.
#   - Compose recreates services whose images have changed without auto-starting
#     stopped containers.
#   - Does not run compose down, remove volumes, prune images or remove orphans.
#   - Uses separate pending markers to recover from interrupted updates.
#   - Prevents concurrent executions with flock (skipped in --dry-run).

set -Eeuo pipefail

DRY_RUN=0
TEST_ARCHIVE=0

usage() {
    cat <<'EOF'
Usage: update-hypersnap.sh [OPTIONS]

Automatically update Hypersnap validators.toml and Docker images.

Options:
  --dry-run        Run read-only checks (validators.toml fetch/parse, Compose
                   drift check, and adaptive --tail probe) without touching
                   locks, files, images, archives, or containers.
  --test-archive   Requires --dry-run. Runs the full two-stream archiver into a
                   temporary directory, verifies gzip integrity and timestamps,
                   and removes all temporary files on exit.
  -h, --help       Show this help message and exit.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)
            DRY_RUN=1
            ;;
        --test-archive)
            TEST_ARCHIVE=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf 'ERROR: Unknown option: %s\n' "$1" >&2
            usage >&2
            exit 1
            ;;
    esac
    shift
done

if [[ "$TEST_ARCHIVE" -eq 1 && "$DRY_RUN" -eq 0 ]]; then
    printf 'ERROR: --test-archive requires --dry-run.\n' >&2
    usage >&2
    exit 1
fi

HYPERSNAP_DIR="${HYPERSNAP_DIR:-${HOME:?HOME is not set}/hypersnap}"
COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.yml}"
VALIDATORS_URL="https://raw.githubusercontent.com/farcasterorg/hypersnap/main/validators.toml"

VALIDATORS_FILE="$HYPERSNAP_DIR/validators.toml"
ETAG_FILE="$HYPERSNAP_DIR/.validators.toml.etag"

VALIDATORS_PENDING="$HYPERSNAP_DIR/.validators-restart-pending"
IMAGES_PENDING="$HYPERSNAP_DIR/.images-update-pending"

LOCK_FILE="$HYPERSNAP_DIR/.update.lock"

ARCHIVE_WINDOW_SEC="${ARCHIVE_WINDOW_SEC:-7200}"
ARCHIVE_TAIL_INITIAL="${ARCHIVE_TAIL_INITIAL:-1000000}"
ARCHIVE_TAIL_MIN_STEP="${ARCHIVE_TAIL_MIN_STEP:-100000}"
ARCHIVE_TAIL_MAX="${ARCHIVE_TAIL_MAX:-10000000}"
ARCHIVE_PROBE_MAX_ATTEMPTS="${ARCHIVE_PROBE_MAX_ATTEMPTS:-8}"
ARCHIVE_FOLLOW_TAIL="${ARCHIVE_FOLLOW_TAIL:-20000}"
ARCHIVE_RETENTION_DAYS="${ARCHIVE_RETENTION_DAYS:-7}"
ARCHIVE_COMPRESS_JOBS="${ARCHIVE_COMPRESS_JOBS:-4}"
TEST_ARCHIVE_FOLLOW_SEC="${TEST_ARCHIVE_FOLLOW_SEC:-5}"

log() {
    local prefix=""
    if [[ "$DRY_RUN" -eq 1 ]]; then
        prefix="[dry-run] "
    fi
    printf '[%s] %s%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$prefix" "$*"
}

die() {
    log "ERROR: $*"
    exit 1
}

validate_pos_int() {
    local name="$1"
    local value="$2"
    if [[ ! "$value" =~ ^[1-9][0-9]*$ ]]; then
        die "$name must be a positive integer (got: '$value')."
    fi
}

# Check dependencies.
for cmd in docker curl python3 flock sort cmp mktemp date cp chmod mv rm touch grep head cat find mkdir sleep mkfifo; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"
done

validate_pos_int "ARCHIVE_WINDOW_SEC" "$ARCHIVE_WINDOW_SEC"
validate_pos_int "ARCHIVE_TAIL_INITIAL" "$ARCHIVE_TAIL_INITIAL"
validate_pos_int "ARCHIVE_TAIL_MIN_STEP" "$ARCHIVE_TAIL_MIN_STEP"
validate_pos_int "ARCHIVE_TAIL_MAX" "$ARCHIVE_TAIL_MAX"
validate_pos_int "ARCHIVE_PROBE_MAX_ATTEMPTS" "$ARCHIVE_PROBE_MAX_ATTEMPTS"
validate_pos_int "ARCHIVE_FOLLOW_TAIL" "$ARCHIVE_FOLLOW_TAIL"
validate_pos_int "ARCHIVE_RETENTION_DAYS" "$ARCHIVE_RETENTION_DAYS"
validate_pos_int "ARCHIVE_COMPRESS_JOBS" "$ARCHIVE_COMPRESS_JOBS"
validate_pos_int "TEST_ARCHIVE_FOLLOW_SEC" "$TEST_ARCHIVE_FOLLOW_SEC"

if (( ARCHIVE_TAIL_INITIAL > ARCHIVE_TAIL_MAX )); then
    die "ARCHIVE_TAIL_INITIAL ($ARCHIVE_TAIL_INITIAL) must not exceed ARCHIVE_TAIL_MAX ($ARCHIVE_TAIL_MAX)."
fi

if command -v pigz >/dev/null 2>&1; then
    COMPRESS_BIN="pigz"
    COMPRESS_PART1_CMD=(pigz -1 -p "$ARCHIVE_COMPRESS_JOBS")
    COMPRESS_FOLLOW_CMD=(pigz -1 -p 1)
elif command -v gzip >/dev/null 2>&1; then
    COMPRESS_BIN="gzip"
    COMPRESS_PART1_CMD=(gzip -1)
    COMPRESS_FOLLOW_CMD=(gzip -1)
else
    die "Required compressor not found: pigz or gzip"
fi

curl --help all | grep -q -- '--etag-compare' ||
    die "Installed curl does not support ETag conditional requests."

[[ -d "$HYPERSNAP_DIR" ]] || die "Directory not found: $HYPERSNAP_DIR"

cd "$HYPERSNAP_DIR"

[[ -f "$VALIDATORS_FILE" ]] || die "Missing local validators.toml: $VALIDATORS_FILE"
[[ -f "$COMPOSE_FILE" ]] || die "Missing Compose file: $COMPOSE_FILE"

# Prevent overlapping executions (skipped in --dry-run).
if [[ "$DRY_RUN" -eq 0 ]]; then
    exec 9>"$LOCK_FILE"
    flock -n 9 || exit 0
else
    log "Skipping lock acquisition ($LOCK_FILE)."
fi

COMPOSE=(docker compose -f "$COMPOSE_FILE")
if [[ -f docker-compose.override.yml ]]; then
    COMPOSE+=(-f docker-compose.override.yml)
fi

# Verify Docker and Compose.
docker info >/dev/null 2>&1 || die "Docker is unavailable."

"${COMPOSE[@]}" config --quiet ||
    die "Compose configuration is invalid."

"${COMPOSE[@]}" config --services | grep -Fxq hypersnap ||
    die "Compose service 'hypersnap' was not found."

# Initialize trap-managed globals before registering traps.
TMP_DIR=""
NEW_VALIDATORS=""
ARCHIVE_TMP_FILE=""
ARCHIVE_LOGS_PID=""
ARCHIVE_COMP_PID=""
SLEEP_PID=""
ARCHIVE_ACTIVE=0
ARCHIVE_HAS_FOLLOW=0
ARCHIVE_DIR=""
ARCHIVE_STAMP=""
ARCHIVE_PART1_GZ=""
ARCHIVE_PART2_GZ=""
ARCHIVE_FOLLOW_FIFO=""
RESOLVED_TAIL="all"
PROBE_FIRST_TS=""
PROBE_TARGET_ISO=""
PROBE_ATTEMPTS=0
TEST_START_EPOCH=0
WOULD_UPDATE_VALIDATORS=0
WOULD_RECREATE_HYPERSNAP=0
ANY_EXISTING_IMAGE_DRIFT=0
HYPERSNAP_IMAGE_DRIFT=0
HYPERSNAP_CONFIG_DRIFT=0
OLD_HYPERSNAP_CID=""
NEW_HYPERSNAP_CID=""

wait_pid_bounded() {
    local pid="$1"
    local max_sec="$2"
    local ticks=$(( max_sec * 5 ))
    local i=0

    while (( i < ticks )); do
        if ! kill -0 "$pid" 2>/dev/null; then
            return 0
        fi
        sleep 0.2
        i=$(( i + 1 ))
    done
    ! kill -0 "$pid" 2>/dev/null
}

stop_pid_bounded() {
    local pid="$1"
    local term_sec="${2:-2}"

    [[ -n "$pid" ]] || return 0
    if kill -0 "$pid" 2>/dev/null; then
        kill -TERM "$pid" 2>/dev/null || true
        if ! wait_pid_bounded "$pid" "$term_sec"; then
            kill -KILL "$pid" 2>/dev/null || true
        fi
    fi
    wait "$pid" 2>/dev/null || true
}

cleanup() {
    if [[ -n "${SLEEP_PID:-}" ]]; then
        kill -TERM "$SLEEP_PID" 2>/dev/null || true
        wait "$SLEEP_PID" 2>/dev/null || true
        SLEEP_PID=""
    fi
    if [[ -n "${ARCHIVE_LOGS_PID:-}" ]]; then
        stop_pid_bounded "$ARCHIVE_LOGS_PID" 2
        ARCHIVE_LOGS_PID=""
    fi
    if [[ -n "${ARCHIVE_COMP_PID:-}" ]]; then
        if ! wait_pid_bounded "$ARCHIVE_COMP_PID" 2; then
            stop_pid_bounded "$ARCHIVE_COMP_PID" 1
        else
            wait "$ARCHIVE_COMP_PID" 2>/dev/null || true
        fi
        ARCHIVE_COMP_PID=""
    fi
    [[ -z "${ARCHIVE_TMP_FILE:-}" ]] || rm -f -- "$ARCHIVE_TMP_FILE" 2>/dev/null || true
    [[ -z "${NEW_VALIDATORS:-}" ]] || rm -f -- "$NEW_VALIDATORS" 2>/dev/null || true
    [[ -z "${TMP_DIR:-}" ]] || rm -rf -- "$TMP_DIR" 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# Create temporary working files.
TMP_DIR=$(mktemp -d)
if [[ "$DRY_RUN" -eq 0 ]]; then
    NEW_VALIDATORS=$(mktemp "$HYPERSNAP_DIR/.validators.toml.XXXXXXXX")
else
    NEW_VALIDATORS="$TMP_DIR/validators.toml"
fi
TMP_ETAG="$TMP_DIR/validators.etag"

# ----------------------------------------------------------------------
# 1. Check validators.toml using HTTP ETag conditional requests.
# ----------------------------------------------------------------------

log "Checking upstream validators.toml..."

CURL_ARGS=(
    --fail
    --location
    --silent
    --show-error
    --retry 3
    --retry-delay 2
    --connect-timeout 15
    --max-time 120
    --etag-save "$TMP_ETAG"
    --output "$NEW_VALIDATORS"
    --write-out '%{http_code}'
)

# Send If-None-Match when we have a previously saved ETag.
if [[ -s "$ETAG_FILE" ]]; then
    CURL_ARGS+=(--etag-compare "$ETAG_FILE")
fi

HTTP_STATUS=$(curl "${CURL_ARGS[@]}" "$VALIDATORS_URL") ||
    die "Failed to check/download validators.toml."

case "$HTTP_STATUS" in
    304)
        log "validators.toml is unchanged (HTTP 304)."
        ;;

    200)
        # Validate downloaded TOML before installing it.
        if ! python3 - "$NEW_VALIDATORS" <<'PY'
import sys
import tomllib

with open(sys.argv[1], "rb") as f:
    data = tomllib.load(f)

validator_sets = data.get("consensus", {}).get("validator_sets")

if not isinstance(validator_sets, list) or not validator_sets:
    raise ValueError("Missing or empty consensus.validator_sets")
PY
        then
            die "Downloaded validators.toml failed validation."
        fi

        if cmp -s "$VALIDATORS_FILE" "$NEW_VALIDATORS"; then
            log "validators.toml content is unchanged."
        elif [[ "$DRY_RUN" -eq 1 ]]; then
            WOULD_UPDATE_VALIDATORS=1
            log "Would back up and install updated validators.toml (and mark restart pending)."
        else
            BACKUP_FILE="$VALIDATORS_FILE.backup.$(date '+%Y%m%d-%H%M%S').$$"

            [[ ! -e "$BACKUP_FILE" ]] ||
                die "Backup already exists: $BACKUP_FILE"

            log "Backing up current validators.toml to $BACKUP_FILE"

            cp -p -- "$VALIDATORS_FILE" "$BACKUP_FILE"

            cmp -s "$VALIDATORS_FILE" "$BACKUP_FILE" ||
                die "Backup verification failed."

            # Record pending work before replacing the file.
            touch "$VALIDATORS_PENDING"

            chmod --reference="$VALIDATORS_FILE" "$NEW_VALIDATORS"

            # Atomic replacement on the same filesystem.
            mv -f -- "$NEW_VALIDATORS" "$VALIDATORS_FILE"
            NEW_VALIDATORS=""

            log "Installed updated validators.toml."
        fi

        # Save the new ETag only after successful validation (skipped in --dry-run).
        if [[ "$DRY_RUN" -eq 0 ]]; then
            if [[ -s "$TMP_ETAG" ]]; then
                mv -f -- "$TMP_ETAG" "$ETAG_FILE"
            else
                rm -f -- "$ETAG_FILE"
            fi
        fi
        ;;

    *)
        die "Unexpected HTTP status checking validators.toml: $HTTP_STATUS"
        ;;
esac

# ----------------------------------------------------------------------
# Helpers for Docker drift detection and zero-hole pre-recreate archival.
# ----------------------------------------------------------------------

get_service_primary_cid() {
    local svc="$1"
    local cids cid oneoff

    cids=$("${COMPOSE[@]}" ps -a -q "$svc" 2>/dev/null || true)
    while IFS= read -r cid; do
        cid="${cid%$'\r'}"
        [[ -n "$cid" ]] || continue
        oneoff=$(docker inspect --format '{{index .Config.Labels "com.docker.compose.oneoff"}}' "$cid" 2>/dev/null || true)
        oneoff="${oneoff%$'\r'}"
        if [[ "$oneoff" == "True" || "$oneoff" == "true" ]]; then
            continue
        fi
        printf '%s\n' "$cid"
        return 0
    done <<< "$cids"
    return 0
}

snapshot_images() {
    local image image_id

    while IFS= read -r image; do
        image="${image%$'\r'}"
        [[ -n "$image" ]] || continue

        if image_id=$(docker image inspect --format '{{.Id}}' "$image" 2>/dev/null); then
            image_id="${image_id%$'\r'}"
            printf '%s %s\n' "$image" "$image_id"
        else
            printf '%s MISSING\n' "$image"
        fi
    done < "$TMP_DIR/images" | sort
}

check_existing_image_drift() {
    local svc img cid container_img_id target_img_id

    ANY_EXISTING_IMAGE_DRIFT=0
    HYPERSNAP_IMAGE_DRIFT=0

    while IFS=$'\t' read -r svc img; do
        img="${img%$'\r'}"
        [[ -n "$svc" && -n "$img" ]] || continue

        cid=$(get_service_primary_cid "$svc")
        [[ -n "$cid" ]] || continue

        container_img_id=$(docker inspect --format '{{.Image}}' "$cid" 2>/dev/null || true)
        target_img_id=$(docker image inspect --format '{{.Id}}' "$img" 2>/dev/null || true)
        container_img_id="${container_img_id%$'\r'}"
        target_img_id="${target_img_id%$'\r'}"

        if [[ -n "$container_img_id" && -n "$target_img_id" && "$container_img_id" != "$target_img_id" ]]; then
            ANY_EXISTING_IMAGE_DRIFT=1
            if [[ "$svc" == "hypersnap" ]]; then
                HYPERSNAP_IMAGE_DRIFT=1
            fi
            log "Container image drift detected for service '$svc'."
        fi
    done < "$TMP_DIR/service-images"
}

check_hypersnap_config_drift() {
    local cid="$1"
    local hash_line compose_hash container_hash

    HYPERSNAP_CONFIG_DRIFT=0
    [[ -n "$cid" ]] || return 0

    hash_line=$("${COMPOSE[@]}" config --hash hypersnap 2>/dev/null || true)
    hash_line="${hash_line%$'\r'}"
    compose_hash="${hash_line##* }"

    if [[ "$hash_line" != *" "* || -z "$compose_hash" || "$compose_hash" == "hypersnap" ]]; then
        return 0
    fi

    container_hash=$(docker inspect --format '{{index .Config.Labels "com.docker.compose.config-hash"}}' "$cid" 2>/dev/null || true)
    container_hash="${container_hash%$'\r'}"

    if [[ -n "$container_hash" && "$compose_hash" != "$container_hash" ]]; then
        HYPERSNAP_CONFIG_DRIFT=1
        log "Compose configuration drift detected for service 'hypersnap'."
    fi
}

resolve_archive_tail() {
    local cid="$1"
    local probe_now probe_target created_iso created_epoch
    local tail_lines prev_first_epoch attempt hit_cap
    local first_line first_ts first_epoch pad covered_sec needed min_next
    local rfc3339_re='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$'

    RESOLVED_TAIL="all"
    PROBE_FIRST_TS=""
    PROBE_ATTEMPTS=0

    probe_now=$(date -u +%s)
    probe_target=$(( probe_now - ARCHIVE_WINDOW_SEC ))
    PROBE_TARGET_ISO=$(date -u -d "@$probe_target" '+%Y-%m-%dT%H:%M:%SZ')

    # Use container creation time (not StartedAt), because compose restart keeps old logs.
    created_iso=$(docker inspect --format '{{.Created}}' "$cid" 2>/dev/null || true)
    created_iso="${created_iso%$'\r'}"
    if [[ -n "$created_iso" && "$created_iso" =~ $rfc3339_re ]]; then
        created_epoch=$(date -u -d "$created_iso" +%s 2>/dev/null || true)
        if [[ "$created_epoch" =~ ^[0-9]+$ ]] && (( created_epoch >= probe_target )); then
            RESOLVED_TAIL="all"
            PROBE_FIRST_TS="$created_iso"
            log "Container created within archive window ($created_iso); reading full log without --tail."
            return 0
        fi
    fi

    tail_lines="$ARCHIVE_TAIL_INITIAL"
    prev_first_epoch=0
    attempt=0
    hit_cap=0
    if (( tail_lines >= ARCHIVE_TAIL_MAX )); then
        hit_cap=1
    fi

    while true; do
        attempt=$(( attempt + 1 ))
        PROBE_ATTEMPTS="$attempt"

        # Temporarily disable pipefail so SIGPIPE (141) from head -n 1 is not fatal.
        first_line=$(
            set +o pipefail
            docker logs --timestamps --tail "$tail_lines" "$cid" 2>&1 | head -n 1
        )
        first_line="${first_line%$'\r'}"

        if [[ -z "$first_line" ]]; then
            RESOLVED_TAIL="all"
            PROBE_FIRST_TS="empty"
            return 0
        fi

        first_ts="${first_line%% *}"
        if [[ ! "$first_ts" =~ $rfc3339_re ]]; then
            log "WARNING: Tail probe returned non-timestamp output; falling back to --since without --tail."
            RESOLVED_TAIL="all"
            return 0
        fi

        first_epoch=$(date -u -d "$first_ts" +%s 2>/dev/null || true)
        if [[ ! "$first_epoch" =~ ^[0-9]+$ ]]; then
            log "WARNING: Could not parse tail probe timestamp '$first_ts'; falling back to --since without --tail."
            RESOLVED_TAIL="all"
            return 0
        fi

        PROBE_FIRST_TS="$first_ts"

        # Strict < avoids sub-second truncation at the target boundary.
        if (( first_epoch < probe_target )); then
            pad=$(( tail_lines / 50 ))
            if (( pad < 20000 )); then
                pad=20000
            fi
            RESOLVED_TAIL=$(( tail_lines + pad ))
            return 0
        fi

        if (( prev_first_epoch > 0 && first_epoch >= prev_first_epoch )); then
            RESOLVED_TAIL="all"
            return 0
        fi
        prev_first_epoch="$first_epoch"

        if (( hit_cap == 1 || attempt >= ARCHIVE_PROBE_MAX_ATTEMPTS )); then
            log "Adaptive tail probe reached limit ($tail_lines lines, $attempt attempts); falling back to --since without --tail."
            RESOLVED_TAIL="all"
            return 0
        fi

        covered_sec=$(( probe_now - first_epoch ))
        if (( covered_sec <= 0 )); then
            needed=$(( tail_lines * 2 ))
        else
            needed=$(( (tail_lines * ARCHIVE_WINDOW_SEC * 115 + covered_sec * 100 - 1) / (covered_sec * 100) ))
        fi

        min_next=$(( tail_lines + ARCHIVE_TAIL_MIN_STEP ))
        if (( needed < min_next )); then
            needed="$min_next"
        fi

        if (( needed >= ARCHIVE_TAIL_MAX )); then
            tail_lines="$ARCHIVE_TAIL_MAX"
            hit_cap=1
        else
            tail_lines="$needed"
        fi
    done
}

archive_start_and_part1() {
    local cid="$1"
    local t0_epoch target_epoch t0_iso target_iso cid_running
    local log_args=()

    ARCHIVE_ACTIVE=0
    ARCHIVE_HAS_FOLLOW=0
    ARCHIVE_PART1_GZ="$TMP_DIR/part1.log.gz"
    ARCHIVE_PART2_GZ="$TMP_DIR/part2.log.gz"
    ARCHIVE_FOLLOW_FIFO="$TMP_DIR/follow.fifo"

    if [[ "$DRY_RUN" -eq 0 ]]; then
        # Optional one-time setup (as root) for /var/log/hypersnap-archives:
        #   mkdir -p /var/log/hypersnap-archives &&
        #   chgrp <user> /var/log/hypersnap-archives &&
        #   chmod 2775 /var/log/hypersnap-archives
        ARCHIVE_DIR="/var/log/hypersnap-archives"
        if ! (mkdir -p "$ARCHIVE_DIR" 2>/dev/null && [[ -w "$ARCHIVE_DIR" ]]); then
            ARCHIVE_DIR="$HYPERSNAP_DIR/log-archives"
            if ! (mkdir -p "$ARCHIVE_DIR" 2>/dev/null && [[ -w "$ARCHIVE_DIR" ]]); then
                log "WARNING: Cannot create writable archive directory ($ARCHIVE_DIR)."
                return 1
            fi
        fi
    fi

    resolve_archive_tail "$cid"

    t0_epoch=$(date -u +%s)
    target_epoch=$(( t0_epoch - ARCHIVE_WINDOW_SEC ))
    t0_iso=$(date -u -d "@$t0_epoch" '+%Y-%m-%dT%H:%M:%SZ')
    target_iso=$(date -u -d "@$target_epoch" '+%Y-%m-%dT%H:%M:%SZ')
    ARCHIVE_STAMP=$(date -u -d "@$t0_epoch" '+%Y%m%dT%H%M%SZ')

    log "Archiving Hypersnap logs (tail=$RESOLVED_TAIL, attempts=$PROBE_ATTEMPTS, since=$target_iso, until=$t0_iso, compressor=$COMPRESS_BIN)..."

    cid_running=$(docker inspect --format '{{.State.Running}}' "$cid" 2>/dev/null || echo false)
    cid_running="${cid_running%$'\r'}"

    if [[ "$cid_running" == "true" ]]; then
        rm -f -- "$ARCHIVE_FOLLOW_FIFO" "$ARCHIVE_PART2_GZ" || return 1
        mkfifo "$ARCHIVE_FOLLOW_FIFO" || return 1

        # Close lock FD 9 in background children so neither can hold .update.lock.
        "${COMPRESS_FOLLOW_CMD[@]}" < "$ARCHIVE_FOLLOW_FIFO" > "$ARCHIVE_PART2_GZ" 9>&- &
        ARCHIVE_COMP_PID=$!

        docker logs --follow --tail "$ARCHIVE_FOLLOW_TAIL" --since "$t0_iso" "$cid" > "$ARCHIVE_FOLLOW_FIFO" 2>&1 9>&- &
        ARCHIVE_LOGS_PID=$!

        sleep 0.5

        if ! kill -0 "$ARCHIVE_COMP_PID" 2>/dev/null || ! kill -0 "$ARCHIVE_LOGS_PID" 2>/dev/null; then
            stop_pid_bounded "$ARCHIVE_LOGS_PID" 1
            ARCHIVE_LOGS_PID=""
            stop_pid_bounded "$ARCHIVE_COMP_PID" 1
            ARCHIVE_COMP_PID=""
            rm -f -- "$ARCHIVE_FOLLOW_FIFO" "$ARCHIVE_PART2_GZ"
            if [[ "$DRY_RUN" -eq 1 ]]; then
                log "ERROR: Live tail watcher exited early during --test-archive."
                return 1
            fi
            log "WARNING: Live tail watcher exited early; archiving history only."
            ARCHIVE_HAS_FOLLOW=0
        else
            ARCHIVE_HAS_FOLLOW=1
        fi
    fi

    log_args=(--since "$target_iso")
    if [[ "$RESOLVED_TAIL" != "all" ]]; then
        log_args+=(--tail "$RESOLVED_TAIL")
    fi
    if [[ "$ARCHIVE_HAS_FOLLOW" -eq 1 ]]; then
        log_args+=(--until "$t0_iso")
    fi

    if ! docker logs "${log_args[@]}" "$cid" 2>&1 | "${COMPRESS_PART1_CMD[@]}" > "$ARCHIVE_PART1_GZ"; then
        stop_pid_bounded "$ARCHIVE_LOGS_PID" 1
        ARCHIVE_LOGS_PID=""
        stop_pid_bounded "$ARCHIVE_COMP_PID" 1
        ARCHIVE_COMP_PID=""
        rm -f -- "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" "$ARCHIVE_FOLLOW_FIFO"
        log "WARNING: Part 1 log archive command failed."
        return 1
    fi

    if ! "$COMPRESS_BIN" -t "$ARCHIVE_PART1_GZ" 2>/dev/null; then
        stop_pid_bounded "$ARCHIVE_LOGS_PID" 1
        ARCHIVE_LOGS_PID=""
        stop_pid_bounded "$ARCHIVE_COMP_PID" 1
        ARCHIVE_COMP_PID=""
        rm -f -- "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" "$ARCHIVE_FOLLOW_FIFO"
        log "WARNING: Part 1 log archive failed integrity check."
        return 1
    fi

    ARCHIVE_ACTIVE=1
    return 0
}

archive_finalize() {
    local old_cid="$1"
    local new_cid="$2"
    local up_rc="$3"
    local old_still_running="true"
    local part2_ok=0
    local comp_rc=1
    local final_file test_final_gz stats elapsed

    if [[ "$DRY_RUN" -eq 0 ]]; then
        old_still_running=$(docker inspect --format '{{.State.Running}}' "$old_cid" 2>/dev/null || echo false)
        old_still_running="${old_still_running%$'\r'}"
    fi

    if [[ "$ARCHIVE_HAS_FOLLOW" -eq 1 ]]; then
        if [[ -n "$ARCHIVE_LOGS_PID" ]]; then
            if [[ "$DRY_RUN" -eq 1 || "$old_still_running" == "true" ]]; then
                stop_pid_bounded "$ARCHIVE_LOGS_PID" 2
            else
                if ! wait_pid_bounded "$ARCHIVE_LOGS_PID" 15; then
                    stop_pid_bounded "$ARCHIVE_LOGS_PID" 2
                else
                    wait "$ARCHIVE_LOGS_PID" 2>/dev/null || true
                fi
            fi
            ARCHIVE_LOGS_PID=""
        fi

        if [[ -n "$ARCHIVE_COMP_PID" ]]; then
            if wait_pid_bounded "$ARCHIVE_COMP_PID" 10; then
                comp_rc=0
                wait "$ARCHIVE_COMP_PID" 2>/dev/null || comp_rc=$?
            else
                stop_pid_bounded "$ARCHIVE_COMP_PID" 2
                comp_rc=1
            fi
            ARCHIVE_COMP_PID=""
        fi

        if [[ "$comp_rc" -eq 0 && -s "$ARCHIVE_PART2_GZ" ]] && "$COMPRESS_BIN" -t "$ARCHIVE_PART2_GZ" 2>/dev/null; then
            part2_ok=1
        else
            if [[ "$DRY_RUN" -eq 1 ]]; then
                rm -f -- "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" "$ARCHIVE_FOLLOW_FIFO"
                ARCHIVE_ACTIVE=0
                log "ERROR: Live tail archive stream failed integrity check during --test-archive."
                return 1
            fi
            log "WARNING: Live tail stream incomplete; falling back to Part 1 history archive."
        fi
    fi

    if [[ "$DRY_RUN" -eq 0 ]]; then
        if [[ -n "$new_cid" && "$new_cid" == "$old_cid" ]] && [[ "$up_rc" -eq 0 || "$old_still_running" == "true" ]]; then
            rm -f -- "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" "$ARCHIVE_FOLLOW_FIFO"
            ARCHIVE_ACTIVE=0
            log "Hypersnap was not recreated; discarded temporary pre-recreate archive."
            return 0
        fi

        ARCHIVE_TMP_FILE="$ARCHIVE_DIR/.tmp-pre-recreate-${ARCHIVE_STAMP}.$$.log.gz"
        if [[ "$part2_ok" -eq 1 ]]; then
            if ! cat "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" > "$ARCHIVE_TMP_FILE"; then
                rm -f -- "$ARCHIVE_TMP_FILE" "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" "$ARCHIVE_FOLLOW_FIFO"
                ARCHIVE_TMP_FILE=""
                ARCHIVE_ACTIVE=0
                return 1
            fi
        else
            if ! cat "$ARCHIVE_PART1_GZ" > "$ARCHIVE_TMP_FILE"; then
                rm -f -- "$ARCHIVE_TMP_FILE" "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" "$ARCHIVE_FOLLOW_FIFO"
                ARCHIVE_TMP_FILE=""
                ARCHIVE_ACTIVE=0
                return 1
            fi
        fi

        rm -f -- "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" "$ARCHIVE_FOLLOW_FIFO"

        if ! "$COMPRESS_BIN" -t "$ARCHIVE_TMP_FILE" 2>/dev/null; then
            rm -f -- "$ARCHIVE_TMP_FILE"
            ARCHIVE_TMP_FILE=""
            ARCHIVE_ACTIVE=0
            log "WARNING: Final pre-recreate archive failed integrity check; discarded."
            return 1
        fi

        final_file="$ARCHIVE_DIR/pre-recreate-${ARCHIVE_STAMP}.log.gz"
        if ! mv -f -- "$ARCHIVE_TMP_FILE" "$final_file"; then
            rm -f -- "$ARCHIVE_TMP_FILE"
            ARCHIVE_TMP_FILE=""
            ARCHIVE_ACTIVE=0
            return 1
        fi
        ARCHIVE_TMP_FILE=""
        ARCHIVE_ACTIVE=0

        find "$ARCHIVE_DIR" -maxdepth 1 -type f -name 'pre-recreate-*.log.gz' -mtime "+$ARCHIVE_RETENTION_DAYS" -delete 2>/dev/null || true
        log "Saved pre-recreate archive to $final_file (follow_included=$part2_ok)."
        return 0
    fi

    # --dry-run --test-archive verification path (temp files only).
    test_final_gz="$TMP_DIR/test-archive.log.gz"
    if [[ "$part2_ok" -eq 1 ]]; then
        if ! cat "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" > "$test_final_gz"; then
            rm -f -- "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" "$ARCHIVE_FOLLOW_FIFO"
            ARCHIVE_ACTIVE=0
            return 1
        fi
    else
        if ! cat "$ARCHIVE_PART1_GZ" > "$test_final_gz"; then
            rm -f -- "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" "$ARCHIVE_FOLLOW_FIFO"
            ARCHIVE_ACTIVE=0
            return 1
        fi
    fi

    rm -f -- "$ARCHIVE_PART1_GZ" "$ARCHIVE_PART2_GZ" "$ARCHIVE_FOLLOW_FIFO"

    if ! "$COMPRESS_BIN" -t "$test_final_gz" 2>/dev/null; then
        ARCHIVE_ACTIVE=0
        log "ERROR: Test archive failed $COMPRESS_BIN -t integrity check."
        return 1
    fi

    if ! stats=$("$COMPRESS_BIN" -dc "$test_final_gz" | python3 -c '
import os
import re
import sys

ansi_re = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
ts_re = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:[0-9]{2})?")

lines = 0
first_ts = "none"
last_ts = "none"

for raw in sys.stdin.buffer:
    lines += 1
    text = ansi_re.sub("", raw.decode("utf-8", errors="replace"))
    m = ts_re.search(text)
    if m:
        ts = m.group(0)
        if first_ts == "none":
            first_ts = ts
        last_ts = ts

size_bytes = os.path.getsize(sys.argv[1])
print(f"lines={lines} bytes={size_bytes} first_ts={first_ts} last_ts={last_ts}")
' "$test_final_gz"); then
        ARCHIVE_ACTIVE=0
        log "ERROR: Failed to inspect test archive."
        return 1
    fi

    elapsed=$(( $(date -u +%s) - TEST_START_EPOCH ))
    ARCHIVE_ACTIVE=0
    log "Test archive verified (${elapsed}s total, follow_included=$part2_ok): $stats"
    return 0
}

# ----------------------------------------------------------------------
# 2. Check Docker images.
# ----------------------------------------------------------------------

log "Checking Docker images..."

"${COMPOSE[@]}" config --format json > "$TMP_DIR/compose-config.json" ||
    die "Failed to render Compose JSON configuration."

python3 - "$TMP_DIR/compose-config.json" > "$TMP_DIR/service-images" <<'PY' ||
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as f:
    cfg = json.load(f)

services = cfg.get("services") or {}
for name in sorted(services):
    svc = services.get(name) or {}
    img = svc.get("image")
    if isinstance(img, str) and img.strip():
        print(f"{name}\t{img.strip()}")
PY
    die "Failed to parse Compose JSON configuration."

python3 - "$TMP_DIR/service-images" > "$TMP_DIR/images" <<'PY' ||
import sys

imgs = set()
with open(sys.argv[1], "r", encoding="utf-8") as f:
    for line in f:
        parts = line.rstrip("\n").split("\t", 1)
        if len(parts) == 2 and parts[1]:
            imgs.add(parts[1])

for img in sorted(imgs):
    print(img)
PY
    die "Failed to extract Compose image list."

if [[ "$DRY_RUN" -eq 1 ]]; then
    log "Skipping docker compose pull."

    OLD_HYPERSNAP_CID=$(get_service_primary_cid hypersnap)
    check_existing_image_drift
    check_hypersnap_config_drift "$OLD_HYPERSNAP_CID"

    if [[ -n "$OLD_HYPERSNAP_CID" ]] && [[ "$HYPERSNAP_IMAGE_DRIFT" -eq 1 || "$HYPERSNAP_CONFIG_DRIFT" -eq 1 ]]; then
        WOULD_RECREATE_HYPERSNAP=1
    fi

    if [[ "$ANY_EXISTING_IMAGE_DRIFT" -eq 1 || -e "$IMAGES_PENDING" ]]; then
        log "Would run: ${COMPOSE[*]} up -d --pull never (hypersnap_recreate=$WOULD_RECREATE_HYPERSNAP)."
    else
        log "No existing container image drift detected."
    fi

    if [[ -z "$OLD_HYPERSNAP_CID" ]]; then
        log "No hypersnap container found; skipping log probe/archive test."
    elif [[ "$TEST_ARCHIVE" -eq 1 ]]; then
        TEST_START_EPOCH=$(date -u +%s)
        archive_start_and_part1 "$OLD_HYPERSNAP_CID" ||
            die "Dry-run archive test failed during Part 1 capture."
        if [[ "$ARCHIVE_HAS_FOLLOW" -eq 1 ]]; then
            log "Simulating recreate window for ${TEST_ARCHIVE_FOLLOW_SEC}s..."
            sleep "$TEST_ARCHIVE_FOLLOW_SEC" 9>&- &
            SLEEP_PID=$!
            wait "$SLEEP_PID"
            SLEEP_PID=""
        fi
        archive_finalize "$OLD_HYPERSNAP_CID" "$OLD_HYPERSNAP_CID" 0 ||
            die "Dry-run archive test failed during finalization."
    else
        resolve_archive_tail "$OLD_HYPERSNAP_CID"
        log "Adaptive tail probe resolved: tail=$RESOLVED_TAIL attempts=$PROBE_ATTEMPTS first_ts=${PROBE_FIRST_TS:-none} target=$PROBE_TARGET_ISO compressor=$COMPRESS_BIN"
    fi
else
    # Remember whether a previous run left an incomplete image update.
    IMAGES_WERE_PENDING=0

    if [[ -e "$IMAGES_PENDING" ]]; then
        IMAGES_WERE_PENDING=1
        log "Found a pending image update from a previous run."
    fi

    snapshot_images > "$TMP_DIR/images-before"

    "${COMPOSE[@]}" pull ||
        die "Docker image pull failed."

    snapshot_images > "$TMP_DIR/images-after"

    IMAGES_CHANGED=0

    if ! cmp -s "$TMP_DIR/images-before" "$TMP_DIR/images-after"; then
        IMAGES_CHANGED=1
        log "Docker image changes detected."
    else
        log "All Docker images are already up to date."
    fi

    OLD_HYPERSNAP_CID=$(get_service_primary_cid hypersnap)
    check_existing_image_drift
    check_hypersnap_config_drift "$OLD_HYPERSNAP_CID"

    # Mark pending only after a successful pull finds real changes or drift.
    if [[ "$IMAGES_CHANGED" -eq 1 || "$ANY_EXISTING_IMAGE_DRIFT" -eq 1 ]]; then
        touch "$IMAGES_PENDING"
    fi

    # Apply changed images, drifted existing containers, or pending updates.
    if [[ "$IMAGES_CHANGED" -eq 1 || "$IMAGES_WERE_PENDING" -eq 1 || "$ANY_EXISTING_IMAGE_DRIFT" -eq 1 ]]; then
        log "Applying Docker image updates..."

        if [[ -n "$OLD_HYPERSNAP_CID" ]] && [[ "$HYPERSNAP_IMAGE_DRIFT" -eq 1 || "$HYPERSNAP_CONFIG_DRIFT" -eq 1 ]]; then
            archive_start_and_part1 "$OLD_HYPERSNAP_CID" ||
                log "WARNING: pre-recreate log archive failed (continuing)."
        fi

        UP_RC=0
        "${COMPOSE[@]}" up -d --pull never || UP_RC=$?

        NEW_HYPERSNAP_CID=$(get_service_primary_cid hypersnap)

        if [[ "$UP_RC" -ne 0 ]]; then
            if [[ "$ARCHIVE_ACTIVE" -eq 1 ]]; then
                archive_finalize "$OLD_HYPERSNAP_CID" "$NEW_HYPERSNAP_CID" "$UP_RC" ||
                    log "WARNING: pre-recreate log archive finalization failed."
            fi
            die "Failed to apply Docker image updates."
        fi

        if [[ "$ARCHIVE_ACTIVE" -eq 1 ]]; then
            archive_finalize "$OLD_HYPERSNAP_CID" "$NEW_HYPERSNAP_CID" 0 ||
                log "WARNING: pre-recreate log archive finalization failed."
        fi

        if [[ -n "$NEW_HYPERSNAP_CID" && "$NEW_HYPERSNAP_CID" != "$OLD_HYPERSNAP_CID" && -e "$VALIDATORS_PENDING" ]]; then
            log "Hypersnap was recreated with updated validators.toml; skipping redundant restart."
            rm -f -- "$VALIDATORS_PENDING"
        fi

        rm -f -- "$IMAGES_PENDING"

        log "Docker image updates applied."
    fi
fi

# ----------------------------------------------------------------------
# 3. Restart Hypersnap if validators.toml changed or restart was pending.
# ----------------------------------------------------------------------

if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ "$WOULD_UPDATE_VALIDATORS" -eq 1 || -e "$VALIDATORS_PENDING" ]]; then
        if [[ "$WOULD_RECREATE_HYPERSNAP" -eq 1 ]]; then
            log "Hypersnap recreation would load validators.toml; restart would be skipped."
        else
            log "Would run: ${COMPOSE[*]} restart hypersnap"
        fi
    fi
else
    if [[ -e "$VALIDATORS_PENDING" ]]; then
        log "Restarting Hypersnap to load validators.toml..."

        "${COMPOSE[@]}" restart hypersnap ||
            die "Failed to restart Hypersnap."

        rm -f -- "$VALIDATORS_PENDING"

        log "Hypersnap restarted successfully."
    fi
fi

# ----------------------------------------------------------------------
# 4. Finish.
# ----------------------------------------------------------------------

log "Update check completed."
