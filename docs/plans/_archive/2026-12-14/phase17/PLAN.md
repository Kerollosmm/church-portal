# المرحلة السابعة عشرة — التحصين الأمني، خطوط CI/CD، وتنظيف صحة الكود (Phase 17 — Security Hardening, CI/CD & Code Health)

> **Baseline:** After Phase 16 (ADR assigned when Phase 16 merges). Latest on `main` today: `ADR-142`.
> **Status:** **Proposed (Plan-Only).** خمس حزم نشطة. `PR-17.3` مُسقَط بقرار المالك.
> **Source:** Stitch Loops `cjyu88kCeW4`, `eLYGbGzGzNw`, `_eSKWCDvnOg`.

---

## 0. قرارات المالك والضوابط (Owner Decisions & Constraints)

| Item | Decision | Why / Constraint |
|---|---|---|
| Execution Lanes | `PR-17.1`, `17.2`, `17.4` → **Lane B**; `PR-17.5a`, `17.5b` → **Lane A** | القواعد وworkflows و`pubspec.yaml` تبقى محلية |
| `PR-17.1` Split | انشر وكيل `push_queue` في Worker **قبل** تشديد `firestore.rules` | انتقال بلا قطع لمشتركي Web Push |
| `PR-17.3` | **مُسقَط.** النشر يبقى `npx wrangler deploy` يدويًا من المالك | لا `CLOUDFLARE_API_TOKEN` ولا auto-deploy في CI. `3dddafb8` يُغلق |
| `PR-17.4` Lane | **Lane B** لأن الحزمة تمس `pubspec.yaml` (`cupertino_icons`) | Lane A لا تمس `pubspec.yaml` |

---

## 1. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  P16["Phase 16 Merged"] --> PR1["PR-17.1 Lane B\nWeb Push proxy"]
  PR1 --> PR2["PR-17.2 Lane B\nCI hardening"]
  PR2 --> PR4["PR-17.4 Lane B\npubspec and dead code"]
  PR4 --> PR5a["PR-17.5a Lane A\nAdmin dedup"]
  PR5a --> PR5b["PR-17.5b Lane A\nReadings helpers"]
```

`PR-17.3` محذوف من التسلسل. الرقم لا يُعاد استخدامه حتى تبقى الإحالات على `PR-17.4` وما بعدها ثابتة.

| PR | Lane | Branch | ADR | Stitch Insights | Primary Goal |
|---|---|---|---|---|---|
| `PR-17.1` | Lane B | `security/web-push-worker-proxy-and-rules` | at merge | `a2112301-a13a-40c2-9699-7da20093ca5a` | وكيل Web Push عبر Worker مع حد IP والتحقق من IID، ثم تشديد قواعد `push_queue`. ابقَ تحت 50 subrequest و1,000 كتابة KV/يوم. المالك ينشر بـ `npx wrangler deploy` |
| `PR-17.2` | Lane B | `chore/ci-security-pinning-and-gates` | `at merge` | `40c34b79-af6e-42bf-8d90-f179a089ddfd`, `8a3bc0f9-1ef1-40bb-8909-0a502dfc50d0`, `9d05d318-41cc-4fe7-90f9-cd347610d4b3`, `dc1f63e2-831e-4da9-a540-aae19ac91f2d`, `218d64d5-dcd9-4b4e-bbea-c10419ebe1ed`, `2291a209-bd95-474c-967a-0661606beea8`, `4cff806e-c727-4153-a4a6-da8533deafe0` | Bind workflow vars via `env`, least-privilege `permissions`, pin `firebase-tools`, deduplicate CI triggers, Gradle cache, milestone & bundle/CSP gates |
| `PR-17.3` | — | — | **Dropped** | `3dddafb8-e6d6-4436-9cae-ad6249b2140f` | مُسقَط. لا سر `CLOUDFLARE_API_TOKEN` ولا نشر Worker من `deploy.yml` |
| `PR-17.4` | Lane B | `refactor/remove-dead-code-and-shims` | at merge | `08fd8a55-7603-4641-817e-ade1f66290af`, `8465bd98-63ca-4926-8a3d-28eea304b087`, `f1b7f867-ae8c-4d2b-b445-3fe832f56436`, `54bf856d-73b0-4c4a-89a0-f09706a31863`, `5f8c2ea2-b5e0-4780-a35f-a6ca1699f1dd`, `626176d8-8897-40f6-ad80-b6f4080f0ccb` | إزالة `cupertino_icons` من `pubspec.yaml` (لذلك Lane B)، رموز الثيم الميتة، وAPIs الإشعارات الميتة؛ `dart:js_interop` و`RadioGroup` |
| `PR-17.5a` | Lane A | `refactor/admin-dedup-mixins-and-sync` | `at merge` | `3d746f5c-8987-465d-8ff9-e90d599fb2b1`, `71bc1d3b-e125-4872-b1ab-7c6ca4be0067`, `d011e566-4f50-49f7-bd13-49e204f81606`, `92028615-9acb-42a8-98e9-5ccc14bc4b59` | Unify `SoftDeleteUndo`, live-sync/revert helpers, `FeaturesFormHost` mixin, and bulk selection mixin |
| `PR-17.5b` | Lane A | `refactor/readings-and-doc-editor-helpers` | `at merge` | `157cc533-9d5f-423a-b0e2-6cef38d11f33`, `909bab26-0eec-48e7-bd09-a7b104d87701` | Extract duplicated blocks in `readings_page.dart` and `doc_editor.dart` |

---

<a id="stitch-start"></a>

## Stitch Start (Lane A)

Workspace: `fe2eaa38-1637-4843-928d-1f3019465e99`. الحلقة `_eSKWCDvnOg` تحمل أيضًا `PR-17.4` (Lane B، `pubspec.yaml`). لا ترفع الحلقة كلها إلى `CREATE_ASSETS`. أمر `generate solutions` هو البدء على insights الحزمة فقط. أمر `edit loop` يُشغَّل بعد فتح PR الحزمة فقط إن كانت الحلقة قد رُفعت. ثم [ابدأ Stitch ثم راجع](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review). أغلق أي PR يمس `pubspec.yaml`.

### `PR-17.5a`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `_eSKWCDvnOg` (4) — these four insights are on this loop.
- **Insights:** `3d746f5c-8987-465d-8ff9-e90d599fb2b1`, `71bc1d3b-e125-4872-b1ab-7c6ca4be0067`, `d011e566-4f50-49f7-bd13-49e204f81606`, `92028615-9acb-42a8-98e9-5ccc14bc4b59`

```bash
stitch generate solutions --insight 3d746f5c-8987-465d-8ff9-e90d599fb2b1,71bc1d3b-e125-4872-b1ab-7c6ca4be0067,d011e566-4f50-49f7-bd13-49e204f81606,92028615-9acb-42a8-98e9-5ccc14bc4b59 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop _eSKWCDvnOg -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

### `PR-17.5b`

- **Workspace:** `fe2eaa38-1637-4843-928d-1f3019465e99`
- **Loops:** `_eSKWCDvnOg` (2) — both insights are on this loop.
- **Insights:** `157cc533-9d5f-423a-b0e2-6cef38d11f33`, `909bab26-0eec-48e7-bd09-a7b104d87701`

```bash
stitch generate solutions --insight 157cc533-9d5f-423a-b0e2-6cef38d11f33,909bab26-0eec-48e7-bd09-a7b104d87701 -w fe2eaa38-1637-4843-928d-1f3019465e99
```

```bash
stitch edit loop _eSKWCDvnOg -w fe2eaa38-1637-4843-928d-1f3019465e99 --json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'
```

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **Security & Rules (`PR-17.1`):** `@coderabbitai full review` + اختبارات المحاكي + موافقة المالك + `npx wrangler deploy` يدوي قبل تشديد القواعد. لا تتجاوز 50 subrequest للطلب ولا 1,000 كتابة KV/يوم.
- **`PR-17.3`:** مُسقَط. لا تضف `CLOUDFLARE_API_TOKEN` ولا خطوة deploy للـ Worker في CI.
- **Bundle & CodeScene:** `PR-17.4`–`17.5b` تحافظ على الدرجات أو ترفعها (`10.0` للملفات الجديدة) وتُبقي gzip `-9` تحت `1,162,000 B`.
