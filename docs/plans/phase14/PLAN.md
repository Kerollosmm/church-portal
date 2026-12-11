# المرحلة الرابعة عشرة — استقرار لوحة الإدارة، أمان الإجراءات، وتجربة RTL على الموبايل (Phase 14 — Admin Dashboard Stability, Safety & Mobile RTL)

> **Baseline:** After Phase 13 (`ADR-158`).
> **Status:** **Proposed (Plan-Only — Execute after Phase 13).**
> **Source:** Stitch Loops `atCnROsMlrc`, `5Y60Zn8kT5c`, `jOZPZAuKvRs`, `lX5UrfGy1MI`, `_-CnJ_WYaqs`.

---

## 0. قرارات المالك والضوابط (Owner Decisions & Constraints)

| Item | Decision | Why / Constraint |
|---|---|---|
| Execution Lanes | `PR-14.1` → **Lane B**; `PR-14.2`, `14.3`, `14.4`, `14.5` → **Lane A + Screenshots** | `DocEditor` / `UnsavedGuardScope` / `AdminSessionGuard` navigation guards stay human-gated |
| Override (`7a994cff`) | **Pick R2** (safe `replacesRegular` defaults + inline readiness checklist + contextual links) | Avoids heavy 4-step wizard rewrite while fixing all servant traps |
| Visual Choices | **R1** on `7c7edd7a`, `71666689`, `a3721b4c`, `ce38fc94`, `f39be9d4`, `18d32635` | Clean, reusable Arabic RTL admin primitives |

---

## 1. تسلسل الطلبات (PR Stack & Order)

```mermaid
flowchart LR
  P13["Phase 13 Merged"] --> PR1["PR-14.1 (Lane B | ADR-159)\nUnsaved/Idle Guards, Echo & ActionGuard"]
  PR1 --> PR2["PR-14.2 (Lane A + UI | ADR-160)\nInbox Booking States & Safety Guards"]
  PR2 --> PR3["PR-14.3 (Lane A + UI | ADR-161)\nAdmin Validation Kit, Arabic Inputs & Errors"]
  PR3 --> PR4["PR-14.4 (Lane A + UI | ADR-162)\nVisibility Evaluator, Schedule Filters & Season Checklist"]
  PR4 --> PR5["PR-14.5 (Lane A + UI | ADR-163)\n320px Admin Responsive & Tabbed Notifications"]
```

| PR | Lane | Branch | Reserved ADR | Stitch Insights | Canvas Links |
|---|---|---|---|---|---|
| `PR-14.1` | Lane B | `fix/admin-guards-echo-and-double-submit` | `ADR-159` | `eb63798a-45ec-4ac0-8d92-d89930da8132`, `5e1ca1cd-50a5-4584-b43a-0abfda755991`, `e0fb6a16-574e-406b-b1fa-f2ba03984e83`, `bd9a68f8-3cda-4d44-8d3d-d7047dec081e` | — |
| `PR-14.2` | Lane A + UI | `fix/admin-inbox-bookings-and-safety-guards` | `ADR-160` | `dfb18eb2-bf8c-4796-8d3a-593c8d1f7b47` *(+ `bef3cb5e`)*, `7c7edd7a-929d-4d3e-ada4-307528179b99` | [Safety R1](https://stitch.google.com/projects/8498657575036884085?node-id=6726fb8bb20f41adb48a0886044e3c11) |
| `PR-14.3` | Lane A + UI | `feat/admin-validation-kit-and-arabic-errors` | `ADR-161` | `71666689-8896-46b7-900a-97db2c61f2c4`, `7163948d-c3b1-4265-a3ae-0bb4a8ee5302`, `a3721b4c-3f49-495b-a325-6a31ff39da55` | [Validation R1](https://stitch.google.com/projects/12266646869415098869?node-id=b9484895221c4248ac8d183c81bdbd17) · [Errors R1](https://stitch.google.com/projects/11232199933208105472?node-id=9f2d6cb0cbe240058a3743a8e9bb0b6e) |
| `PR-14.4` | Lane A + UI | `feat/admin-visibility-schedule-and-season-checklist` | `ADR-162` | `ce38fc94-4df1-4f46-9e3f-d0d0c3258570`, `b312f34d-6a46-4d32-812f-ca3ef91d6eab`, `7a994cff-0e86-4914-9e9c-4b73cdb258f6` (**R2**) | [Visibility R1](https://stitch.google.com/projects/10218470538821175569?node-id=1404fd35965b42cc9df88ec6c62636c4) · [Season R2](https://stitch.google.com/projects/17967711653661715301?node-id=f321d0a5e48c43039f57f6a20ee9ebb1) |
| `PR-14.5` | Lane A + UI | `feat/admin-320px-responsive-and-tabbed-notifs` | `ADR-163` | `f39be9d4-169f-4e7b-bd1c-316632b421c5`, `18d32635-b3db-4d4c-bd7d-8876b3ea9e4f` | [Responsive R1](https://stitch.google.com/projects/3669969923341366110?node-id=84646a6983194da0805bba4395e1350d) · [Notifs R1](https://stitch.google.com/projects/6982807554284829976?node-id=e3e613110ba7471fac0781e2940a5bda) |

---

## 2. الثوابت والضوابط العالمية (Global Gates)

- **Screenshot Gate:** `PR-14.2`, `PR-14.3`, `PR-14.4`, `PR-14.5` require `320 px`, `400 px`, `1400 px` RTL/LTR screenshots before merge.
- **Zero Public Widgets in `/admin`:** Never import `lib/ui/pages/` or `cards.dart` into `lib/ui/admin/`.
- **Test-Protected String:** Keep `seasons.active.hintAr` containing `'فعّله'`.
- **Bundle & CodeScene:** `<= 1,162,000 B` gzip `-9`, `0` deferred leaks, `10.0` on new files (`admin_visibility.dart`, `responsive_layout.dart`), `<= ~400` non-test lines/PR.
