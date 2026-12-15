#!/usr/bin/env bash
# Script to properly test the users/me endpoint like the UI does

set -euo pipefail
IFS=$'\n\t'

# Source environment files if they exist
if [[ -f ~/.secrets ]]; then
    source ~/.secrets
fi
if [[ -f ~/.env ]]; then
    source ~/.env
fi

# Set curl options
export CURL_OPTS="-skL"  # -s = silent, -k = insecure (skip SSL verification), -L = follow redirects

# Use admin auth if available, otherwise you'll need to provide credentials
AUTH=${NEW_AUTH:-"admin:password"}

# Ensure NAI_UI_ENDPOINT is set
if [[ -z "${NAI_UI_ENDPOINT:-}" ]]; then
    echo "ERROR: NAI_UI_ENDPOINT is not set. Please check your .env file."
    exit 1
fi

# Test different possible users/me endpoints with proper headers
echo "Testing users/me endpoint with proper headers..."

# Try the most likely endpoint paths
endpoints=(
    "/api/enterpriseai/v1/users/me"
    "/enterpriseai/v1/users/me"
    "/nai/api/users/me"
    "/api/users/me"
)

for endpoint in "${endpoints[@]}"; do
    echo "Testing: $NAI_UI_ENDPOINT$endpoint"
    
    # Make request with headers similar to what the UI sends
    RESPONSE=$(curl $CURL_OPTS -w "\nHTTP_CODE:%{http_code}\n" \
        -X GET "$NAI_UI_ENDPOINT$endpoint" \
        -H "Accept: */*" \
        -H "Content-Type: application/json" \
        -H "Origin: $NAI_UI_ENDPOINT" \
        -H "Referer: $NAI_UI_ENDPOINT/nai/apps/rag?mode=chat-only" \
        -H "User-Agent: Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36" \
        -u "$AUTH" 2>&1)
    
    HTTP_CODE=$(echo "$RESPONSE" | grep "HTTP_CODE:" | cut -d: -f2 || echo "unknown")
    RESPONSE_BODY=$(echo "$RESPONSE" | grep -v "HTTP_CODE:" || echo "$RESPONSE")
    
    echo "  HTTP Code: $HTTP_CODE"
    if [[ "$HTTP_CODE" == "200" ]]; then
        echo "  SUCCESS! Response: $RESPONSE_BODY"
    else
        echo "  Response: $RESPONSE_BODY"
    fi
    echo ""
done

echo "Done."