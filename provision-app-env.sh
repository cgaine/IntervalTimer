#!/usr/bin/env bash
#
# Provision one environment of a static site in Azure, and the matching GitHub Environment.
#
# Generic: nothing in here is specific to one app. Everything app-specific lives in a config file
# that this script sources. See prod.sh for a complete example.
#
# Asks for the subscription (default: the az CLI's current one) and uses it for every command,
# without changing the CLI's default.
#
# Creates (or brings up to date — every step is safe to re-run):
#   - a resource group, whose name it asks for (default <app>). An app's environments can
#     share one group: the group is tagged with the app only, each resource with its
#     environment, and an existing group is left as it is.
#   - a Free Static Web App, web-<app>-<env>, with no repository link (a workflow uploads with
#     a deploy token)
#   - a GitHub Environment limited to one branch, with the deploy secret
#     AZURE_STATIC_WEB_APPS_API_TOKEN (name overridable in the config: GH_SECRET_SWA_TOKEN)
#
# Usage:
#   ./provision-app-env.sh <config-file> [--yes] [--skip-github]
#
#   --yes          don't ask anything: needs SUBSCRIPTION and RESOURCE_GROUP set in the
#                  config or the environment
#   --skip-github  Azure only; leave the GitHub Environment alone
#
# Needs: az (signed in: `az login`), gh (`gh auth login`, with admin on the repo). The Azure
# account needs Contributor on the resource group.

set -euo pipefail

# ── Arguments ──────────────────────────────────────────────────────────────

usage() { sed -n '/^# Usage:/,/^# Needs:/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit "${1:-0}"; }

CONFIG=''
ASSUME_YES=false
SKIP_GITHUB=false
for arg in "$@"; do
  case "$arg" in
    --yes|-y) ASSUME_YES=true ;;
    --skip-github) SKIP_GITHUB=true ;;
    -h|--help) usage 0 ;;
    -*) echo "Unknown option: $arg" >&2; usage 1 ;;
    *) [[ -z "$CONFIG" ]] || usage 1; CONFIG=$arg ;;
  esac
done
[[ -n "$CONFIG" ]] || usage 1
[[ -f "$CONFIG" ]] || { echo "Config file not found: $CONFIG" >&2; exit 1; }

log()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# ── Config ─────────────────────────────────────────────────────────────────

# shellcheck source=/dev/null
source "$CONFIG"

: "${APP_NAME:?APP_NAME must be set in $CONFIG}"
: "${ENV_NAME:?ENV_NAME must be set in $CONFIG}"

LOCATION=${LOCATION:-westus2}
SWA_LOCATION=${SWA_LOCATION:-$LOCATION}
# RESOURCE_GROUP is asked for below unless the config or the environment sets it.
SWA_NAME=${SWA_NAME:-"web-${APP_NAME}-${ENV_NAME}"}

GITHUB_ENV_NAME=${GITHUB_ENV_NAME:-$ENV_NAME}
GITHUB_BRANCH=${GITHUB_BRANCH:-$ENV_NAME}
GH_SECRET_SWA_TOKEN=${GH_SECRET_SWA_TOKEN:-AZURE_STATIC_WEB_APPS_API_TOKEN}

# Static Web Apps only exists in a handful of regions.
case "$SWA_LOCATION" in
  westus2|centralus|eastus2|westeurope|eastasia) ;;
  *) die "SWA_LOCATION '$SWA_LOCATION' has no Static Web Apps. Use westus2, centralus, eastus2, westeurope or eastasia." ;;
esac

# ── Prerequisites ──────────────────────────────────────────────────────────

command -v az >/dev/null || die "'az' is not installed."
if ! $SKIP_GITHUB; then
  command -v gh >/dev/null || die "'gh' is not installed (or pass --skip-github)."
  : "${GITHUB_REPO:?GITHUB_REPO (owner/name) must be set in $CONFIG, or pass --skip-github}"
  gh auth status >/dev/null 2>&1 || die "gh is not signed in: run 'gh auth login'."
fi

# ── Subscription ───────────────────────────────────────────────────────────

az account show --output none 2>/dev/null || die "az is not signed in: run 'az login'."

if [[ -z "${SUBSCRIPTION:-}" ]]; then
  $ASSUME_YES && die "--yes needs SUBSCRIPTION (name or id) set, in $CONFIG or the environment."
  mapfile -t subs < <(az account list --query "[?state=='Enabled'].[id, name, isDefault]" --output tsv)
  (( ${#subs[@]} > 0 )) || die "Your account has no enabled subscriptions."
  default_choice=1
  echo 'Subscriptions:'
  for i in "${!subs[@]}"; do
    IFS=$'\t' read -r sub_id sub_name sub_default <<<"${subs[$i]}"
    marker=''
    if [[ "${sub_default,,}" == "true" ]]; then marker='  <- current'; default_choice=$((i + 1)); fi
    printf '  %d) %s (%s)%s\n' $((i + 1)) "$sub_name" "$sub_id" "$marker"
  done
  read -rp "Subscription [$default_choice]: " choice
  choice=${choice:-$default_choice}
  [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#subs[@]} )) \
    || die "'$choice' is not one of the numbers listed."
  SUBSCRIPTION=$(cut -f1 <<<"${subs[$((choice - 1))]}")
fi

IFS=$'\t' read -r SUBSCRIPTION_ID SUBSCRIPTION_NAME < <(
  az account show --subscription "$SUBSCRIPTION" --query '[[id, name]]' --output tsv 2>/dev/null) \
  || die "Subscription '$SUBSCRIPTION' not found, or you can't access it."

# From here on every az command targets the chosen subscription. Passing it per command, rather
# than `az account set`, leaves the CLI's default (and every other terminal) unchanged.
az() { command az "$@" --subscription "$SUBSCRIPTION_ID"; }

# ── Resource group name ────────────────────────────────────────────────────

if [[ -z "${RESOURCE_GROUP:-}" ]]; then
  $ASSUME_YES && die "--yes needs RESOURCE_GROUP set, in $CONFIG or the environment."
  default_rg=$APP_NAME
  read -rp "Resource group name [$default_rg]: " RESOURCE_GROUP
  RESOURCE_GROUP=${RESOURCE_GROUP:-$default_rg}
fi
[[ "$RESOURCE_GROUP" =~ ^[-_.()a-zA-Z0-9]{1,90}$ && "$RESOURCE_GROUP" != *. ]] \
  || die "'$RESOURCE_GROUP' is not a valid resource group name."
if [[ "$(az group exists --name "$RESOURCE_GROUP" | tr '[:upper:]' '[:lower:]')" == "true" ]]; then
  rg_state='exists'
else
  rg_state='new'
fi

# ── Confirm ────────────────────────────────────────────────────────────────

cat <<EOF

Subscription     $SUBSCRIPTION_NAME ($SUBSCRIPTION_ID)
Resource group   $RESOURCE_GROUP ($LOCATION, $rg_state)
Static Web App   $SWA_NAME  [Free, $SWA_LOCATION]
EOF
if $SKIP_GITHUB; then
  echo "GitHub           skipped"
else
  echo "GitHub           $GITHUB_REPO, environment '$GITHUB_ENV_NAME' (branch '$GITHUB_BRANCH' only)"
fi
echo

if ! $ASSUME_YES; then
  read -rp 'Proceed? [y/N] ' answer
  [[ "$answer" =~ ^[Yy]$ ]] || { echo 'Aborted.'; exit 1; }
fi

# Every resource is tagged with its environment. The group is not: it may hold several.
TAGS=("app=$APP_NAME" "environment=$ENV_NAME")

# ── Resource group ─────────────────────────────────────────────────────────

log "Resource group $RESOURCE_GROUP"
if [[ "$rg_state" == "new" ]]; then
  az group create --name "$RESOURCE_GROUP" --location "$LOCATION" --tags "app=$APP_NAME" --output none
else
  # Shared with the app's other environments: leave its location and tags alone.
  info "exists, leaving it as it is"
fi

# ── Static Web App ─────────────────────────────────────────────────────────

log "Static Web App $SWA_NAME"
if ! az staticwebapp show --resource-group "$RESOURCE_GROUP" --name "$SWA_NAME" --output none 2>/dev/null; then
  az staticwebapp create --resource-group "$RESOURCE_GROUP" --name "$SWA_NAME" \
    --location "$SWA_LOCATION" --sku Free --tags "${TAGS[@]}" --output none
else
  info "exists"
fi
SWA_HOST=$(az staticwebapp show --resource-group "$RESOURCE_GROUP" --name "$SWA_NAME" --query defaultHostname --output tsv)
SWA_URL="https://$SWA_HOST"

# ── GitHub ─────────────────────────────────────────────────────────────────

if ! $SKIP_GITHUB; then
  log "GitHub environment '$GITHUB_ENV_NAME' on $GITHUB_REPO"

  # Only GITHUB_BRANCH may deploy to it, so a workflow_dispatch on a feature branch can't.
  gh api --method PUT "repos/$GITHUB_REPO/environments/$GITHUB_ENV_NAME" --input - --silent <<'JSON'
{"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
JSON
  policies=$(gh api "repos/$GITHUB_REPO/environments/$GITHUB_ENV_NAME/deployment-branch-policies" \
    --jq '.branch_policies[].name')
  if ! grep -qxF "$GITHUB_BRANCH" <<<"$policies"; then
    gh api --method POST "repos/$GITHUB_REPO/environments/$GITHUB_ENV_NAME/deployment-branch-policies" \
      -f name="$GITHUB_BRANCH" -f type=branch --silent
  fi
  info "deploys allowed from branch '$GITHUB_BRANCH'"

  az staticwebapp secrets list --resource-group "$RESOURCE_GROUP" --name "$SWA_NAME" \
    --query properties.apiKey --output tsv \
    | gh secret set "$GH_SECRET_SWA_TOKEN" --env "$GITHUB_ENV_NAME" --repo "$GITHUB_REPO"
fi

# ── Done ───────────────────────────────────────────────────────────────────

cat <<EOF

Done.
  Site     $SWA_URL
EOF
$SKIP_GITHUB || echo "  GitHub   https://github.com/$GITHUB_REPO/settings/environments"
