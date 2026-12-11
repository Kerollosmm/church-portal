# المرحلة السابعة عشرة — التحصين الأمني، خطوط CI/CD، وتنظيف صحة الكود (Phase 17 — Security Hardening, CI/CD & Code Health)

> **Baseline:** After Phase 16 (`ADR-172`).
> **Status:** **Proposed (Plan-Only — Execute after Phase 16).**
> **Source:** Stitch Loops `cjyu88kCeW4`, `eLYGbGzGzNw`, `_eSKWCDvnOg`.

---

## 0. قرارات المالك والضوابط (Owner Decisions & Constraints)

| Item | Decision | Why / Constraint |
|---|---|---|
| Execution Lanes | `PR-17.1`, `17.2`, `17.3` → **Lane B**; `PR-17.4`, `17.5a`, `17.5b` → **Lane A** | Security rules, `.github/workflows/`, and Worker CI deploy stay human-gated |
| `PR-17.1` Split | Deploy Worker `push_queue` proxy **before** tightening `firestore.rules` | Zero-downtime transition for Web Push subscribers |
| `PR-17.3` Secret | Requires owner to configure `CLOUDFLARE_API_TOKEN` in GitHub Secrets | Automated Worker CI validation & deploy |

---

## 1. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  P16["Phase 16 Merged"] --> PR1["PR-17.1 (Lane B | ADR-173)\nWeb Push Worker Proxy & IID Rules"]
  PR1 --> PR2["PR-17.2 (Lane B | ADR-174)\nCI/CD Hardening: Env Bind, Perms, Pinning & Gates"]
  PR2 --> PR3["PR-17.3 (Lane B | ADR-175)\nCloudflare Worker CI Validation & Deploy"]
  PR3 --> PR4["PR-17.4 (Lane A | ADR-176)\nDead Code, cupertino_icons, js_interop & RadioGroup"]
  PR4 --> PR5a["PR-17.5a (Lane A | ADR-177)\nAdmin Dedup: SoftDelete, LiveSync, Bulk & Features"]
  PR5a --> PR5b["PR-17.5b (Lane A | ADR-178)\nReadings & DocEditor Helpers Extraction"]
```

| PR | Lane | Branch | Reserved ADR | Stitch Insights | Primary Goal |
|---|---|---|---|---|---|
| `PR-17.1` | Lane B | `security/web-push-worker-proxy-and-rules` | `ADR-173` | `a2112301-a13a-40c2-9699-7da20093ca5a` | Route Web Push subscriptions via Cloudflare Worker with IP throttling + IID validation; tighten `push_queue` rules |
| `PR-17.2` | Lane B | `chore/ci-security-pinning-and-gates` | `ADR-174` | `40c34b79-af6e-42bf-8d90-f179a089ddfd`, `8a3bc0f9-1ef1-40bb-8909-0a502dfc50d0`, `9d05d318-41cc-4fe7-90f9-cd347610d4b3`, `dc1f63e2-831e-4da9-a540-aae19ac91f2d`, `218d64d5-dcd9-4b4e-bbea-c10419ebe1ed`, `2291a209-bd95-474c-967a-0661606beea8`, `4cff806e-c727-4153-a4a6-da8533deafe0` | Bind workflow vars via `env`, least-privilege `permissions`, pin `firebase-tools`, deduplicate CI triggers, Gradle cache, milestone & bundle/CSP gates |
| `PR-17.3` | Lane B | `chore/worker-ci-deploy-pipeline` | `ADR-175` | `3dddafb8-e6d6-4436-9cae-ad6249b2140f` | Automated Worker validation in CI & atomic deploy in `deploy.yml` |
| `PR-17.4` | Lane A | `refactor/remove-dead-code-and-shims` | `ADR-176` | `08fd8a55-7603-4641-817e-ade1f66290af`, `8465bd98-63ca-4926-8a3d-28eea304b087`, `f1b7f867-ae8c-4d2b-b445-3fe832f56436`, `54bf856d-73b0-4c4a-89a0-f09706a31863`, `5f8c2ea2-b5e0-4780-a35f-a6ca1699f1dd`, `626176d8-8897-40f6-ad80-b6f4080f0ccb` | Remove unused `cupertino_icons`, legacy theme symbols, dead notification APIs; migrate to `dart:js_interop`, `RadioGroup`, shared Katameros ESM parser |
| `PR-17.5a` | Lane A | `refactor/admin-dedup-mixins-and-sync` | `ADR-177` | `3d746f5c-8987-465d-8ff9-e90d599fb2b1`, `71bc1d3b-e125-4872-b1ab-7c6ca4be0067`, `d011e566-4f50-49f7-bd13-49e204f81606`, `92028615-9acb-42a8-98e9-5ccc14bc4b59` | Unify `SoftDeleteUndo`, live-sync/revert helpers, `FeaturesFormHost` mixin, and bulk selection mixin |
| `PR-17.5b` | Lane A | `refactor/readings-and-doc-editor-helpers` | `ADR-178` | `157cc533-9d5f-423a-b0e2-6cef38d11f33`, `909bab26-0eec-48e7-bd09-a7b104d87701` | Extract duplicated blocks in `readings_page.dart` and `doc_editor.dart` |

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **Security & Rules (`PR-17.1`):** Mandatory `@coderabbitai full review` + emulator accept/reject tests + owner OK.
- **Owner Secret (`PR-17.3`):** Owner adds `CLOUDFLARE_API_TOKEN` before enabling Worker auto-deploy.
- **Bundle & CodeScene:** `PR-17.4`–`17.5b` must improve or hold CodeScene scores (`10.0` on new modules) and shrink `check_web_bundle.mjs` size.
