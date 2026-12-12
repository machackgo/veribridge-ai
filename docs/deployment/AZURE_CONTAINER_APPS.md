# Azure Container Apps: deployment and rollback runbook

The VeriBridge API (`apps/api`) runs on **Microsoft Azure Container Apps** at
<https://api.veribridgeai.com> since 2026-12-11. The web app stays on Vercel, and the database,
auth and storage stay on Supabase. This runbook covers how production is built, deployed, checked,
rolled back and kept inside the free budget.

## 1. Production at a glance

| Item | Value |
|---|---|
| Public API | `https://api.veribridgeai.com` (health: `/api/v1/health`, database: `/api/v1/health/dependencies`) |
| Azure resources | Resource group `veribridge-rg` in **Canada Central**: environment `veribridge-env2` (workload-profiles mode, serverless **Consumption** profile only), container app `veribridge-api`, one managed certificate |
| Compute | 1 vCPU, 2 GiB per replica; **min 0 / max 1 replica**; HTTP scale rule (50 concurrent requests); scale-in cooldown 300 s |
| Image | `ghcr.io/machackgo/veribridge-api:amd64-<commit sha>` (public GHCR package), built by GitHub Actions |
| Ingress | External HTTPS only (`allowInsecure: false`), target port 8000; Azure's ingress timeout is 240 s |
| Domain and TLS | GoDaddy DNS: `CNAME api → <app>.canadacentral.azurecontainerapps.io` and `TXT asuid.api → <domain verification id>`; free Azure **managed certificate** (DigiCert), SNI binding, renewed by Azure |
| Secrets | All API settings are Container Apps **secrets** referenced by environment variables; none are in the repository or the image |
| Logs | No Log Analytics workspace (avoids ingestion charges). Use `az containerapp logs show` for live console logs |
| Web app | Vercel production, `NEXT_PUBLIC_API_URL=https://api.veribridgeai.com`, `NEXT_PUBLIC_SERVICE_STATUS` unset |
| Extension | Chrome Web Store v1.0.2 accepts any `https://*.veribridgeai.com` API host, so no extension release was needed |

### Why this shape

- **Container Apps, not App Service or a VM:** pay-per-use with a monthly free grant
  (180,000 vCPU-seconds, 360,000 GiB-seconds and 2 million requests), and scale to zero.
- **Workload-profiles environment:** newer Azure CLI versions create *Express* environments by
  default, and Express environments do not support custom domains. The production environment
  was created with `--environment-mode WorkloadProfiles` and uses only the serverless Consumption
  profile (no dedicated, always-on profile).
- **Custom domain on `*.veribridgeai.com`:** the published extension only uploads recordings to
  allow-listed API hosts, so the API must live under the product domain.
- **Cold start:** scale to zero means the first request after about five idle minutes waits about
  11 seconds (measured 11.3 s) while the container starts and loads the embedding model. Warm
  requests take about 0.2–0.3 s. An always-on replica would remove this but costs money; it is
  deliberately not enabled.

## 2. Build pipeline (GitHub Actions)

`.github/workflows/build-api-image-amd64.yml` runs on pushes to `main` that touch `apps/api/**`
(and on manual dispatch):

1. **test**: ubuntu-24.04, Python 3.13.5, CPU-only PyTorch, `requirements.txt`, the
   `all-MiniLM-L6-v2` model and `ffmpeg` (both present in the runtime image), then
   `pytest -q -rs`.
2. **build** (only if tests pass): Docker Buildx builds `apps/api/Dockerfile` for `linux/amd64`
   and pushes `amd64-<sha>` and `amd64-latest` to GHCR using the workflow's `GITHUB_TOKEN`.

The workflow **does not deploy**. Releasing to Azure is a deliberate, verified step (section 3).
Production always runs an immutable `amd64-<sha>` tag, never `amd64-latest`.

The image (`apps/api/Dockerfile`) is Python 3.13.5-slim with CPU PyTorch, the MiniLM model baked
in (loaded local-only), Playwright Chromium for website verification, `ffmpeg` for video keyframes,
a non-root user and `uvicorn --no-server-header`.

## 3. Release a new API version

Prerequisites: `az login` on the Azure account; the API env file kept outside the repository
(same keys as `apps/api/.env.example`, with `ENVIRONMENT=production` and
`CORS_ALLOWED_ORIGINS=https://veribridgeai.com,https://www.veribridgeai.com`).

1. Merge to `main` and wait for the **API — test + build image (amd64)** workflow to pass.
   Note the commit sha.
2. Record the image currently in production (needed for rollback):

   ```bash
   az containerapp show -g veribridge-rg -n veribridge-api \
     --query "properties.template.containers[0].image" -o tsv
   ```

3. Deploy the new image (idempotent; creates resources only if they are missing):

   ```bash
   ENV_FILE=/secure/path/api.env \
   IMAGE=ghcr.io/machackgo/veribridge-api:amd64-<sha> \
   deploy/azure/deploy.sh
   ```

   The script waits for `/api/v1/health` on the Azure hostname and then runs the public smoke
   checks (`deploy/azure/smoke_api.py`).
4. Verify on the production domain:

   ```bash
   python3 -I deploy/azure/smoke_api.py https://api.veribridgeai.com   # expect 13/13
   ```

   Then sign in on <https://veribridgeai.com> and open a project report, a Work Passport and the
   recruiter search. If anything fails, roll back (section 5).

Image-only change without touching settings:

```bash
az containerapp update -g veribridge-rg -n veribridge-api \
  --image ghcr.io/machackgo/veribridge-api:amd64-<sha>
```

Change one setting (stored as a secret, referenced by the env var):

```bash
az containerapp secret set -g veribridge-rg -n veribridge-api --secrets my-setting=<value>
az containerapp update -g veribridge-rg -n veribridge-api --set-env-vars MY_SETTING=secretref:my-setting
```

## 4. Custom domain and certificate (one-time; already done)

1. At the DNS provider (GoDaddy), add `CNAME api → <app FQDN>` and
   `TXT asuid.api → <customDomainVerificationId>` (from
   `az containerapp show ... --query properties.customDomainVerificationId`).
2. Wait until the **authoritative** name servers answer the new CNAME
   (`dig +short CNAME api.veribridgeai.com @ns73.domaincontrol.com`). Public resolvers can serve the
   old value for up to the TTL (3,600 s).
3. Bind the domain with a managed certificate:

   ```bash
   az containerapp hostname add  -g veribridge-rg -n veribridge-api --hostname api.veribridgeai.com
   az containerapp hostname bind -g veribridge-rg -n veribridge-api --hostname api.veribridgeai.com \
     --environment veribridge-env2 --validation-method CNAME
   ```

   The certificate is free and renewed by Azure while the CNAME stays in place.
4. If the container app is ever recreated in a new environment, its FQDN changes: update the
   CNAME (the `asuid` TXT value stays the same for the same subscription) and bind again.

## 5. Rollback

Pick the smallest step that fixes the problem.

| Problem | Action | Time |
|---|---|---|
| A new API image misbehaves | Redeploy the previous immutable tag: `az containerapp update -g veribridge-rg -n veribridge-api --image ghcr.io/machackgo/veribridge-api:amd64-<previous sha>`. Re-run the smoke checks | ~1–2 min |
| A bad setting | Restore the secret value (`az containerapp secret set ...`); the app restarts on a new revision | ~1 min |
| A web build misbehaves | Vercel dashboard → Deployments → previous production deployment → **Promote to Production** (instant, no rebuild) | seconds |
| The whole API platform is unavailable | Fall back to the **portfolio-preview** web build: promote the last preview-mode deployment (built with `NEXT_PUBLIC_SERVICE_STATUS=paused`), or set that variable and redeploy. Every page then shows a "backend paused" banner instead of errors | ~2 min |

**DNS.** Before this migration `api.veribridgeai.com` had **no DNS record** (the site called
`veribridge-api.onrender.com` directly). There is therefore no earlier DNS value to restore. Moving
the API elsewhere means pointing the `api` CNAME at the new host and binding a certificate there;
the extension accepts any `*.veribridgeai.com` host.

**Render.** The old Render service is suspended for billing and was kept, not deleted. Resuming it
needs a paid plan and the owner's approval; it is not part of routine rollback.

**Data.** Releases and rollbacks never touch Supabase data. Schema migrations are applied by hand
and are not rolled back by any of the steps above.

## 6. Cost guardrails

- The subscription is **Azure for Students** (US$100 credit, no credit card). If the credit runs
  out, Azure disables the subscription; it does not charge a card. Do **not** upgrade it to
  pay-as-you-go without an explicit decision.
- Allowed regions for this subscription are limited by policy (Canada Central is one of them).
- Keep `minReplicas: 0`, `maxReplicas: 1`, the Consumption profile only and no Log Analytics
  workspace. Each of these is what keeps normal traffic inside the monthly free grant.
- Check spend and credit: Azure portal → Cost Management → Cost analysis (data lags 8–24
  hours), and the Azure for Students credit balance on the subscription's overview page.
- Spend at go-live (2026-12-11): US$0.00 month to date; credit US$100.00 remaining.

## 7. Operations

| Task | Command |
|---|---|
| Health | `curl -s https://api.veribridgeai.com/api/v1/health` |
| Database connectivity | `curl -s https://api.veribridgeai.com/api/v1/health/dependencies` |
| Live logs | `az containerapp logs show -g veribridge-rg -n veribridge-api --follow` |
| Revisions | `az containerapp revision list -g veribridge-rg -n veribridge-api -o table` |
| Replica count | `az containerapp replica list -g veribridge-rg -n veribridge-api -o table` (empty when scaled to zero) |
| Restart | `az containerapp revision restart -g veribridge-rg -n veribridge-api --revision <name>` |
| Certificate | `az containerapp env certificate list -g veribridge-rg -n veribridge-env2 -o table` |

**Troubleshooting**

- `ExpressCustomDomainsNotSupported` when binding a hostname: the environment is in Express mode.
  Create a workload-profiles environment (section 1) and move the app.
- Browser checks that wait for "network idle" time out against the live site because of the
  long cold start; wait for the expected API response instead.
- Requests longer than 240 s are cut by the Azure ingress. Long video and defense uploads should
  stay well under that on a normal connection; the 2026-12-11 checks used small test files.
- The API refuses to start in production if `CORS_ALLOWED_ORIGINS` is empty, has a wildcard or a
  private origin, or if the demo-user fallback is enabled. Check the console logs first.

## 8. Known limitations (unchanged by the migration)

- Cold start of about 11 s after idle (accepted trade-off for zero cost).
- A brand-new user's first `/me/permissions` call can return `500` (the retry succeeds).
- A document whose text extraction fails returns `500` instead of a failed status.
- Optional AI providers (LLM claim synthesis, transcription, visual analysis) are off in
  production, as they were on Render; the deterministic analysis paths run.
- Published report links are visible only while the owner's Work Passport is published; this is
  the intended privacy rule, not an outage.
