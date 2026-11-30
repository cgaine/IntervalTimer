# Deploying IntervalTimer on Dokploy

The app is one static `index.html`, served by nginx from the `Dockerfile` in this repo.
Dokploy builds the image on your VPS and its Traefik proxy handles the domain and HTTPS.

## One-time setup in the Dokploy UI

1. **Connect GitHub** (if you haven't already): *Settings → Git → GitHub → Create GitHub App*,
   then install the app on `cgaine/IntervalTimer`.
2. **Create the app**: *Projects → Create Project* (e.g. `IntervalTimer`) → *Create Service →
   Application*.
3. **Source** (General tab):
   - Provider: **GitHub**
   - Repository: `cgaine/IntervalTimer`, Branch: `main`
   - Build Path: `/`
   - Build Type: **Dockerfile**, Docker File: `Dockerfile`
   - Save.
4. **Domain** (Domains tab → Add Domain):
   - Host: e.g. `timer.example.com` (point an `A` record at the VPS IP first)
   - Path: `/`, Container Port: **80**
   - HTTPS: on, Certificate: **Let's Encrypt**
5. **Deploy**: click *Deploy* and watch the *Deployments* tab log.
6. **Auto-deploy**: with the GitHub provider, *Autodeploy* (General tab) redeploys on every push
   to `main`. Leave it on.

Health check endpoint: `GET /healthz` → `ok`.

## Test locally

```sh
docker build -t intervaltimer .
docker run --rm -p 8080:80 intervaltimer   # http://localhost:8080
```

## Retiring Azure

Once the Dokploy domain works and DNS points at the VPS:

1. Delete `.github/workflows/deploy.yml`, `provision-app-env.sh` and `prod.sh`.
2. Delete the Azure resource group (`az group delete -n IntervalTimer`) and the `prod`
   GitHub Environment (it holds the old `AZURE_STATIC_WEB_APPS_API_TOKEN`).

Until then both deploys run side by side on each push to `main`.
