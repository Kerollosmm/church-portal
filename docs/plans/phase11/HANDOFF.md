# دليل التسليم وسير العمل (Phase 11 Handoff Runbook)

> Read [PLAN.md](PLAN.md), [STATUS.md](STATUS.md), [SMALL-MODEL-GUIDE.md](SMALL-MODEL-GUIDE.md), and the active `PR-*.md` file before starting.
> **Two-Lane Mode:** `PR-11.1`, `11.2`, `11.4` تُفتح عبر Stitch Loop (`CREATE_ASSETS`) وتُراجع بـ `stitch-loop-pr-review`. `PR-11.3` و`PR-11.5` محليان. `PR-11.4` لا ينتظر `wrangler deploy`. `PR-11.5` وحده ينتظر دمج `#282`.

---

## 1. قواعد المستودع والفروع (Repo & Worktree Safety)

- **Protected branch:** `main` — never commit or push directly to `main`.
- **Clean worktrees:**
  ```powershell
  git fetch origin
  git worktree add -b <branch> ..\church-portal-<tag> origin/main
  ```
- **Git hygiene:** Never force-push or rebase pushed branches. Stage with explicit pathspecs (`git add <file1> <file2>`).
- **Live data safety:** Never touch production Firestore, never run `seed_firestore.js --force`, never send test pushes.

---

## 2. بوابة Cloudflare Worker (`PR-11.3`)

- `tool/push_queue.js`, `tool/push_sender.js`, `tool/push_daily.js`, `tool/push_reminders.js`, `tool/firestore_rest.js` deploy **only** via manual `npx wrangler deploy` by the owner.
- ذكّر المالك بتشغيل `npx wrangler deploy` بعد دمج `PR-11.3` فقط. `PR-11.4` عميل ولا ينتظر هذا النشر. لا تضف نشر Worker إلى CI (`PR-17.3` مُسقَط).

---

## 2.5 ابدأ Stitch ثم راجع (Start Stitch → Review after Stitch)

اتبع [التسلسل الكامل](../stitch-roadmap/STITCH-LOOP-EXECUTION-GUIDE.md#start-then-review) لكل PR في المسار أ (`PR-11.1`, `11.2`, `11.4`) بترتيب الخطة. أوامر البدء في كتلة Stitch Start داخل حزمة ذلك الـ PR.

1. اختر الـ PR التالي. `PR-11.1` يمتد على 6 loops، والـ loop الواحدة تمتد على حزم أخرى. شغّل `stitch generate solutions --insight <ids> -w fe2eaa38-1637-4843-928d-1f3019465e99` على insights تلك الحزمة فقط.
2. إذا رُفعت loop إلى `CREATE_ASSETS`، أرجعها فور فتح PR الحزمة إلى `CREATE_SUGGESTIONS` (`--json '{"autonomyLevel":"CREATE_SUGGESTIONS"}'`) وأغلق أي PR خارج النطاق.
3. انتظر PR الـ Stitch. إن لم يُفتح شيء أو انحرف النطاق، نفّذ الحزمة في فرع نظيف من `origin/main` حسب ملف الـ PR.
4. بوابة المراجعة: طابق النطاق (الملفات، المهام، سقف `1,162,000 B`، والـ ADR عند الدمج)، ثم `@coderabbitai review` و`@sentry review`، وانتظر **CI** و**CodeScene** و**SonarCloud** (`success` أو `skipped`)، وراجع الـ diff وكل تعليق، وأصلح الملاحظات الحقيقية باختبارات، والتقط لقطات `320/400/1400 px` RTL/LTR إذا تغيّرت الواجهة. اترك الدمج للمالك، ولا تدمج إلا بموافقته وكل البوابات خضراء.
5. تأكد أن كل loop عادت إلى `CREATE_SUGGESTIONS`، ثم انتقل إلى الـ PR التالي.

`PR-11.3` و`PR-11.5` مسار ب ولا يمرّان بهذا التشغيل.

---

## 3. أوامر التحقق القياسية (Standard Verification Commands)

```bash
flutter pub get
dart run tool/gen_cairo_tz.dart --check
flutter analyze
NO_PROXY=127.0.0.1,localhost flutter test
node --test tool/*.test.mjs
(cd tool/rules_test && npm ci --no-audit --no-fund && npm test)
flutter build web --release --source-maps
python3 tool/fingerprint_web_bundle.py build/web
python3 tool/fingerprint_icon_fonts.py build/web
node tool/check_web_bundle.mjs build/web
```

**CodeScene MCP Gate:** Run `codescene:code_health_review`, `codescene:code_health_score`, and `codescene:pre_commit_code_health_safeguard` before every commit/push.

---

## 4. كاسر الحلقة (Loop Breaker)

Stop and report to the owner instead of guessing if:
- The same test, build, or CI job fails **twice in a row** for the same reason.
- CodeScene reports a score drop on a touched file or `< 10.0` on a new file.
- `node tool/check_web_bundle.mjs build/web` reports any deferred leak or gzip `> 1,162,000 B`.
- Changed non-test lines would exceed `~400` lines.
