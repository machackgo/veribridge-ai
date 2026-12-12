"""Non-destructive public smoke suite for a VeriBridge API base URL.

Usage: python3 -I smoke_api.py https://<host>
Checks only unauthenticated behaviour; never writes data; prints no secrets.
Exit code = number of failed checks.
"""
import json
import ssl
import sys
import urllib.error
import urllib.request

BASE = sys.argv[1].rstrip("/")
ALLOWED_ORIGIN = "https://veribridgeai.com"
results = []


def req(method, path, headers=None, data=None):
    r = urllib.request.Request(BASE + path, method=method, headers=headers or {}, data=data)
    try:
        resp = urllib.request.urlopen(r, timeout=30, context=ssl.create_default_context())
        return resp.status, resp.headers, resp.read()
    except urllib.error.HTTPError as e:
        return e.code, e.headers, e.read()


def check(name, ok, detail=""):
    results.append((name, bool(ok)))
    print(f"{'PASS' if ok else 'FAIL'}  {name}  {detail}")


s, h, b = req("GET", "/api/v1/health")
check("health 200 over verified TLS", s == 200 and json.loads(b).get("status") == "ok", f"status={s}")
check("HSTS header", "max-age" in (h.get("Strict-Transport-Security") or ""))
check("server header hidden", "Server" not in h or "Caddy" not in h.get("Server", ""))

s, h, b = req("GET", "/api/v1/health/dependencies")
d = json.loads(b) if s == 200 else {}
check("database reachable (/health/dependencies)", d.get("database") == "ok", f"status={s} db={d.get('database')}")

s, h, _ = req("OPTIONS", "/api/v1/student/profile", {"Origin": ALLOWED_ORIGIN, "Access-Control-Request-Method": "GET",
                                                      "Access-Control-Request-Headers": "authorization"})
check("CORS allows veribridgeai.com", s == 200 and h.get("access-control-allow-origin", h.get("Access-Control-Allow-Origin")) == ALLOWED_ORIGIN, f"status={s}")
s, h, _ = req("OPTIONS", "/api/v1/student/profile", {"Origin": "https://evil.example", "Access-Control-Request-Method": "GET"})
aco = h.get("access-control-allow-origin") or h.get("Access-Control-Allow-Origin")
check("CORS rejects foreign origin", aco in (None, ""), f"status={s} acao={aco}")

s, _, _ = req("GET", "/api/v1/student/profile")
check("protected route rejects anonymous", s == 401, f"status={s}")
s, _, _ = req("GET", "/api/v1/student/profile", {"Authorization": "Bearer not-a-real-token"})
check("protected route rejects forged token", s == 401, f"status={s}")
s, _, _ = req("GET", "/api/v1/recruiter/search?q=python")
check("recruiter route rejects anonymous", s in (401, 403, 404, 405), f"status={s}")

for p in ("/docs", "/openapi.json", "/api/v1/debug/health"):
    s, _, _ = req("GET", p)
    check(f"{p} not exposed in production", s == 404, f"status={s}")

s, _, _ = req("GET", "/api/v1/public/vbr/reports/definitely-not-a-token")
check("unknown public report token -> 404", s == 404, f"status={s}")

failed = sum(1 for _, ok in results if not ok)
print(f"\nSMOKE {len(results) - failed}/{len(results)} passed")
sys.exit(failed)
