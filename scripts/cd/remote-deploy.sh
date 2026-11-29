#!/usr/bin/env bash
# Executed on the Swarm manager by AWS Systems Manager Run Command.
# No SSH access or inbound management port is required.
set -Eeuo pipefail
IFS=$'\n\t'

IMAGE_REF="${IMAGE_REF:?IMAGE_REF is required}"
SERVICE_NAME="${SERVICE_NAME:?SERVICE_NAME is required}"
HEALTH_PORT="${HEALTH_PORT:-3000}"
EXPECTED_REPLICAS="${EXPECTED_REPLICAS:-2}"
AWS_REGION="${AWS_REGION:?AWS_REGION is required}"
GHCR_USERNAME="${GHCR_USERNAME:-}"
GHCR_TOKEN_PARAMETER="${GHCR_TOKEN_PARAMETER:-}"

log() {
  printf '[swarm-deploy] %s\n' "$*"
}

fail() {
  printf '[swarm-deploy] ERROR: %s\n' "$*" >&2
  exit 1
}

diagnose() {
  local status=$?
  if (( status != 0 )); then
    printf '[swarm-deploy] Service diagnostics:\n' >&2
    docker service ps "$SERVICE_NAME" --no-trunc 2>&1 || true
    docker service inspect --format '{{json .UpdateStatus}}' "$SERVICE_NAME" 2>&1 || true
  fi
  exit "$status"
}
trap diagnose EXIT

if [[ "$GHCR_TOKEN_PARAMETER" == "-" || "$GHCR_TOKEN_PARAMETER" == "none" ]]; then
  GHCR_TOKEN_PARAMETER=""
fi

[[ "$IMAGE_REF" =~ ^[a-z0-9][a-z0-9._/-]*@sha256:[a-f0-9]{64}$ ]] ||
  fail "IMAGE_REF must be an immutable registry digest reference"
[[ "$SERVICE_NAME" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] ||
  fail "SERVICE_NAME contains unsupported characters"
if [[ ! "$HEALTH_PORT" =~ ^[1-9][0-9]*$ ]] || (( HEALTH_PORT > 65535 )); then
  fail "HEALTH_PORT must be a valid TCP port"
fi
[[ "$EXPECTED_REPLICAS" =~ ^[1-9][0-9]*$ ]] ||
  fail "EXPECTED_REPLICAS must be a positive integer"

command -v docker >/dev/null 2>&1 || fail "Docker CLI is not installed on the manager"
command -v curl >/dev/null 2>&1 || fail "curl is not installed on the manager"
docker info >/dev/null 2>&1 || fail "Docker daemon is not available"
docker node ls >/dev/null 2>&1 || fail "This node is not an active Docker Swarm manager"
docker service inspect "$SERVICE_NAME" >/dev/null 2>&1 ||
  fail "Swarm service '$SERVICE_NAME' does not exist"

if [[ -n "$GHCR_TOKEN_PARAMETER" ]]; then
  [[ -n "$GHCR_USERNAME" ]] ||
    fail "GHCR_USERNAME is required when GHCR_TOKEN_PARAMETER is configured"
  command -v aws >/dev/null 2>&1 ||
    fail "AWS CLI v2 is required on the manager to read the GHCR token from SSM Parameter Store"

  log "Refreshing GHCR credentials from SSM SecureString"
  ghcr_token="$(aws ssm get-parameter \
    --region "$AWS_REGION" \
    --name "$GHCR_TOKEN_PARAMETER" \
    --with-decryption \
    --query 'Parameter.Value' \
    --output text)"
  [[ -n "$ghcr_token" && "$ghcr_token" != "None" ]] ||
    fail "SSM parameter '$GHCR_TOKEN_PARAMETER' did not return a token"
  printf '%s' "$ghcr_token" | docker login ghcr.io --username "$GHCR_USERNAME" --password-stdin >/dev/null
  unset ghcr_token
else
  log "No GHCR token parameter configured; using the manager's existing docker login"
fi

log "Pulling $IMAGE_REF"
pulled=false
for attempt in {1..12}; do
  if docker pull "$IMAGE_REF"; then
    pulled=true
    break
  fi
  log "Pull attempt $attempt/12 failed; retrying in 5 seconds"
  sleep 5
done
[[ "$pulled" == true ]] || fail "Could not pull $IMAGE_REF"

previous_image="$(docker service inspect --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' "$SERVICE_NAME")"
log "Current service image: $previous_image"

log "Starting rolling update (one task at a time, start-first)"
docker service update \
  --detach=false \
  --with-registry-auth \
  --image "$IMAGE_REF" \
  --update-parallelism 1 \
  --update-delay 10s \
  --update-order start-first \
  --update-failure-action rollback \
  --update-monitor 30s \
  "$SERVICE_NAME"

actual_image="$(docker service inspect --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' "$SERVICE_NAME")"
[[ "$actual_image" == "$IMAGE_REF" ]] ||
  fail "Service image is '$actual_image', expected '$IMAGE_REF'"

desired_replicas="$(docker service inspect --format '{{if .Spec.Mode.Replicated}}{{.Spec.Mode.Replicated.Replicas}}{{end}}' "$SERVICE_NAME")"
[[ "$desired_replicas" == "$EXPECTED_REPLICAS" ]] ||
  fail "Service has '$desired_replicas' desired replicas, expected '$EXPECTED_REPLICAS'"

log "Waiting for Swarm update to complete"
update_state=""
deadline=$((SECONDS + 300))

while (( SECONDS < deadline )); do
  update_state="$(docker service inspect --format '{{if .UpdateStatus}}{{.UpdateStatus.State}}{{end}}' "$SERVICE_NAME")"

  case "$update_state" in
    completed|"")
      break
      ;;
    updating)
      log "Swarm update is still in progress; waiting..."
      sleep 5
      ;;
    *)
      fail "Swarm update entered unexpected state '$update_state'"
      ;;
  esac
done

[[ "$update_state" == "completed" || -z "$update_state" ]] ||
  fail "Timed out waiting for Swarm update; current state is '$update_state'"

log "Waiting for $EXPECTED_REPLICAS running replicas"
running=0
deadline=$((SECONDS + 300))

while (( SECONDS < deadline )); do
  running="$(docker service ps "$SERVICE_NAME" \
    --filter desired-state=running \
    --format '{{.CurrentState}}' |
    awk '/^Running/{count++} END{print count+0}')"

  if [[ "$running" -eq "$EXPECTED_REPLICAS" ]]; then
    break
  fi

  log "Replicas not ready yet: running=$running expected=$EXPECTED_REPLICAS"
  sleep 5
done

[[ "$running" -eq "$EXPECTED_REPLICAS" ]] ||
  fail "Only $running running replicas; expected $EXPECTED_REPLICAS"

health_urls=("http://127.0.0.1:${HEALTH_PORT}/health")
while IFS= read -r node; do
  [[ -n "$node" ]] || continue
  node_address="$(docker node inspect "$node" --format '{{.Status.Addr}}' 2>/dev/null || true)"
  if [[ -n "$node_address" ]]; then
    health_urls+=("http://${node_address}:${HEALTH_PORT}/health")
  fi
done < <(docker service ps "$SERVICE_NAME" --filter desired-state=running --format '{{.Node}}' | sort -u)

log "Checking application health endpoint on port $HEALTH_PORT"
health_ok=false
for attempt in {1..30}; do
  for url in "${health_urls[@]}"; do
    if body="$(curl --silent --show-error --fail --max-time 5 "$url" 2>/dev/null)" &&
      grep -Eq '"status"[[:space:]]*:[[:space:]]*"healthy"' <<<"$body"; then
      log "Health check passed via $url: $body"
      health_ok=true
      break 2
    fi
  done
  log "Health check attempt $attempt/30 failed; retrying in 5 seconds"
  sleep 5
done
[[ "$health_ok" == true ]] || fail "Application health endpoint did not return healthy"

log "Deployment complete: $SERVICE_NAME is running $IMAGE_REF with $EXPECTED_REPLICAS replicas"
