# IntervalTimer prod environment, for provision-app-env.sh:
#
#   ./provision-app-env.sh prod.sh
#
# Sourced as bash. Copy this file to start a new environment; only the first block is
# required. Re-running the script is safe.

# ── Required ───────────────────────────────────────────────────────────────
APP_NAME=IntervalTimer
ENV_NAME=prod

# ── Optional (defaults shown in comments) ──────────────────────────────────
LOCATION=westus2                 # resource group; Static Web Apps only in a few regions
# SWA_LOCATION=westus2           # westus2, centralus, eastus2, westeurope or eastasia
# RESOURCE_GROUP=IntervalTimer   # asked for if not set
# SWA_NAME=web-IntervalTimer-prod

GITHUB_REPO=cgaine/IntervalTimer
GITHUB_ENV_NAME=prod
GITHUB_BRANCH=main               # the only branch allowed to deploy to the environment
