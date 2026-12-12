# VeriBridge AI

VeriBridge AI turns a student's project work into evidence a recruiter can inspect. A student
attaches proof to a project:

- a GitHub repository;
- a recorded walkthrough of the live website;
- documents;
- a recorded "Project Defense" Q&A.

The system analyses each proof and produces a **Verified Build Report**: qualitative evidence labels
per claimed skill, with an explicit statement of how the candidate relates to the project. The
student decides what to publish on a public **Work Passport**. Recruiters search published passports
and organise candidates in a recruiter workspace.

> **Service status (2026-12-11): live.**
> - The website at <https://veribridgeai.com> (Vercel) is fully live, including sign-in, student
>   and recruiter workspaces, Work Passports and public report links.
> - The API runs at <https://api.veribridgeai.com> on **Microsoft Azure Container Apps**: a Docker
>   image built by GitHub Actions, a custom domain with a managed TLS certificate, and
>   scale-to-zero (at most one replica). The first request after about five idle minutes takes about
>   11 seconds while the container starts; warm requests take a fraction of a second.
> - On 2026-12-11 the API moved from Render (suspended for billing) to Azure. The
>   Supabase database, auth and storage were unchanged, and no user data was migrated or lost.
>   Verification evidence: [`docs/deployment/PRODUCTION_VERIFICATION_2026-12-11.md`](docs/deployment/PRODUCTION_VERIFICATION_2026-12-11.md).
>   Operations: [`docs/deployment/AZURE_CONTAINER_APPS.md`](docs/deployment/AZURE_CONTAINER_APPS.md).
> - The [Chrome Web Store listing](https://chromewebstore.google.com/detail/veribridge-website-proof/gdogdgnaioldjldljniffcmkcdpdjlme)
>   for the recorder extension is live; the published version (1.0.2) accepts the new API host.
> - Everything in this repository can also be run locally (see [Local setup](#local-setup)).

## Demo

The repository has no screenshots of the web app or a recorded demo. To see the project:

- the public landing page: <https://veribridgeai.com>;
- the [Chrome Web Store listing](https://chromewebstore.google.com/detail/veribridge-website-proof/gdogdgnaioldjldljniffcmkcdpdjlme)
  for the recorder extension, whose store images are kept in
  [`apps/extension/store-assets`](apps/extension/store-assets);
- the live product: sign in at <https://veribridgeai.com/login> (email one-time code);
- a local instance (see [Local setup](#local-setup)).

## Architecture

```mermaid
flowchart LR
  B["Browser"] --> W["Next.js web app<br/>(Vercel)"]
  X["Chrome MV3 extension"] <--> W
  W -->|"Bearer JWT"| A["FastAPI in Docker<br/>(Azure Container Apps)"]
  X -->|"Bearer JWT"| A
  B --> SA["Supabase Auth"]
  A --> SA
  A --> DB[("Supabase Postgres")]
  A --> ST[("Supabase Storage")]
  A --> GH["GitHub API"]
  A --> PW["Playwright browser runs"]
  A -.-> LLM["Optional LLM / transcription"]
```

| Path | What it is |
|---|---|
| [`apps/web`](apps/web) | Next.js 16 (App Router, React 19, TypeScript, Tailwind) on Vercel: student, recruiter and public pages |
| [`apps/api`](apps/api) | FastAPI service (Docker image on Azure Container Apps): evidence analysis, reports, passports, recruiter workspace |
| [`apps/api/app/db/migrations`](apps/api/app/db/migrations) | Postgres schema: 78 ordered SQL migration files (`001`–`073`, then the hardening migrations `074a`–`074e`: `074a`/`074b` conditional policy hardening, `074c` removal of two production-only evidence-access policies, `074d` access-grant lifecycle, `074e` removal of direct `users` self-updates). RLS is enabled on every table the migrations create, including the four proof/video tables added in migration 073; access is API-mediated with the service role. |
| [`apps/extension`](apps/extension) | Chrome Manifest V3 "Website Proof Recorder" |
| [`packages/shared`](packages/shared) | Recorder contract shared by the extension and the web app's tests |
| [`docs`](docs) | Specs, design notes, QA and Chrome Web Store material |

[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) has the full diagrams: system, evidence pipeline and
auth flow.

## Project structure

| Path | Contents |
|---|---|
| [`apps/api`](apps/api) | FastAPI service: app code in `app/`, SQL migrations in `app/db/migrations/`, tests in `tests/`, maintenance scripts in `scripts/` |
| [`apps/web`](apps/web) | Next.js web app: routes in `src/app/`, shared UI in `components/`, unit tests in `src/__tests__/`, Playwright specs in `e2e*/`, sample data for prototype pages in `data/`, static assets in `public/` |
| [`apps/extension`](apps/extension) | Chrome MV3 recorder extension: TypeScript sources in `src/`, tests, release scripts, icons and Chrome Web Store images |
| [`packages/shared`](packages/shared) | The recorder contract shared by the extension and the web app's tests |
| [`docs`](docs) | Architecture, specs, security spec, QA checklists, Chrome Web Store material, research notes, and design prototypes (`docs/design`, not deployed) |
| [`.github/workflows`](.github/workflows) | API CI: tests, then the amd64 Docker image for Azure (`build-api-image-amd64.yml`); an inactive manual Oracle workflow (`deploy-api.yml`) |
| [`docs/deployment`](docs/deployment) | Azure deployment and rollback runbook, production verification evidence |
| [`deploy`](deploy) | `deploy/azure`: idempotent Container Apps deploy script; `deploy/oracle`: alternative self-hosted setup (not in use) |
| [`infra`](infra) | Empty placeholders |
| [`scripts`](scripts) | Empty placeholder |
| [`docs/history`](docs/history) | Historical design audits and a manual QA checklist from earlier development phases |
| `.env.example` | Legacy root environment template; use the per-app `apps/api/.env.example` and `apps/web/.env.example` |
| [`SECURITY.md`](SECURITY.md), [`CONTRIBUTING.md`](CONTRIBUTING.md) | Vulnerability reporting policy; commit conventions |

## Features

Status key:

- **IMPLEMENTED**: end-to-end code with tests.
- **PARTIAL**: works but depends on optional configuration, or is off by default.
- **PROTOTYPE**: UI backed by sample or local mock data.
- **PLANNED**: not built.

| Feature | Status | Where in the code |
|---|---|---|
| Landing page | IMPLEMENTED (live) | `apps/web/src/app/page.tsx`, `apps/web/components/landing-v2` |
| Sign-in: email OTP and Google OAuth via Supabase Auth | IMPLEMENTED (live) | `apps/web/src/app/login/page.tsx`, `apps/api/app/core/auth.py` |
| Projects and Verified Build Report | IMPLEMENTED (live) | `apps/api/app/services/vbr_student_report.py`, `apps/web/src/app/student/vbr` |
| GitHub proof (repository analysis via the GitHub API) | IMPLEMENTED | `apps/api/app/api/v1/endpoints/github_proofs.py`, `apps/api/app/services/extension_proof_github_analysis_service.py` |
| Website proof: extension recording, live-site check, Playwright browser verification | IMPLEMENTED | `apps/extension`, `apps/api/app/services/website_browser_verification_executor_service.py` |
| Website semantic verification (sentence-transformers similarity plus expected-output matching) | IMPLEMENTED | `apps/api/app/services/website_semantic_similarity_service.py`, `apps/api/app/services/website_expected_output_match_service.py` |
| Document proof (PDF / DOCX) | IMPLEMENTED | `apps/api/app/api/v1/endpoints/document_proofs.py` |
| Project Defense (recorded Q&A about the project) | PARTIAL: transcription needs `TRANSCRIPTION_PROVIDER` (default `none`) | `apps/api/app/api/v1/endpoints/vbr_project_defense.py`, `apps/api/app/services/transcript_refinement_service.py` |
| Candidate attribution (project evidence kept separate from candidate ownership) | IMPLEMENTED | `apps/api/app/services/candidate_attribution_service.py`, migration `071` |
| Work Passport `/p/{slug}` with granular disclosure and privacy switch | IMPLEMENTED (live) | `apps/api/app/services/vbr_work_passport_service.py`, `apps/api/app/services/passport_disclosure.py` |
| Public report links `/vbr/report/{token}` (publish / unpublish) | IMPLEMENTED (live) | `apps/api/app/services/vbr_public_project_report.py` |
| Beam links and QR cards | IMPLEMENTED | `apps/api/app/services/beam_link_service.py` |
| Evidence-derived skill gaps | IMPLEMENTED | `apps/api/app/api/v1/endpoints/skill_gaps.py` |
| Recruiter workspace: search, connections, hiring briefs, interview workspace, talent pools, saved searches, comparisons | IMPLEMENTED (live) | `apps/api/app/services/recruiter_*`, `apps/web/src/app/recruiters` |
| Admin quality review and role management | IMPLEMENTED | `apps/api/app/api/v1/endpoints/admin_quality_review.py`, `admin_user_roles.py` |
| LLM claim synthesis (Anthropic or a local OpenAI-compatible server) | PARTIAL: off by default; deterministic fallback | `apps/api/app/services/llm_proof_synthesis_service.py` |
| OCR / visual frame analysis | PARTIAL: optional providers, default `none` | `apps/api/app/services/workflow_visual_analysis_service.py` |
| Apple Wallet pass | PARTIAL: needs signing certificates, disabled by default | `apps/api/app/api/v1/endpoints/apple_wallet_pass.py`, [`docs/apple-wallet-pass-setup.md`](docs/apple-wallet-pass-setup.md) |
| Evidence-access request inbox (recruiter asks a student for more evidence) | PROTOTYPE: localStorage mock store | `apps/web/src/lib/mock-evidence-access-store.ts` |
| Student applications, jobs, mock interview, visa-fit dashboards | PROTOTYPE: sample data, labelled as such | `apps/web/src/app/dashboard/{applications,jobs,mock-interview,visa-fit}` |
| University dashboards | PROTOTYPE: sample data | `apps/web/src/app/university` |
| CI workflows, container images | PLANNED: `infra/` holds empty placeholders | none |

## Security model

- **Authentication.** Supabase Auth issues JWTs. The API verifies every token in
  `apps/api/app/core/auth.py`:
  - HS256 tokens only against the project JWT secret;
  - ES256/RS256 tokens only against the project JWKS;
  - anything else fails closed.
- **Authorization.**
  - The API talks to Postgres and Storage with the **service-role key**, which bypasses RLS. So
    ownership and role checks are enforced **in application code** (for example
    `get_owned_vbr_project_or_404`, `permission_service.py`), and the tests cover them.
  - **Row Level Security.** RLS is enabled on every table the migrations create, including the four proof/video tables added in migration 073; access is API-mediated with the service role. RLS is defence in depth against direct Supabase access with the
    anon or user key. It is not what protects API requests.
- **Public surfaces** (passport, report links, Beam links) need no session.
  - Report links use random tokens (`secrets.token_urlsafe(24)`). They stay valid until the owner
    unpublishes, and resolve only while the owner's passport is public.
  - Disclosure fails closed: if the owner's disclosure settings cannot be read, every public surface
    treats the passport as private (the report 404s and its `/view` tracker records nothing).
  - Responses are filtered so they never carry storage paths, signed URLs, emails or internal user/auth IDs.
  - Retained artifacts are streamed by the API. Proof-artifact signed URLs last at most 5 minutes;
    defense-recording playback URLs last 30 minutes.
- **Secrets.** Secrets live only in untracked `.env` files and in the hosting dashboards. The web
  app must never receive `SUPABASE_SERVICE_ROLE_KEY`. In production the API refuses its
  development demo-user fallback.
- **Deployment guards.** `ENVIRONMENT` is normalised and must be a known value, and a process on a
  Render process must run as `production` (Azure sets `ENVIRONMENT=production` explicitly in the
  container app's secrets). In production the API refuses to start if the demo fallback is enabled
  or `CORS_ALLOWED_ORIGINS` is empty or contains a wildcard, `null` or a local/private origin; it
  does not mount the docs or debug routes, it sends HSTS and `nosniff` and hides the server banner,
  and public report and access tokens are redacted from its logs. The web app
  sends baseline security headers (`nosniff`, `X-Frame-Options: DENY` with `frame-ancestors 'none'`,
  Referrer-Policy, Permissions-Policy, HSTS), not a full Content-Security-Policy.

These controls have not been independently audited. To report a vulnerability, see
[`SECURITY.md`](SECURITY.md).

## Tests

Results for the merged state as of 2026-11-10 (all security branches merged), on macOS. Python 3.11.14 with `apps/api/requirements.txt` installed.
Node 24.11.1 / npm 11.21.0.

| Suite | Command | Result |
|---|---|---|
| API (pytest) | `cd apps/api && pytest` | **5,180 passed, 14 skipped**, 0 failed (with the MiniLM model available; see notes) |
| Web unit (Vitest) | `cd apps/web && npx vitest run` | **1,946 passed** (73 files) |
| Web types | `cd apps/web && npx tsc --noEmit` | clean |
| Web production build | `cd apps/web && npm run build` | succeeds |
| Extension (node test runner) | `cd apps/extension && npm test` | **76 passed** |
| Extension types | `cd apps/extension && npm run typecheck` | clean |
| Extension store build | `cd apps/extension && npm run build:release` | succeeds |

Notes:

- API tests use an in-memory store and make no Supabase calls. Some semantic-verification tests
  download the `all-MiniLM-L6-v2` model on first run. Tests for optional backends (Tesseract and
  other local OCR/vision providers) are skipped when those packages are not installed: the 14 skips
  are 11 OCR tests that need `pytesseract` and 3 opt-in smoke tests that need
  `VISUAL_REASONING_ENABLED=true`. One media test additionally skips when `ffmpeg` is not on `PATH`.
- If the `all-MiniLM-L6-v2` model cannot be downloaded or loaded (offline, no cache), one test fails:
  `test_website_semantic_verification_service.py::test_recruiter_summary_is_cautious_when_output_mismatch_exists`
  (5,179 passed, 1 failed). That failure is the known fallback defect listed under Known limitations; the
  test is intentionally left unchanged.
- Playwright suites exist in `apps/web/e2e` (mocked), `apps/web/e2e-local` (local stack) and
  `apps/web/e2e-prod` (the live site; it needs QA sessions and `VB_PROD_REPORT_TOKEN_*`). None of
  them were part of the results above. The production checks run at the Azure cutover are listed
  in [`docs/deployment/PRODUCTION_VERIFICATION_2026-12-11.md`](docs/deployment/PRODUCTION_VERIFICATION_2026-12-11.md).
- **CI (API only).** `.github/workflows/build-api-image-amd64.yml` runs the API suite on GitHub
  Actions (ubuntu-24.04, Python 3.13.5, CPU PyTorch, MiniLM model and `ffmpeg` installed to match
  the production image) before building the Docker image. Web and extension suites run locally.
- **Reconciling 5,180 / 5,181 / 5,182.** 5,180 is the merged `main` suite above (5,194 tests:
  5,180 passed, 14 skipped). The Azure branch added 2 tests (production security headers), making
  5,196. Its first green CI run reported **5,181 passed, 15 skipped** because the runner had no
  `ffmpeg`, so the one `ffmpeg` media test skipped (5,182 − 1). With `ffmpeg` installed, CI reports
  **5,182 passed, 14 skipped** (2026-12-12, run 48924272856), and its log lists the 14 skips: the
  11 OCR and 3 opt-in visual-reasoning tests described above.

## Local setup

Prerequisites: Python 3.11+, Node.js 20+ and npm, and a Supabase project (the free tier is enough).
Only placeholder names are shown here. Copy each `.env.example` and fill in your own values. Never
commit `.env` files.

### 1. Database (Supabase)

1. Create a Supabase project.
2. Apply the 78 migration files in `apps/api/app/db/migrations/` in order in the SQL editor:
   `001_*.sql` to `073_*.sql`, then `074a_*.sql` to `074e_*.sql`. In production, `074a` and `074b`
   are conditional hardening: apply them only after a check on a staging project (see each file's
   header).
   - `033` and `046` alter `project_defense_analysis_results`, which no migration creates (the
     production table predates the migrations). A bootstrap migration is pending (see
     `075_bootstrap_note_project_defense_analysis_results.md`), so a fresh database currently needs
     that table created before `033` is applied.
   - On a fresh database the migrations leave owner-scoped write policies for signed-in users on 62
     tables, so a user can write their own rows directly through PostgREST, not only through the
     API. For example, the `extension_proof_uploads` UPDATE policy from `013`, which `061` leaves in
     place, has a `WITH CHECK` on `user_id` only, so a user can re-point their own upload at another
     session. Whether production has these policies is checked by the production verification query.
3. Create the private Storage buckets named by `SUPABASE_VBR_MEDIA_BUCKET` and
   `SUPABASE_PROOF_ARTIFACT_BUCKET` (`.env.example` values `vbr-media` and `proof-artifacts`).
   - Project Defense media and keyframe evidence use further private buckets named by
     `SUPABASE_DEFENSE_MEDIA_BUCKET` and `SUPABASE_FRAME_EVIDENCE_BUCKET`. They are in
     `apps/api/.env.example`, empty by default; leaving one empty disables that feature.
   - Migration 054 creates the `passport-avatars` bucket, which is public by design (passport
     photos). Set `SUPABASE_PASSPORT_AVATAR_BUCKET` to that name.
4. Enable email OTP, and optionally Google, under Supabase Auth.

### 2. API (`apps/api`)

```bash
cd apps/api
python3.11 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python -m playwright install chromium   # needed for website browser verification
cp .env.example .env                    # then fill in values
uvicorn app.main:app --reload --port 8000
curl http://localhost:8000/api/v1/health
```

Key variables in `apps/api/.env.example`:

- `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_JWT_SECRET`
- `CORS_ALLOWED_ORIGINS`, `FRONTEND_URL`, `ENVIRONMENT`
- optional: `GITHUB_TOKEN` (higher GitHub rate limits), `TRANSCRIPTION_PROVIDER`,
  `VISUAL_ANALYSIS_PROVIDER`, `LLM_SYNTHESIS_ENABLED` / `LLM_SYNTHESIS_PROVIDER`, and the
  `APPLE_WALLET_*` settings

### 3. Web app (`apps/web`)

```bash
cd apps/web
npm ci
cp .env.example .env.local              # then fill in values
npm run dev                             # http://localhost:3000
```

Variables in `apps/web/.env.example` (production: `NEXT_PUBLIC_API_URL=https://api.veribridgeai.com`):

- `NEXT_PUBLIC_API_URL` / `NEXT_PUBLIC_API_BASE_URL` (e.g. `http://localhost:8000`)
- `NEXT_PUBLIC_APP_URL`, `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`
- optional: `NEXT_PUBLIC_RECORDER_EXTENSION_STORE_URL`, `NEXT_PUBLIC_OTP_CODE_LENGTH`
- optional: `NEXT_PUBLIC_SERVICE_STATUS=paused` shows the site-wide "backend paused" banner and
  replaces raw network errors with a paused-service message (used on the hosted site while the API
  was suspended in Nov–Dec 2026; empty in production now)

### 4. Extension (`apps/extension`)

```bash
cd apps/extension
npm ci
npm run build      # dev channel: trusts localhost app and API origins
```

In Chrome, open `chrome://extensions`, enable Developer mode, choose **Load unpacked** and select
`apps/extension`. `npm run build:release` / `npm run package:release` produce the store build.
See [`apps/extension/README.md`](apps/extension/README.md) for details.

## Known limitations

- **Access-link delivery.** Approving a recruiter's access request issues a new hash-only access token, returned once
  in the approve response. The web UI does not yet display or send that link, so delivering it to the recruiter is a
  manual step today.

- **Cold starts.** The API scales to zero to stay within free hosting limits. The first request
  after about five idle minutes waits about 11 seconds; the web app shows its normal loading state.
- **Two known API defects** (present before the Azure move, unchanged by it): a brand-new user's
  very first `/me/permissions` call can return `500` (the audit write precedes the `users` row; the
  retry succeeds), and a document whose text extraction fails returns `500` instead of a failed
  status (the status value violates a check constraint).
- **CI covers the API only, and there is no migration runner.** Web and extension suites run
  locally. Migrations are applied by hand, in order. Azure releases are a manual, verified step
  (see the runbook).
- **Public report links have no expiry.** Tokens are stored as plain values in
  `vbr_projects.public_report_token`; revocation means unpublishing.
- **Known issue in website semantic verification.** If the sentence-transformers model is
  unavailable, expected-output matching falls back to exact signal matching. That fallback can count
  a negated mention ("no … appeared") as a match. The behaviour is unchanged on this branch and
  tracked as a separate fix.
- **The default install is heavy.** It pulls in `sentence-transformers` (and therefore PyTorch).
  Optional OCR, vision, Whisper and LLM backends are documented in `apps/api/requirements.txt` but
  not installed by default.
- **Some sections are prototypes on sample data.** See the features table (university, applications,
  jobs, visa-fit, mock interview, evidence-access inbox).
- **Some older documents describe the early scaffold.**
  - `apps/api/README.md`, `docs/architecture/*_plan.md` and the root `.env.example` predate the
    current system. The root `.env.example` lists variables the apps no longer read; use the
    per-app `.env.example` files.
  - The API's default `APP_NAME` is still the early project name.

## Licence

The source code is released under the [MIT License](LICENSE), Copyright (c) 2026 Mohammed Mubashir Uddin Faraz.

**Not covered by the MIT License** (all rights reserved unless stated otherwise):

- **Brand and media.** The VeriBridge name, the Keystone V logo and other brand marks, and the launch film:
  `apps/web/public/brand/`, `apps/web/public/media/`, `apps/web/src/app/{favicon.ico,icon.svg,apple-icon.png}`,
  `apps/extension/icons/` and `apps/extension/store-assets/`. The licence grants no trademark rights.
- **Figma design reference** (`docs/design/figma-landing-page/`). It is a Figma Make export kept for reference only
  and is not part of the apps.

**Third-party notices.**

- The shadcn/ui components in `docs/design/figma-landing-page/src/app/components/ui/` stay under their own MIT
  License (Copyright (c) 2023 shadcn). The notice is kept in
  [`docs/design/figma-landing-page/ATTRIBUTIONS.md`](docs/design/figma-landing-page/ATTRIBUTIONS.md).
- Dependencies are installed from npm and PyPI, not vendored. Each one keeps its own licence. For example,
  `sharp`'s prebuilt libvips binaries are LGPL-3.0-or-later.
- Web fonts (Inter, JetBrains Mono, Schibsted Grotesk) load from Google Fonts under the SIL Open Font License. They
  are not included in the repository.

## Development notes

This is a solo project, built with AI coding assistants (Claude) under the author's direction. The
author owned the architecture, review, integration, testing and deployment.

Repository evidence:

- as of `ecfc84a` (2026-08-24), all 649 commits on `main` (from 2026-05-07) are authored by the owner's account;
- all 95 pull requests were opened by the owner (93 merged);
- 217 commit messages carry Claude `Co-Authored-By` trailers.

See [`CONTRIBUTING.md`](CONTRIBUTING.md) for commit conventions.
