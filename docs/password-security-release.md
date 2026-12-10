# Phase 1.5 — password security release (2026-12-10)

## Implemented in web client
- Password recovery verifies OTP identity and freshly reads the current authenticated user from Auth before updating credentials. Reject mismatched email, user ID or replaced reset form.
- Block duplicate in-flight login/signup/reset submissions; keep the current OTP resend behavior.
- Signup uses the latest validated matching password fields so a server-rejected password can be corrected after OTP verification. The pending signup record no longer keeps a separate password copy.
- Recovery clears the consumed OTP and clears password fields on successful change. A failed local sign-out is reported rather than announcing successful cleanup.
- Retain existing 8-character/letter/number client validation for new passwords; existing login password requirements and local logout scope unchanged.
- Existing email OTP templates and Auth provider settings are not changed.

## Verification
27 cases from tests/auth-hardening-otp.test.mjs passed using a JavaScript test harness with mocked Auth/DOM and the exact branch source. Native Node test execution and full browser integration suite remain pending.

## Hosted Auth settings: separate owner action
Supabase security advisors still report leaked password protection disabled. The connected integration does not expose hosted Auth configuration writes. Supabase documentation states leaked password checking requires Pro or higher; project plan was not returned by the available project metadata. Do not change billing or claim it is enabled without verification.

1. Open https://supabase.com/dashboard/project/sfzbrygqpodjinhpagaz/auth/providers?provider=Email.
2. Check current minimum password length, required characters and leaked password setting. If available on the existing plan, enable leaked password protection after testing on a non-production project; align minimum length with the web client (8 or more). Do not force resets or alter existing login policy without compatibility checks.
3. Review server-side Auth rate limits at https://supabase.com/dashboard/project/sfzbrygqpodjinhpagaz/auth/rate-limits. Browser button/cooldown guards are not server rate limits. Do not enable CAPTCHA before all clients are integrated.
4. With test accounts, verify valid/invalid/expired OTP, weak-password rejection and retry, existing Creator/Freelancer login (including older passwords), reset, logout, correct landing behavior, and cross-device session behavior. Verify old passwords fail after reset. Current local sign-out behavior is intentionally preserved; global revocation policy needs separate review. No real credentials or OTPs in logs.
5. Re-run the security advisor and confirm the leaked-password warning is gone. Check web deployment/preview before marking Phase 1 complete.

Reference: https://supabase.com/docs/guides/auth/password-security

No production Auth settings, user passwords, billing, or database rows were changed by this PR. Earlier Phase 1 project/admin SQL remains staged pending database verification and activation.
