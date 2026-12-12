# Production verification: Azure migration, 2026-12-11

On 2026-12-11 the VeriBridge API moved from Render (suspended for billing) to Azure Container Apps,
and the production website was switched to it at **22:06 UTC**. This page records what was tested,
on which host, and the results. Raw, redacted excerpts are in
[`evidence/2026-12-11/`](evidence/2026-12-11/). Operations: [`AZURE_CONTAINER_APPS.md`](AZURE_CONTAINER_APPS.md).

## Summary

| Check | Target | Result |
|---|---|---|
| Public API smoke checks | `https://api.veribridgeai.com` | **13/13** at cutover; **13/13** again on 2026-12-12 03:14 and 03:17 UTC |
| Signed-in API workflow checks (temporary QA account) | `https://api.veribridgeai.com` | **25/25** |
| **Production API checks in total** | | **38/38** (13 smoke + 25 workflow) |
| Browser check during cutover (published Work Passport, desktop and iPhone 13 viewports) | `https://veribridgeai.com` | **PASS** (API calls answered by `api.veribridgeai.com`, paused banner gone) |
| Live-site walkthrough, signed in, desktop and iPhone 13 | `https://veribridgeai.com` | **76/76 page loads** (38 pages × 2 viewports) |
| Chrome extension v1.0.2 (published) host allow-list | package source | accepts `https://api.veribridgeai.com` |
| Calls to the old Render host from the live site | browser network log | **none** |
| API automated test suite (CI, before the image build) | GitHub Actions | **5,182 passed, 14 skipped, 0 failed** |
| User data after QA clean-up | Supabase (read-only counts) | every table back to its pre-migration count; published reports and passports unchanged |

## 1. Public smoke checks (13)

Unauthenticated, non-destructive (`deploy/azure/smoke_api.py`):

1. health `200` over verified TLS
2. HSTS header present
3. server banner hidden
4. database reachable (`/api/v1/health/dependencies`)
5. CORS allows `https://veribridgeai.com`
6. CORS rejects a foreign origin
7. protected route rejects an anonymous request (`401`)
8. protected route rejects a forged token (`401`)
9. recruiter route rejects an anonymous request (`401`)
10. `/docs` not exposed in production (`404`)
11. `/openapi.json` not exposed (`404`)
12. `/api/v1/debug/health` not exposed (`404`)
13. unknown public report token returns `404`

## 2. Signed-in workflow checks (25)

Run against the production hostname with a temporary QA account created for the purpose:

| # | Workflow | Result |
|---|---|---|
| 1–2 | Supabase sign-in; API accepts the Supabase JWT (`/me/permissions`) | PASS |
| 3–4 | Student profile upsert and read-back | PASS |
| 5–6 | Create and retrieve a VBR project | PASS |
| 7 | GitHub repository ingest and analysis | PASS |
| 8 | Deployed-website URL check | PASS |
| 9 | Skill mapping: generate claims | PASS |
| 10–11 | GitHub proof submission and proof analysis | PASS |
| 12 | Website analysis (Playwright browser run + semantic matching) | PASS |
| 13–14 | Document proof upload and text extraction (PDF and DOCX résumé) | PASS |
| 15–16 | Video upload and processing; 10 keyframes extracted (`ffmpeg`) | PASS |
| 17 | Project Defense: create | PASS |
| 18 | Proof Vault: skill evidence list | PASS |
| 19 | Work Passport: owner view | PASS |
| 20 | Skill evidence report | PASS |
| 21 | Passport analytics | PASS |
| 22 | An existing published Work Passport renders publicly | PASS |
| 23 | Recruiter candidate search | PASS |
| 24–25 | Recruiter talent pool: create; Save Candidate | PASS |

## 3. Website walkthrough (76 page loads)

Desktop and iPhone 13 viewports, signed in with the QA account (both student and recruiter roles).
The browser was allowed to send only `GET` requests to the API, so the walkthrough could not
change anyone's data; the single blocked call was a passport view counter.

| Group | Pages per viewport | Examples |
|---|---|---|
| Public | 15 | landing, login, privacy, extension pages, recruiter landing, 3 published Work Passports, a passport skill page, 4 published report links |
| Student | 19 | dashboard, VBR projects, document / GitHub / website / Project Defense proofs, passport, vault, profile, privacy, analytics, a project report |
| Recruiter | 4 | search, talent pools, workspace, saved searches |

All 76 loads rendered without error text and every API call from the student and recruiter pages
succeeded. The 4 published report links render the "not available" state: their owners' Work
Passports are private (or not created), and the API hides a report unless its owner's passport is
published. This is the intended privacy rule, not a migration defect.

## 4. Chrome extension

The published Chrome Web Store build (v1.0.2) only uploads recordings to allow-listed API hosts:
any `https` host under `veribridgeai.com` (or the old Render host). The web app passes
`NEXT_PUBLIC_API_URL` to it, now `https://api.veribridgeai.com`, which the allow-list accepts, so
no store release was needed. A real screen recording needs a person to click Chrome's
screen-picker, so the recording upload was not exercised by the automated checks.

## 5. Data integrity and clean-up

- The migration changed hosting only. The same Supabase project (database, auth, storage) serves
  production; no data was copied, migrated or rewritten.
- The temporary QA account and everything it created (projects, proofs, files, pools, search
  events) were deleted after the checks. The deletion ran in one transaction that would only commit
  if the counts of every other user's projects, report links, passports and views were unchanged;
  they were. Afterwards every table and storage bucket was back to its pre-migration count.
- Published reports and Work Passports were not modified.
- The browser checks recorded a small number of views on one published passport (the owner's own);
  they were left in place.

## Automated tests

| Run | Passed | Skipped | Why it differs |
|---|---|---|---|
| `main` before the migration (README, 2026-11-10, macOS) | 5,180 | 14 | baseline: 5,194 tests |
| Production image, arm64 (2026-12-09) | 5,180 | 14 | same code as `main` |
| PR #99 CI, first green run (2026-12-11, `786c7f58`) | 5,181 | 15 | +2 new security-header tests; the runner had no `ffmpeg`, so 1 media test skipped |
| PR #99 CI with `ffmpeg` installed (2026-12-12, run [48924272856](https://github.com/machackgo/veribridge-ai/actions/runs/48924272856)) | **5,182** | **14** | matches the image: 5,196 tests in total |

The 14 expected skips are 11 OCR tests that need `pytesseract` and 3 opt-in visual-reasoning smoke
tests; CI prints each skip reason.
