"""Sign-in protection: attempt limits per visitor, and the Turnstile bot check.

Visitor address: Caddy (the only thing that can reach Django, which listens on
127.0.0.1) sets X-Real-IP to the visitor's real address, overwriting anything
the visitor sent. Without Caddy (local development) the direct address is used.
"""
import json
import urllib.parse
import urllib.request

from django.conf import settings
from rest_framework.throttling import ScopedRateThrottle

TURNSTILE_URL = "https://challenges.cloudflare.com/turnstile/v0/siteverify"


class VisitorThrottle(ScopedRateThrottle):
    """Limit attempts per visitor address. Rates are in settings (login, register)."""

    def get_ident(self, request):
        return request.META.get("HTTP_X_REAL_IP") or request.META.get("REMOTE_ADDR", "")


def turnstile_ok(token, ip):
    """True if Cloudflare confirms the sign-up came from a person.

    Switched off (always True) until UCF_TURNSTILE_SECRET is set.
    """
    secret = settings.UCF_TURNSTILE_SECRET
    if not secret:
        return True
    if not token or len(token) > 2048:
        return False
    body = urllib.parse.urlencode({"secret": secret, "response": token, "remoteip": ip}).encode()
    try:
        with urllib.request.urlopen(TURNSTILE_URL, data=body, timeout=8) as response:
            return json.load(response).get("success") is True
    except (OSError, ValueError):
        return False
