#!/usr/bin/env bash
# Runs on the GitHub Actions runner after the image has been published.
# Sends a deployment script to the Swarm manager through AWS Systems Manager.
set -Eeuo pipefail
IFS=$'\n\t'

log() {
  printf '[deploy] %s\n' "$*"
}

fail() {
  printf '[deploy] ERROR: %s\n' "$*" >&2
  exit 1
}

IMAGE_REF="${IMAGE_REF:-}"
SERVICE_NAME="${SERVICE_NAME:-}"
HEALTH_PORT="${HEALTH_PORT:-3000}"
EXPECTED_REPLICAS="${EXPECTED_REPLICAS:-2}"
AWS_REGION="${AWS_REGION:-}"
MANAGER_INSTANCE_ID="${MANAGER_INSTANCE_ID:-}"
GHCR_USERNAME="${GHCR_USERNAME:-}"
GHCR_TOKEN_PARAMETER="${GHCR_TOKEN_PARAMETER:-}"
SSM_TIMEOUT_SECONDS="${SSM_TIMEOUT_SECONDS:-900}"

[[ -n "$IMAGE_REF" ]] || fail "IMAGE_REF is required"
[[ -n "$SERVICE_NAME" ]] || fail "SERVICE_NAME is required"
[[ -n "$AWS_REGION" ]] || fail "AWS_REGION is required"
[[ -n "$MANAGER_INSTANCE_ID" ]] || fail "MANAGER_INSTANCE_ID is required"

[[ "$IMAGE_REF" =~ ^[a-z0-9][a-z0-9._/-]*@sha256:[a-f0-9]{64}$ ]] ||
  fail "IMAGE_REF must be an immutable registry digest reference, not a mutable tag"
[[ "$SERVICE_NAME" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] ||
  fail "SERVICE_NAME contains unsupported characters"
if [[ ! "$HEALTH_PORT" =~ ^[1-9][0-9]*$ ]] || (( HEALTH_PORT > 65535 )); then
  fail "HEALTH_PORT must be a valid TCP port"
fi
[[ "$EXPECTED_REPLICAS" =~ ^[1-9][0-9]*$ ]] ||
  fail "EXPECTED_REPLICAS must be a positive integer"
[[ "$MANAGER_INSTANCE_ID" =~ ^i-[0-9a-f]{8,17}$ ]] ||
  fail "MANAGER_INSTANCE_ID must be an EC2 instance ID"
[[ "$SSM_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ ]] ||
  fail "SSM_TIMEOUT_SECONDS must be a positive integer"

command -v aws >/dev/null 2>&1 || fail "AWS CLI v2 is required on the runner"
command -v base64 >/dev/null 2>&1 || fail "base64 is required on the runner"
command -v jq >/dev/null 2>&1 || fail "jq is required on the runner"

log "Checking that $MANAGER_INSTANCE_ID is online in SSM"
ping_status="$(aws ssm describe-instance-information \
  --region "$AWS_REGION" \
  --filters "Key=InstanceIds,Values=$MANAGER_INSTANCE_ID" \
  --query 'InstanceInformationList[0].PingStatus' \
  --output text 2>/dev/null || true)"
if [[ "$ping_status" != "Online" ]]; then
  fail "Manager is not online in SSM (status: ${ping_status:-not found}). Check the instance profile, SSM agent, and outbound HTTPS access."
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
remote_script="$script_dir/remote-deploy.sh"
[[ -f "$remote_script" ]] || fail "Missing remote deployment helper: $remote_script"

payload_file="$(mktemp)"
trap 'rm -f "$payload_file"' EXIT
{
  printf 'export IMAGE_REF=%q\n' "$IMAGE_REF"
  printf 'export SERVICE_NAME=%q\n' "$SERVICE_NAME"
  printf 'export HEALTH_PORT=%q\n' "$HEALTH_PORT"
  printf 'export EXPECTED_REPLICAS=%q\n' "$EXPECTED_REPLICAS"
  printf 'export AWS_REGION=%q\n' "$AWS_REGION"
  printf 'export GHCR_USERNAME=%q\n' "$GHCR_USERNAME"
  printf 'export GHCR_TOKEN_PARAMETER=%q\n' "$GHCR_TOKEN_PARAMETER"
  cat "$remote_script"
} > "$payload_file"

payload="$(base64 < "$payload_file" | tr -d '\n')"
remote_command="printf '%s' '$payload' | base64 -d | bash"
parameters="$(jq -cn --arg command "$remote_command" '{commands: [$command]}')"

log "Sending deployment command for $SERVICE_NAME"
command_id="$(aws ssm send-command \
  --region "$AWS_REGION" \
  --instance-ids "$MANAGER_INSTANCE_ID" \
  --document-name "AWS-RunShellScript" \
  --comment "Deploy $SERVICE_NAME from GitHub Actions" \
  --timeout-seconds "$SSM_TIMEOUT_SECONDS" \
  --parameters "$parameters" \
  --query 'Command.CommandId' \
  --output text)"
[[ -n "$command_id" && "$command_id" != "None" ]] || fail "SSM did not return a command ID"
log "SSM command ID: $command_id"

deadline=$((SECONDS + SSM_TIMEOUT_SECONDS))
invocation=""
status="Pending"
while (( SECONDS < deadline )); do
  if invocation="$(aws ssm get-command-invocation \
    --region "$AWS_REGION" \
    --command-id "$command_id" \
    --instance-id "$MANAGER_INSTANCE_ID" \
    --output json 2>/dev/null)"; then
    status="$(jq -r '.Status // "Unknown"' <<<"$invocation")"
    case "$status" in
      Pending|InProgress|Delayed) ;;
      *) break ;;
    esac
  fi
  sleep 5
done

if [[ -n "$invocation" ]]; then
  jq -r '.StandardOutputContent // ""' <<<"$invocation"
  stderr_output="$(jq -r '.StandardErrorContent // ""' <<<"$invocation")"
  [[ -z "$stderr_output" ]] || printf '%s\n' "$stderr_output" >&2
  status="$(jq -r '.Status // "Unknown"' <<<"$invocation")"
fi

if [[ "$status" != "Success" ]]; then
  status_details=""
  if [[ -n "$invocation" ]]; then
    status_details="$(jq -r '.StatusDetails // ""' <<<"$invocation" 2>/dev/null || true)"
  fi
  fail "SSM command $command_id finished with status '$status'${status_details:+ ($status_details)}"
fi

log "Deployment command completed successfully"

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    printf '### Docker Swarm deployment\n\n'
    printf -- '- Image: %s\n' "$IMAGE_REF"
    printf -- '- Service: %s\n' "$SERVICE_NAME"
    printf -- '- Replicas: %s\n' "$EXPECTED_REPLICAS"
    printf -- '- Health endpoint: http://127.0.0.1:%s/health\n' "$HEALTH_PORT"
  } >> "$GITHUB_STEP_SUMMARY"
fi
