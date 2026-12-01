#!/usr/bin/env bash
# =============================================================================
# demo-check.sh: pre-flight for the 15-minute troubleshooting demo.
#
# Runs the three NRQL queries the demo types live, through the NerdGraph API,
# and prints the results, so you know Riverside stands out before you share
# your screen. Run it on your workstation about 10 minutes after:
#
#   ./scripts/demo.sh gateway-lag RV
#   export NEW_RELIC_API_KEY='NRAK-...'      # user key
#   export NEW_RELIC_ACCOUNT_ID=1234567      # your account ID
#   ./scripts/demo-check.sh
#
# Optional: NEW_RELIC_REGION=EU for EU accounts.
# =============================================================================
set -euo pipefail

: "${NEW_RELIC_API_KEY:?Set NEW_RELIC_API_KEY to your user key (NRAK-...)}"
: "${NEW_RELIC_ACCOUNT_ID:?Set NEW_RELIC_ACCOUNT_ID to your account ID}"
ENDPOINT="https://api.newrelic.com/graphql"
[ "${NEW_RELIC_REGION:-US}" = "EU" ] && ENDPOINT="https://api.eu.newrelic.com/graphql"

# run_nrql "title" "NRQL": sends one query and prints the result rows.
run_nrql() {
  local title="$1" nrql="$2" body
  body=$(jq -cn --arg q "$nrql" --argjson a "$NEW_RELIC_ACCOUNT_ID" \
    '{query: "query($a: Int!, $q: Nrql!) { actor { account(id: $a) { nrql(query: $q) { results } } } }",
      variables: {a: $a, q: $q}}')
  echo
  echo "== ${title}"
  echo "   ${nrql}"
  curl -fsS "$ENDPOINT" -H "Content-Type: application/json" -H "API-Key: ${NEW_RELIC_API_KEY}" -d "$body" \
    | jq -c '.errors // .data.actor.account.nrql.results[]'
}

# Q1, isolate: Riverside (RV) should be several seconds, the others under 1 s.
run_nrql "Q1 isolate: p95 command response time by district" \
  "SELECT percentile(duration, 95) FROM Transaction WHERE appName = 'lighting-api' AND name LIKE '%send_command%' FACET district SINCE 30 minutes ago"

# Q2, blast radius: should be non-zero while the fault is on.
run_nrql "Q2 blast radius: Riverside lights and slow commands" \
  "SELECT uniqueCount(deviceId) AS 'Lights affected', count(*) AS 'Slow commands' FROM Transaction WHERE appName = 'lighting-api' AND district = 'RV' AND duration > 2 SINCE 30 minutes ago"

# Q3, confirm on the business event. COMPARE WITH needs a day of history.
run_nrql "Q3 confirm: acknowledgement time by district" \
  "SELECT average(ackMs), max(ackMs) FROM LightCommand FACET district SINCE 30 minutes ago"

# Span attribute check: district should now be on the spans too.
run_nrql "Span check: spans carrying district" \
  "SELECT count(*) FROM Span WHERE district IS NOT NULL FACET appName SINCE 30 minutes ago"

echo
echo "Ready if: Q1 shows RV well above the other districts, Q2 is non-zero, and the span check lists lighting-api and lighting-device-gateway."
