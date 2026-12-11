import logging

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from starlette.responses import JSONResponse
from starlette.types import ASGIApp, Receive, Scope, Send

from app.api.v1.endpoints import debug as debug_endpoints
from app.api.v1.router import api_router
from app.core.config import settings
from app.core.log_redaction import install_report_token_redaction, quiet_http_client_loggers

logger = logging.getLogger(__name__)


class SafeInternalErrorMiddleware:
    """Convert unhandled exceptions into a safe JSON 500 *inside* CORS.

    Starlette's default ServerErrorMiddleware sits OUTSIDE CORSMiddleware, so an
    unhandled exception produces a plain-text 500 with no CORS headers — the
    browser then blocks the response and every caller sees a bare
    ``TypeError: Failed to fetch`` instead of a real error (production incident:
    passport publish FK 23503 surfacing as "Failed to fetch"). Because this
    middleware is added BEFORE CORSMiddleware it runs inside it, so its response
    passes back through CORS and gets the Access-Control-Allow-Origin header.

    The body never leaks the exception — same shape as HTTPException details.
    """

    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        response_started = False

        async def sentinel_send(message) -> None:
            nonlocal response_started
            if message["type"] == "http.response.start":
                response_started = True
            await send(message)

        try:
            await self.app(scope, receive, sentinel_send)
        except Exception:
            logger.exception(
                "Unhandled error on %s %s", scope.get("method"), scope.get("path")
            )
            if response_started:
                # Headers already sent — nothing safe left to write.
                raise
            response = JSONResponse(
                {
                    "detail": {
                        "code": "internal_error",
                        "message": "Something went wrong on our side. Please try again.",
                    }
                },
                status_code=500,
            )
            await response(scope, receive, send)


def _log_visual_reasoning_config() -> None:
    """Log Qwen / visual reasoning configuration at startup."""
    enabled = settings.visual_reasoning_enabled
    provider = settings.local_vision_provider
    model = settings.local_vision_model or "(default for provider)"
    max_frames = settings.visual_reasoning_max_frames
    logger.info("Visual reasoning enabled: %s", enabled)
    logger.info("Local vision provider: %s", provider if enabled else "none")
    logger.info("Local vision model: %s", model if enabled else "—")
    logger.info("Visual reasoning max frames: %d", max_frames)
    if not enabled:
        logger.info(
            "To enable Qwen visual reasoning, start with: "
            "VISUAL_REASONING_ENABLED=true LOCAL_VISION_PROVIDER=qwen_vl "
            "LOCAL_VISION_MODEL=Qwen/Qwen2.5-VL-3B-Instruct VISUAL_REASONING_MAX_FRAMES=2 "
            "uvicorn app.main:app --reload --port 8000"
        )


def create_app() -> FastAPI:
    # Public report tokens are bearer secrets carried in URL paths; strip them
    # from uvicorn access/error logs and from this module's request logging.
    # httpx logs every Supabase request URL (``public_report_token=eq.<token>``)
    # at INFO, so it is raised to WARNING.
    install_report_token_redaction()
    quiet_http_client_loggers()

    # Interactive API docs + schema are development conveniences: in
    # production they enumerate the full route surface to anonymous callers,
    # so they are disabled there.
    expose_docs = not settings.is_production
    app = FastAPI(
        title=settings.app_name,
        version=settings.app_version,
        docs_url="/docs" if expose_docs else None,
        redoc_url="/redoc" if expose_docs else None,
        openapi_url="/openapi.json" if expose_docs else None,
    )

    # Added BEFORE CORSMiddleware so CORS wraps it (last-added is outermost):
    # its safe JSON 500 flows back through CORS and keeps the ACAO header.
    app.add_middleware(SafeInternalErrorMiddleware)

    @app.middleware("http")
    async def no_store_public_responses(request, call_next):
        # Public surfaces honor the Passport visibility switch; forbidding
        # browser/CDN caching keeps Public → Private revocation immediate.
        response = await call_next(request)
        # Use the raw ASGI path, not request.url (which is built from the Host
        # header; see Starlette CVE-2026-48710 / CVE-2026-54282).
        if request.scope.get("path", "").startswith(f"{settings.api_v1_prefix}/public/"):
            response.headers["Cache-Control"] = "no-store"
        # Transport hardening in production. Some hosts (managed container
        # platforms) have no reverse proxy of ours to add these, so the app
        # sets them itself; a proxy that also sets them simply overrides.
        if settings.is_production:
            response.headers.setdefault(
                "Strict-Transport-Security", "max-age=31536000; includeSubDomains"
            )
            response.headers.setdefault("X-Content-Type-Options", "nosniff")
        return response

    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origins,
        allow_credentials=True,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    app.include_router(api_router, prefix=settings.api_v1_prefix)

    # Dev-only debug endpoints are not mounted at all in production (their
    # handlers also 403 there, as defence in depth).
    if not settings.is_production:
        app.include_router(
            debug_endpoints.router,
            prefix=f"{settings.api_v1_prefix}/debug",
            tags=["debug"],
        )

    @app.on_event("startup")
    async def on_startup() -> None:
        logging.basicConfig(level=logging.INFO)
        # Re-run after basicConfig so the root handler it may have just
        # created (which app.* loggers propagate to) also redacts.
        install_report_token_redaction()
        quiet_http_client_loggers()
        _log_visual_reasoning_config()

    return app


app = create_app()
