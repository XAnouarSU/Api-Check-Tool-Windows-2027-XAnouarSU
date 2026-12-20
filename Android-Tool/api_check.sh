#!/usr/bin/env bash
# API Check - cautious API endpoint diagnostics
# Checks only explicitly configured endpoints; never brute-forces auth formats.

set -uo pipefail

VERSION="2.0"
RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[1;33m'
CYAN=$'\033[0;36m'; MAGENTA=$'\033[0;35m'; DIM=$'\033[2m'; BOLD=$'\033[1m'; RESET=$'\033[0m'

BASE_URL=""
KEY_ENV=""
AUTH_HEADER="Authorization"
AUTH_PREFIX="Bearer"
TIMEOUT=20
CONNECT_TIMEOUT=6
ALLOW_HTTP=0
JSON_OUTPUT=0
ENDPOINTS=()
DEFAULT_ENDPOINTS=("/v1/models" "/models" "/health" "/")

print_banner() {
  printf '%s\n' "$CYAN$BOLD"
  cat <<'EOF'
 █████╗ ██████╗ ██╗     ██████╗██╗  ██╗███████╗ ██████╗██╗  ██╗
██╔══██╗██╔══██╗██║    ██╔════╝██║  ██║██╔════╝██╔════╝██║ ██╔╝
███████║██████╔╝██║    ██║     ███████║█████╗  ██║     █████╔╝ 
██╔══██║██╔═══╝ ██║    ██║     ██╔══██║██╔══╝  ██║     ██╔═██╗ 
██║  ██║██║     ██║    ╚██████╗██║  ██║███████╗╚██████╗██║  ██╗
╚═╝  ╚═╝╚═╝     ╚═╝     ╚═════╝ ╚═╝  ╚═╝╚══════╝ ╚═════╝ ╚═╝  ╚═╝
EOF
  printf '%s%s%s\n' "$RESET$MAGENTA$BOLD" '                    XANOUARSU TOOL' "$RESET"
  printf '%s%s%s\n' "$DIM" '                    © XANOUARSU TOOL - All rights reserved' "$RESET"
  printf '%s%s%s\n\n' "$DIM" '                    Copyright XANOUARSU TOOL' "$RESET"
}

usage() {
  cat <<'EOF'
API Check - API endpoint diagnostics

Usage:
  api_check.sh [options]

Options:
  -u, --url URL              API base URL (otherwise prompted)
  -e, --endpoint PATH        GET endpoint to check; repeatable.
                             Defaults: /v1/models, /models, /health, /
      --header NAME          Authentication header (default: Authorization)
      --prefix VALUE         Auth prefix (default: Bearer; use --prefix '' for raw key)
      --key-env NAME         Read the API key from this environment variable
      --timeout SECONDS      Request timeout (default: 20)
      --allow-http           Permit plain HTTP (HTTPS is required by default)
      --json                 Emit one JSON object per endpoint (JSON Lines)
  -h, --help                 Show this help

Examples:
  ./api_check.sh --url https://api.example.com --key-env MY_API_KEY
  ./api_check.sh -u https://api.example.com -e /v1/models -e /v1/health
  ./api_check.sh -u https://api.example.com --header x-api-key --prefix ''

This tool sends GET requests only. A 2xx result confirms access to that
specific endpoint, not the validity or permissions of a key across the API.
EOF
}

fail() { printf '%sError: %s%s\n' "$RED" "$*" "$RESET" >&2; exit 2; }

while (($#)); do
  case "$1" in
    -u|--url) (($# >= 2)) || fail "--url requires a value"; BASE_URL=$2; shift 2 ;;
    -e|--endpoint) (($# >= 2)) || fail "--endpoint requires a value"; ENDPOINTS+=("$2"); shift 2 ;;
    --header) (($# >= 2)) || fail "--header requires a value"; AUTH_HEADER=$2; shift 2 ;;
    --prefix) (($# >= 2)) || fail "--prefix requires a value"; AUTH_PREFIX=$2; shift 2 ;;
    --key-env) (($# >= 2)) || fail "--key-env requires a value"; KEY_ENV=$2; shift 2 ;;
    --timeout) (($# >= 2)) || fail "--timeout requires a value"; TIMEOUT=$2; shift 2 ;;
    --allow-http) ALLOW_HTTP=1; shift ;;
    --json) JSON_OUTPUT=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "Unknown option: $1 (use --help)" ;;
  esac
done

command -v curl >/dev/null 2>&1 || fail "curl is required."
[[ "$TIMEOUT" =~ ^[1-9][0-9]*$ ]] || fail "--timeout must be a positive integer."
[[ "$AUTH_HEADER" =~ ^[A-Za-z0-9-]+$ ]] || fail "Invalid header name."

if ((JSON_OUTPUT == 0)); then print_banner; fi

if [[ -z "$BASE_URL" ]]; then
  read -r -p "API base URL: " BASE_URL
fi
[[ -n "$BASE_URL" ]] || fail "Base URL cannot be empty."
BASE_URL=${BASE_URL%/}
[[ "$BASE_URL" =~ ^https?://[^/[:space:]]+(/[^[:space:]]*)?$ ]] || fail "Enter a valid http(s) URL without query or fragment."
[[ "$BASE_URL" != *\?* && "$BASE_URL" != *\#* && "$BASE_URL" != *@* ]] || fail "URL must not contain query, fragment, or user credentials."
if [[ "$BASE_URL" == http://* && "$ALLOW_HTTP" -ne 1 ]]; then
  fail "HTTPS is required to protect your API key. Use --allow-http only on a trusted network."
fi

if [[ -n "$KEY_ENV" ]]; then
  # Indirect expansion without printing the secret.
  API_KEY=${!KEY_ENV-}
  [[ -n "$API_KEY" ]] || fail "Environment variable '$KEY_ENV' is unset or empty."
else
  read -r -s -p "API key (input hidden): " API_KEY
  printf '\n'
fi
[[ -n "$API_KEY" ]] || fail "API key cannot be empty."

((${#ENDPOINTS[@]})) || ENDPOINTS=("${DEFAULT_ENDPOINTS[@]}")
for ep in "${ENDPOINTS[@]}"; do
  [[ "$ep" == /* && "$ep" != *"?"* && "$ep" != *"#"* && "$ep" != *$'\n'* ]] || fail "Endpoint must be a relative path beginning with / and contain no query or fragment: $ep"
done

umask 077
TMP_DIR=$(mktemp -d) || fail "Could not create a private temporary directory."
cleanup() { rm -rf -- "$TMP_DIR"; unset API_KEY; }
trap cleanup EXIT INT TERM

# Keep credentials out of curl's command-line arguments and out of logs.
AUTH_VALUE="$API_KEY"
[[ -n "$AUTH_PREFIX" ]] && AUTH_VALUE="$AUTH_PREFIX $API_KEY"
printf '%s: %s\n' "$AUTH_HEADER" "$AUTH_VALUE" > "$TMP_DIR/request.headers"
unset AUTH_VALUE

mask_secret() {
  local value="$1"
  if [[ -n "$API_KEY" ]]; then value=${value//"$API_KEY"/[REDACTED]}; fi
  printf '%s' "$value"
}

header_value() {
  local name="$1" file="$2"
  awk -v wanted="$name" 'BEGIN{IGNORECASE=1} index($0, ":") { key=substr($0,1,index($0,":")-1); if (tolower(key)==tolower(wanted)) { sub(/^[^:]*:[[:space:]]*/, ""); gsub(/\r/, ""); value=$0 } } END{print value}' "$file"
}

json_summary() {
  local body="$1"
  if command -v jq >/dev/null 2>&1 && jq -e . "$body" >/dev/null 2>&1; then
    local err models model_count model
    err=$(jq -r '(.error.message // .message // .detail // empty) | tostring' "$body" 2>/dev/null | head -c 300)
    models=$(jq -r 'if (.data|type)=="array" then [.data[]? | .id? // empty] elif (.models|type)=="array" then [.models[]? | if type=="string" then . else (.id? // .name? // empty) end] else [] end | .[]' "$body" 2>/dev/null)
    if [[ -n "$models" ]]; then
      model_count=$(printf '%s\n' "$models" | wc -l | tr -d ' ')
      printf '    Models available (%s):\n' "$model_count"
      while IFS= read -r model; do printf '      - %s\n' "$(mask_secret "$model")"; done <<< "$models"
    fi
    if [[ -n "$err" ]]; then printf '    API message: %s\n' "$(mask_secret "$err")"; fi
    [[ -n "$models" || -n "$err" ]] || printf '    JSON response: valid; body details omitted.\n'
  elif command -v python3 >/dev/null 2>&1 && python3 - "$body" <<'PY' >/dev/null 2>&1
import json,sys
with open(sys.argv[1], encoding="utf-8") as f: json.load(f)
PY
  then
    local details
    details=$(python3 - "$body" <<'PY'
import json,sys
with open(sys.argv[1], encoding="utf-8") as f: obj=json.load(f)
items=obj.get("data")
if not isinstance(items,list): items=obj.get("models",[])
models=[]
for item in items if isinstance(items,list) else []:
    value=item if isinstance(item,str) else (item.get("id") or item.get("name")) if isinstance(item,dict) else None
    if isinstance(value,str) and value:
        models.append(value.replace("\r"," ").replace("\n"," "))
if models:
    print(f"    Models available ({len(models)}):")
    for model in models: print(f"      - {model}")
err=obj.get("error")
if isinstance(err,dict): err=err.get("message")
err=err or obj.get("message") or obj.get("detail")
if err: print(f"    API message: {str(err)[:300]}")
if not models and not err: print("    JSON response: valid; no model list detected.")
PY
    )
    printf '%s\n' "$(mask_secret "$details")"
  else
    local sample
    sample=$(head -c 240 "$body" | tr '\n\r\t' '   ')
    sample=$(mask_secret "$sample")
    [[ -n "$sample" ]] && printf '    Response preview: %s\n' "$sample"
  fi
}

if ((JSON_OUTPUT == 0)); then
  printf '%sAPI Check %s%s\n' "$BOLD" "$VERSION" "$RESET"
  printf 'Target: %s\nAuth: %s%s\n\n' "$BASE_URL" "$AUTH_HEADER" "${AUTH_PREFIX:+ ($AUTH_PREFIX) }"
fi

RESULTS=()
ANY_OK=0
for i in "${!ENDPOINTS[@]}"; do
  ep=${ENDPOINTS[$i]}
  url="${BASE_URL}${ep}"
  body="$TMP_DIR/body_$i"
  headers="$TMP_DIR/headers_$i"
  metrics=$(curl --silent --show-error --connect-timeout "$CONNECT_TIMEOUT" \
    --max-time "$TIMEOUT" --max-redirs 0 --request GET \
    --header "@$TMP_DIR/request.headers" --output "$body" --dump-header "$headers" \
    --write-out '%{http_code}|%{time_total}|%{content_type}' "$url" 2>/dev/null) || true

  IFS='|' read -r code elapsed content_type <<< "$metrics"
  code=${code:-000}; elapsed=${elapsed:-0}; content_type=${content_type:-unknown}
  request_id=$(header_value 'x-request-id' "$headers" 2>/dev/null || true)
  [[ -n "$request_id" ]] || request_id=$(header_value 'request-id' "$headers" 2>/dev/null || true)
  limit=$(header_value 'x-ratelimit-limit' "$headers" 2>/dev/null || true)
  remaining=$(header_value 'x-ratelimit-remaining' "$headers" 2>/dev/null || true)
  retry_after=$(header_value 'retry-after' "$headers" 2>/dev/null || true)
  status_text=""

  case "$code" in
    2??) status_text="success"; ANY_OK=1 ;;
    3??) status_text="redirect (not followed; credentials are not forwarded)" ;;
    401) status_text="unauthenticated (credentials rejected or required differently)" ;;
    403) status_text="forbidden (key may be recognized but lacks access)" ;;
    404) status_text="not found (this endpoint may not exist)" ;;
    405) status_text="method not allowed (GET is unsupported here)" ;;
    429) status_text="rate limited" ;;
    5??) status_text="server error" ;;
    000) status_text="connection/TLS/DNS failure or timeout" ;;
    *) status_text="HTTP response" ;;
  esac

  if ((JSON_OUTPUT)); then
    # JSON output is assembled with jq when available; otherwise safe basic escaping via Python.
    if command -v jq >/dev/null 2>&1; then
      jq -cn --arg endpoint "$ep" --arg url "$url" --arg code "$code" --arg meaning "$status_text" \
        --arg elapsed "$elapsed" --arg content_type "$content_type" --arg request_id "$request_id" \
        --arg limit "$limit" --arg remaining "$remaining" --arg retry_after "$retry_after" \
        '{endpoint:$endpoint,url:$url,http_status:$code,meaning:$meaning,seconds:$elapsed,content_type:$content_type,request_id:$request_id,rate_limit:$limit,rate_remaining:$remaining,retry_after:$retry_after}'
    elif command -v python3 >/dev/null 2>&1; then
      python3 - "$ep" "$url" "$code" "$status_text" "$elapsed" "$content_type" "$request_id" "$limit" "$remaining" "$retry_after" <<'PY'
import json,sys
keys=('endpoint','url','http_status','meaning','seconds','content_type','request_id','rate_limit','rate_remaining','retry_after')
print(json.dumps(dict(zip(keys,sys.argv[1:])),ensure_ascii=False))
PY
    else
      printf 'HTTP %s %s | %s (%ss)\n' "$code" "$ep" "$status_text" "$elapsed"
    fi
  else
    printf '%s[%s]%s %s  HTTP %s — %s\n' "$CYAN" "$((i+1))" "$RESET" "$ep" "$code" "$status_text"
    printf '    Time: %ss | Content-Type: %s\n' "$elapsed" "$content_type"
    [[ -n "$request_id" ]] && printf '    Request ID: %s\n' "$(mask_secret "$request_id")"
    [[ -n "$limit" || -n "$remaining" ]] && printf '    Rate limit: %s | remaining: %s\n' "${limit:-unknown}" "${remaining:-unknown}"
    [[ -n "$retry_after" ]] && printf '    Retry-After: %s\n' "$retry_after"
    if [[ "$code" == 2?? || "$code" == 4?? || "$code" == 5?? ]]; then json_summary "$body"; fi
    printf '\n'
  fi
  RESULTS+=("$code")
done

if ((JSON_OUTPUT == 0)); then
  printf '%sSummary:%s ' "$BOLD" "$RESET"
  if ((ANY_OK)); then
    printf '%sAt least one endpoint accepted this request. Access is confirmed only for the endpoint(s) returning 2xx.%s\n' "$GREEN" "$RESET"
  else
    printf '%sNo tested endpoint returned 2xx; this alone does not prove the key is invalid.%s\n' "$YELLOW" "$RESET"
  fi
  printf 'Tested HTTP status codes: %s\n' "${RESULTS[*]}"
  printf '%sSecurity: key is not printed or written to the log; redirects are not followed.%s\n' "$DIM" "$RESET"
fi

((ANY_OK)) && exit 0
exit 1
