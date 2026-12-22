#!/usr/bin/env bash
# Starts the stack on throwaway volumes and checks the log and queue paths end
# to end. It uses the stack's normal ports, so stop your own stack first.
set -euo pipefail

cd "$(dirname "$0")/.."

work=$(mktemp -d)
mkdir "$work/logs"
chmod 755 "$work" "$work/logs"
log="$work/logs/smoke.log"

export RABBITMQ_USER=smoke
RABBITMQ_PASSWORD=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
export RABBITMQ_PASSWORD
export LOG_TIMEZONE=Asia/Ho_Chi_Minh

cat > "$work/override.yml" <<YML
services:
  logstash:
    volumes:
      - $work/logs:/var/log/app:ro,z
YML

dc() { docker compose -p centrallog-smoke -f docker-compose.yml -f "$work/override.yml" "$@"; }

cleanup() {
    status=$?
    if [ "$status" -ne 0 ]; then dc ps -a || true; dc logs --tail 40 || true; fi
    dc down -v -t 10 >/dev/null 2>&1 || true
    rm -rf "$work"
    exit "$status"
}
trap cleanup EXIT

es=http://127.0.0.1:9200
mq=http://127.0.0.1:15672/api
count() {
    curl -fsS -X POST "$es/logs-app-dev/_refresh" >/dev/null 2>&1 || true
    curl -fsS "$es/logs-app-dev/_count?q=$1" 2>/dev/null | sed -n 's/.*"count":\([0-9]*\).*/\1/p'
}
expect() { # query, wanted count, description
    for _ in $(seq 60); do
        if [ "$(count "$1")" = "$2" ]; then echo "ok: $3"; return; fi
        sleep 1
    done
    echo "FAIL: $3 (wanted $2, got '$(count "$1")')"; return 1
}

dc up -d --wait --wait-timeout 240

cp samples/debug.log "$log"
printf '%s\n' \
    '2022-07-13 00:02:50,000 ERROR HelloController:20 - Request failed' \
    'java.lang.IllegalStateException: boom' \
    '    at HelloController.hello(HelloController.java:20)' >> "$log"
chmod 644 "$log"

expect '*' 5 'four sample lines and one stack trace give five events'
expect 'log.level:ERROR' 2 'log level is searchable'
expect 'message:boom' 1 'stack trace stays in its event'
expect 'tags:_grokparsefailure%20OR%20tags:_dateparsefailure' 0 'every event was parsed'
expect '@timestamp:%5B2022-07-12T17:02:49Z%20TO%202022-07-12T17:02:51Z%5D' 5 'timestamps come from the log'

curl -fsS -u "$RABBITMQ_USER:$RABBITMQ_PASSWORD" -X PUT -H 'content-type: application/json' \
    -d '{"durable":true}' "$mq/queues/%2F/smoke" >/dev/null

# Containers are recreated here; only the named volumes survive.
dc down -t 30 >/dev/null 2>&1
dc up -d --wait --wait-timeout 240

echo '2022-07-13 00:02:51,000 INFO  HelloController:21 - After restart' >> "$log"
expect 'message:restart' 1 'new lines are read after a restart'
expect '*' 6 'old lines are not indexed again'
curl -fsS -u "$RABBITMQ_USER:$RABBITMQ_PASSWORD" "$mq/queues/%2F/smoke" >/dev/null
echo 'ok: RabbitMQ queue survives down and up'
