#!/usr/bin/env bash
# Script to validate endpoint

set -xeuo pipefail
IFS=$'\n\t'


# Source environment files if they exist
if [[ -f ~/.secrets ]]; then
    source ~/.secrets
fi
if [[ -f ~/.env ]]; then
    source ~/.env
fi

# Set curl options and headers
export CURL_OPTS="-skL"  # Added -L to follow redirects
export HEADERS="Content-Type: application/json"

# Use admin auth if available, otherwise you'll need to provide credentials
AUTH=${NEW_AUTH:-"admin:password"}

# Ensure NAI_UI_ENDPOINT is set
if [[ -z "${NAI_UI_ENDPOINT:-}" ]]; then
    echo "ERROR: NAI_UI_ENDPOINT is not set. Please check your .env file."
    exit 1
fi

# Test the users/me endpoint
echo "Testing users/me endpoint at: $NAI_UI_ENDPOINT/api/enterpriseai/v1/users/me"
USER_RESPONSE=$(curl $CURL_OPTS -w '\n\n%{http_code}' -X GET "$NAI_UI_ENDPOINT/api/enterpriseai/v1/users/me" -H "$HEADERS" -u "$AUTH")
echo -e "\nUser Info Response:"
echo "$USER_RESPONSE"

# Payload for validation
PAYLOAD=$(cat <<EOF
{"endpoint_type":"llm","api_endpoint":"https://10-55-91-16.sslip.nutanixdemo.com/enterpriseai/v1/chat/completions","api_key":"93dab1d3-a2a1-40bf-9fde-8eafde974baa","model":"llama-endpointrjh"}
EOF
)

# Perform the POST request and capture return code
echo -e "\n\nValidating endpoint..."
TEMP_FILE=$(mktemp)
curl $CURL_OPTS -w "\n%{http_code}" -X POST "https://10-55-91-16.sslip.nutanixdemo.com/nai/apps/rag/api/validate_endpoint" \
    -H "$HEADERS" \
    -u "$AUTH" \
    -d "$PAYLOAD" > "$TEMP_FILE"

# PAYLOAD=$(cat <<EOF
# {"chat_thread_id":"thread-1","is_chat_only_mode":true,"llm_endpoint":"https://nai.tmelab.net/enterpriseai/v1/chat/completions","llm_model":"ministral3b","llm_api_key":"ff3838-b119-4155-b3ef-c06af1f750a4","embedding_endpoint":null,"embedding_model_name":null,"embedding_api_key":null,"reranking_endpoint":null,"reranking_model":null,"reranking_api_key":null,"guard_endpoint":null,"guard_model":null,"guard_api_key":null,"guard_catalog_name":null,"parse_endpoint":null,"parse_model_name":null,"parse_api_key":null}
# EOF
# )

# # Perform the POST request and capture return code
# echo -e "\n\nValidating endpoint..."
# TEMP_FILE=$(mktemp)
# curl $CURL_OPTS -w "\n%{http_code}" -X POST "https://nai.tmelab.net/nai/apps/rag/api/credential_session/validate" \
#     -H "$HEADERS" \
#     -u "$AUTH" \
#     -d "$PAYLOAD" > "$TEMP_FILE"

# Extract HTTP code from the last line
HTTP_CODE=$(tail -n 1 "$TEMP_FILE")
JSON_RESPONSE=$(head -n 1 "$TEMP_FILE")

echo -e "\nHTTP Response Code: $HTTP_CODE"
echo -e "\nResponse Body:"
echo "$JSON_RESPONSE"

# Clean up
rm "$TEMP_FILE"

echo -e "\nDone."