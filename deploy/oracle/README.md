# VeriBridge API — Oracle Cloud Always Free deployment

> **Not in use.** This alternative was prepared while Oracle had no Always Free Ampere capacity;
> no Oracle VM was ever created. Production runs on Azure Container Apps since 2026-12-11; see
> [`docs/deployment/AZURE_CONTAINER_APPS.md`](../../docs/deployment/AZURE_CONTAINER_APPS.md).
> The matching workflow (`.github/workflows/deploy-api.yml`) runs only when started by hand.

Replaces the Render web service `veribridge-api` (Standard plan, 1 CPU / 2 GB,
suspended for billing since 2026-09-30). The Vercel frontend, Supabase
(database, auth, storage) and transactional email are unchanged.

```
Browser / Chrome extension
        │ HTTPS
        ▼
veribridgeai.com (Vercel, Next.js)        api.veribridgeai.com (GoDaddy DNS A record)
        │                                          │ HTTPS :443 (Let's Encrypt via Caddy)
        │                                          ▼
        │                         Oracle Always Free VM, Ampere A1 arm64, 2 OCPU / 12 GB
        │                           ├─ caddy  (TLS, HSTS, X-Forwarded-For, health-aware proxy)
        │                           └─ api    (FastAPI + uvicorn, ffmpeg, OpenCV, Chromium)
        ▼                                          │
Supabase (Postgres + RLS, Auth/JWKS, Storage buckets) ◄──────┘
```

## Why `api.veribridgeai.com`

The published Chrome extension (v1.0.1) uploads evidence only to an allowlisted
API origin: `veribridge-api.onrender.com` **or any `*.veribridgeai.com` host**
(`packages/shared/websiteProofRecorderContract.ts`). Using `api.veribridgeai.com`
means no extension re-release and no Chrome Web Store review.

## Resource fit

| | Render (old) | Oracle A1 (new) |
|---|---|---|
| CPU | 1 shared | 2 OCPU (arm64) |
| RAM | 2 GB | 12 GB (+4 GB swap) |
| ffmpeg / OpenCV | not installed → video keyframes `not_available` | installed |
| Chromium (Playwright) | pip package only, no browser | installed |
| Cost | $25/mo | $0 (Always Free) |

## One-time setup (owner + operator)

1. OCI console: create VM `Ubuntu 24.04 aarch64`, shape `VM.Standard.A1.Flex`
   2 OCPU / 12 GB, boot volume 50 GB, add your SSH public key, assign a
   public IPv4. Security list ingress: TCP 22 (your IP), TCP 80 and 443 (0.0.0.0/0), UDP 443.
2. GoDaddy DNS: `A  api  <VM public IP>`  TTL 600.
3. On the VM: copy `deploy/oracle/*` to `~/deploy`, run `sudo bash ~/deploy/bootstrap.sh`.
4. Fill `/opt/veribridge/api.env` (names below) — copy values from the Render
   dashboard/local `.env`; never paste them into git or chat.
5. GitHub repo secrets: `OCI_HOST`, `OCI_SSH_PRIVATE_KEY` (deploy-only key),
   `OCI_SSH_KNOWN_HOSTS` (`ssh-keyscan <ip>`). Create environment `production`.
6. After the first image push, set the GHCR package `veribridge-api` to public
   (or `docker login ghcr.io` on the VM with a read-only token).

### `/opt/veribridge/api.env` — variable names

Carried over from Render (13): `BACKEND_PUBLIC_URL` (→ `https://api.veribridgeai.com`),
`CORS_ALLOWED_ORIGINS`, `ENVIRONMENT=production`, `FRONTEND_URL`, `PUBLIC_APP_URL`,
`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`,
`SUPABASE_DEFENSE_MEDIA_BUCKET`, `SUPABASE_PASSPORT_AVATAR_BUCKET`,
`SUPABASE_PROOF_ARTIFACT_BUCKET`, `SUPABASE_VBR_MEDIA_BUCKET`
(`PYTHON_VERSION` is no longer needed — fixed by the image).

Optional, each enabling an AI path that was **off** on Render:
`GITHUB_TOKEN` (raises GitHub API limit 60 → 5,000 req/h),
`ANTHROPIC_API_KEY` + `AI_REVIEWER_MODEL` (AI domain reviewer),
`OPENAI_API_KEY` + `TRANSCRIPTION_PROVIDER=openai` (video transcription),
`TRANSCRIPTION_PROVIDER=local_whisper` (free, CPU; needs `faster-whisper`),
`LLM_SYNTHESIS_ENABLED` / `LLM_SYNTHESIS_PROVIDER`, `VISUAL_ANALYSIS_PROVIDER`,
`RESEND_API_KEY` / `NOTIFICATION_FROM_EMAIL` / `NOTIFICATION_FROM_NAME`.

## Deploys, recovery, rollback

* Push to `main` touching `apps/api/**` → GitHub Actions: tests → native arm64
  image build → GHCR (`:sha`, `:latest`) → SSH roll-out → container health
  gate → public HTTPS health check.
* Recovery: `restart: unless-stopped` (crash/reboot) + `veribridge-watchdog`
  systemd timer every minute (restarts an *unhealthy* container, re-creates a
  missing stack) + Caddy active health checks.
* Rollback: `cd /opt/veribridge && echo API_IMAGE=ghcr.io/machackgo/veribridge-api:<old-sha> > .env && docker compose up -d`.

## Known limits

* Oracle may reclaim Always Free VMs that are idle for 7 days (95th-percentile
  CPU < 20%). Upgrading the tenancy to Pay-As-You-Go removes reclamation while
  Always Free resources stay $0, but it attaches a card — an owner decision.
* Supabase Free projects pause after ~7 days without database activity.
