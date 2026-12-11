# دليل التسليم وسير العمل (Phase 18 Handoff Runbook — Optional)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), and [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md) before starting.

- **Owner Go/No-Go:** Do not open any Phase 18 branch without explicit owner approval.
- **Deferred & CSP:** Verify `0` deferred leaks in `check_web_bundle.mjs` and test CSP `frame-src` for YouTube privacy-enhanced (`youtube-nocookie.com`) / SoundCloud / Drive embeds.
- **Rules-First:** Split `firestore.rules` changes into rules-only PRs and wait for `deploy-rules` green on `main`.
