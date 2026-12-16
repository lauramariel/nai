#!/usr/bin/env bash
# Script to test the users/me endpoint

set -euo pipefail
IFS=$'\n\t'

# Source environment files if they exist
if [[ -f ~/.secrets ]]; then
    source ~/.secrets
fi
if [[ -f ~/.env ]]; then
    source ~/.env
fi

# Set curl options and headers
export CURL_OPTS="-skL"  # -s = silent, -k = insecure (skip SSL verification), -L = follow redirects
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
RESPONSE=$(curl $CURL_OPTS -w '\n\n%{http_code}' -X GET "$NAI_UI_ENDPOINT/api/enterpriseai/v1/users/me" -H "$HEADERS" -u "$AUTH")
echo -e "\nResponse:"
echo "$RESPONSE"

echo -e "\nDone."