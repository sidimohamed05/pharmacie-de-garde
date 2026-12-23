# إشعارات تطبيق أندرويد (Firebase) — خطوات التفعيل

هذا الملف يشرح كيف تشغّل الإشعارات، خطوةً بخطوة ونقرةً بنقرة. لا يحتاج أي خطوة منها أن يتصل Claude بقاعدة الإنتاج. أنت من يلصق SQL، وأنت من ينشر الدالة.

## ما الذي يصل، ولمن

| الحدث | من يصله الإشعار | ماذا يحدث عند الضغط عليه |
|---|---|---|
| حجز جديد | كل الأعضاء **النشطين** في الصيدلية (المالك والموظفون) الذين فعّلوا الإشعارات على هواتفهم | تُفتح صفحة الطلبات `/pro/requests` |
| قبول الحجز أو رفضه | المواطن صاحب الحجز، إن كان قد فعّل الإشعارات في صفحة متابعة الحجز | تُفتح صفحة متابعة الحجز `/r/<id>` |
| الاشتراك ينتهي بعد 3 أيام | مالك الصيدلية فقط، مرة واحدة لكل تاريخ انتهاء | تُفتح صفحة الاشتراك `/pro/subscription` |

**لماذا كل الأعضاء النشطين عند الحجز الجديد؟** هذا أبسط خيار: أي موظف في المناوبة يمكنه الرد، وأول من يرد يكفي.

**النصوص** تُكتب بلغة الهاتف كما اختارها صاحبه في التطبيق (العربية أو الفرنسية أو الإنجليزية). كتابتها تتم في الدالة `send-push`، وليس في قاعدة البيانات.

## كيف يعمل (للفهم فقط)

1. يحفظ التطبيق رمز الهاتف (token) في `private.push_tokens` عن طريق `register_push_token`. لا يستطيع أي عميل قراءة هذا الجدول.
2. عند كل حدث من الأحداث أعلاه، يضيف trigger سطراً إلى `public.push_outbox`. هذا يحدث فقط إن كان للحساب هاتف مسجّل.
3. يستدعي **Database Webhook** الدالة `send-push` عند كل سطر جديد، ومعه ترويسة سرية.
4. تأخذ الدالة الأسطر المنتظرة بنفسها (`push_claim`)، وترسلها إلى Firebase، ثم تسجّل النتيجة (`push_done`). لا تثق الدالة بمحتوى الطلب الذي يرسله الـ webhook. لهذا لو استُدعيت مرتين، لا يُرسَل الإشعار مرتين.
5. الهاتف الذي حُذف منه التطبيق يرفضه Firebase، فيُحذف رمزه من القاعدة تلقائياً.

---

## الخطوة 1 — إنشاء مشروع Firebase

1. افتح https://console.firebase.google.com وسجّل الدخول بحساب Google.
2. اضغط **Create a project** (أو **Add project**).
3. اكتب الاسم `dawai`، ثم اضغط **Continue**.
4. في صفحة Google Analytics: أطفئ **Enable Google Analytics for this project**، ثم اضغط **Create project**.
5. انتظر حتى تظهر الرسالة **Your new project is ready**، ثم اضغط **Continue**.

## الخطوة 2 — إضافة تطبيق أندرويد `mr.dawai.app`

1. في صفحة المشروع (Project Overview)، اضغط أيقونة **أندرويد** تحت عبارة «Get started by adding Firebase to your app». إن لم تظهر، اضغط **+ Add app** ثم اختر أندرويد.
2. في حقل **Android package name** اكتب حرفياً: `mr.dawai.app`
   - يجب أن يطابق `appId` في `web/capacitor.config.ts`. أي اختلاف يمنع وصول الإشعارات.
3. في حقل **App nickname** اكتب `Dawaï Android`. هذا الحقل اختياري.
4. اترك **Debug signing certificate SHA-1** فارغاً، فـ FCM لا يحتاجه.
5. اضغط **Register app**.
6. اضغط **Download google-services.json**، واحفظ الملف.
7. تخطَّ الخطوتين «Add Firebase SDK» و«Next»، لأنهما منجزتان في المشروع (`web/android/build.gradle` و`web/android/app/build.gradle`). اضغط **Next** ثم **Continue to console**.

## الخطوة 3 — وضع `google-services.json` (سرّ GitHub، وليس في المستودع)

الملف مستبعد في `.gitignore`. **لا تضفه إلى git.** يُنشَأ أثناء البناء من سرّ في GitHub:

1. حوّل الملف إلى base64 على حاسوبك (Ubuntu):
   ```bash
   base64 -w0 ~/Downloads/google-services.json > /tmp/gs.b64 && wc -c /tmp/gs.b64
   ```
2. افتح المستودع على GitHub، ثم **Settings** ← **Secrets and variables** ← **Actions** ← **New repository secret**.
3. في **Name** اكتب `GOOGLE_SERVICES_JSON_BASE64`.
4. في **Secret** الصق محتوى `/tmp/gs.b64` كاملاً، وهو سطر واحد طويل. لعرضه: `cat /tmp/gs.b64`.
5. اضغط **Add secret**، ثم احذف الملف المؤقت: `rm /tmp/gs.b64`.

عند البناء، تكتب الخطوة «Firebase file (notifications)» في `.github/workflows/android.yml` الملف في `web/android/app/google-services.json`. تتحقق الخطوة أيضاً من أن الملف لـ `mr.dawai.app`، وتفعّل `VITE_PUSH_ENABLED=1`. إن غاب السرّ، يُبنى التطبيق بلا إشعارات ولا يتعطل.

> للبناء على حاسوب فيه Android Studio فقط: ضع الملف في `web/android/app/google-services.json`، فهو مستبعد من git. ثم ابنِ مع `VITE_PUSH_ENABLED=1`.

## الخطوة 4 — حساب الخدمة (Service account) وتفعيل FCM API V1

1. في Firebase: ⚙️ (بجانب Project Overview) ← **Project settings**.
2. افتح تبويب **Cloud Messaging**. تحت **Firebase Cloud Messaging API (V1)** يجب أن تكون الحالة **Enabled**.
   - إن كانت **Disabled**: اضغط ⋮ ← **Manage API in Google Cloud Console** ← **Enable**.
3. افتح تبويب **Service accounts**.
4. اضغط **Generate new private key**، ثم **Generate key**. سيُنزَّل ملف JSON اسمه يشبه `dawai-xxxxx-firebase-adminsdk-xxxxx.json`.
5. **هذا الملف سرّي جداً**: لا تضعه في المستودع (هو مستبعد في `.gitignore`)، ولا ترسله لأحد. ستحتاجه في الخطوة التالية فقط، ثم احذفه من Downloads.

## الخطوة 5 — أسرار Supabase (Secrets)

1. في لوحة Supabase، افتح المشروع، ثم **Edge Functions** من القائمة اليسرى، ثم **Secrets**. قد تجدها أيضاً تحت Project Settings ← Edge Functions.
2. اضغط **Add new secret**، وأضف السرّين التاليين:

| Name | Value |
|---|---|
| `FCM_SERVICE_ACCOUNT` | محتوى ملف الخطوة 4 **كاملاً**. افتحه بمحرر نصوص، وانسخ كل شيء من `{` إلى `}`. |
| `PUSH_WEBHOOK_SECRET` | نص عشوائي طويل. أنشئه بهذا الأمر: `openssl rand -hex 32`. **احتفظ به**، فستحتاجه في الخطوة 8. |

3. اضغط **Save**.
4. احذف ملف حساب الخدمة من Downloads.

> لا تضع أي مفتاح `service_role` أو `sb_secret_` بنفسك. المنصة تعطي الدالة `SUPABASE_SERVICE_ROLE_KEY` تلقائياً.
> هناك حالة واحدة تحتاج فيها إلى سرّ إضافي: إن أطفأت المفاتيح القديمة (legacy) وظهر في سجل الدالة `rpc_push_claim_401`. عندها افتح **Project Settings** ← **API Keys** ← **Secret keys** ← **Create new secret key**، ثم أضفه سرّاً باسم `DAWAI_SECRET_KEY`.

## الخطوة 6 — لصق migration 032 واختبارها

1. في **SQL Editor**: الصق `supabase/migrations/032_push_notifications.sql` كاملاً، ثم **Run**. النتيجة المتوقعة: **Success**.
2. الصق `supabase/tests/032_push_notifications_test.sql`، ثم **Run**. المتوقع **11 سطراً، كلها «نجح»**.
3. أعد لصق الاختبارات القديمة التي تفحص «كل دالة عامة محمية». أُضيفت إلى قائمة الاستثناء فيها الدالتان `register_push_token` و`unregister_push_token`، لأن المواطن المجهول يحتاجهما. الأعداد لم تتغير: `015_anonymous_guard_test.sql` = **96/96**، و`016_present_count_test.sql` = **8/8**، و`017_face_devices_test.sql` = **28/28**، و`025_stock_privacy_test.sql` = **25/25**.

## الخطوة 7 — نشر الدالة `send-push` من اللوحة

1. افتح **Edge Functions** ← **Deploy a new function** ← **Via Editor**.
2. في **Function name** اكتب `send-push`.
3. أنشئ ثلاثة ملفات بالأسماء نفسها، وانسخ محتوى كل ملف من المستودع:
   - `index.ts` ← `supabase/functions/send-push/index.ts`
   - `fcm.ts` ← `supabase/functions/send-push/fcm.ts`
   - `messages.ts` ← `supabase/functions/send-push/messages.ts`

   (الملف `index.test.ts` للاختبار المحلي فقط، فلا تنسخه.)
4. اضغط **Deploy function**.
5. بعد النشر: افتح الدالة، ثم **Details** (أو **Settings**). أطفئ **Verify JWT with legacy secret** (أو **Enforce JWT Verification**)، ثم اضغط **Save**.
   - السبب: الـ webhook لا يملك جلسة مستخدم، والإثبات الوحيد هو الترويسة السرية `x-dawai-push-secret`. الدالة ترفض كل طلب بدونها برمز 403.

**لاحقاً، لتحديث الدالة:** افتحها، ثم **Code**، واستبدل محتوى الملفات، ثم اضغط **Deploy updates**.

## الخطوة 8 — Database Webhook: كل سطر جديد يستدعي الدالة

1. في اللوحة افتح **Database** ← **Webhooks**، أو **Integrations** ← **Database Webhooks**. إن طُلب منك ذلك، اضغط **Enable webhooks** أولاً.
2. اضغط **Create a new hook**.
3. املأ الحقول كما يلي:
   - **Name**: `push_outbox_send`
   - **Table**: `push_outbox` (المخطط `public`)
   - **Events**: فعّل **Insert** فقط
   - **Webhook configuration** ← **Type**: **Supabase Edge Functions**
   - **Method**: `POST`، و**Edge Function**: `send-push`، و**Timeout**: `5000`
   - **HTTP Headers** ← **Add a new header**: الاسم `x-dawai-push-secret`، والقيمة هي **نفس** قيمة `PUSH_WEBHOOK_SECRET` من الخطوة 5.
     - إن أضافت اللوحة ترويسة `Authorization` تلقائياً، اتركها، فهي لا تضر.
4. اضغط **Create webhook**.

## الخطوة 9 — تذكير الاشتراك قبل 3 أيام (pg_cron، مرة يومياً)

1. افتح **Database** ← **Extensions**، وابحث عن `pg_cron`، ثم فعّله (Enable).
2. في **SQL Editor** شغّل:
   ```sql
   select cron.schedule(
     'dawai-subscription-reminders',
     '0 8 * * *',                      -- 08:00 UTC = 08:00 Nouakchott, every day
     $$select private.queue_subscription_reminders()$$
   );
   ```
3. للتحقق: `select jobname, schedule, active from cron.job;` (يظهر سطر واحد).
4. للإيقاف: `select cron.unschedule('dawai-subscription-reminders');`

الدالة لا تذكّر الصيدلية نفسها مرتين لنفس تاريخ الانتهاء، حتى لو شُغّلت عدة مرات في اليوم. وهي تُرجع عدد التذكيرات التي أضافتها.

## الخطوة 9 (ب) — تنبيه انتهاء الصلاحية (من 034، مرة يومياً)

1. بعد لصق `034_expiry_batches.sql` ونجاح اختباره، أعد نشر الدالة `send-push` (فيها نص إشعار `expiry_soon`): Edge Functions ← send-push ← الصق `index.ts` و`messages.ts` الجديدين (أو انشرها بالطريقة التي نشرتها بها أول مرة).
2. في **SQL Editor** شغّل مرة واحدة:
   ```sql
   select cron.schedule('dawai-expiry-daily', '5 0 * * *', $$select private.expiry_daily()$$);
   ```
   (00:05 كل يوم بتوقيت نواكشوط.) الدالة تفعل شيئين: تحدّث ما يراه المواطنون عن الأدوية التي انتهت صلاحيتها اليوم، وتضيف إشعاراً واحداً في اليوم لكل صيدلية فيها أدوية تنتهي خلال 3 أشهر.
3. للتحقق: `select jobname, schedule, active from cron.job;` (يظهر سطر `dawai-expiry-daily`). للإيقاف: `select cron.unschedule('dawai-expiry-daily');`
4. اختبار يدوي في أي وقت (لا يرسل شيئاً مرتين): `select private.expiry_daily();` ← يرجع `{"availability": ..., "reminders": ...}`.

الدفعة نفسها لا تُذكَّر بها الصيدلية مرتين خلال 7 أيام. يصل الإشعار للمالك وللعمال النشطين الذين فعّلوا الإشعارات على هواتفهم.

### إعادة المحاولة (اختياري)

إن فشل إرسال لسبب عابر (Firebase غير متاح مثلاً)، يبقى السطر في الانتظار، ويُعاد إرساله عند الاستدعاء التالي للدالة. هذا يحدث عادة مع أول إشعار جديد. ويُعاد كل سطر 5 مرات على الأكثر.

إن أردت إعادة منتظمة كل 5 دقائق حتى بدون إشعارات جديدة: فعّل امتداد `pg_net` من Extensions، ثم شغّل الأمر التالي بعد أن تضع رابط مشروعك وقيمة السرّ مكان النصوص بين `<…>`:
```sql
select cron.schedule('dawai-push-retry', '*/5 * * * *', $$
  select net.http_post(
    url := 'https://<project-ref>.supabase.co/functions/v1/send-push',
    headers := '{"x-dawai-push-secret": "<PUSH_WEBHOOK_SECRET>", "content-type": "application/json"}'::jsonb,
    body := '{}'::jsonb)
  where exists (select 1 from public.push_outbox where sent_at is null and attempts < 5)
$$);
```
> يُحفظ السرّ عندها في جدول `cron.job`، وهو مرئي لمن يملك صلاحية مدير القاعدة فقط. لهذا هذه الخطوة اختيارية.

## الخطوة 10 — بناء APK جديد

- عند الـ push إلى `v2` يُبنى الـ APK تلقائياً. يمكنك أيضاً تشغيله يدوياً: GitHub ← **Actions** ← **Android APK** ← **Run workflow**.
- في سجل البناء، يجب ألا تظهر في الخطوة **Firebase file (notifications)** رسالة «No GOOGLE_SERVICES_JSON_BASE64».
- رابط التنزيل لا يتغير: `releases/download/android-latest/dawai-debug.apk`.

## الخطوة 11 — التجربة على الهاتف

1. ثبّت الـ APK الجديد، وسجّل الدخول بحساب صيدلي. تظهر بطاقة «فعّل الإشعارات…».
   - اضغط **تفعيل الإشعارات**، ثم **Allow** في سؤال أندرويد.
2. تحقق في SQL Editor:
   ```sql
   select user_id, lang, seen_at from private.push_tokens order by seen_at desc limit 5;
   ```
3. من هاتف آخر أو من الموقع، احجز دواءً من هذه الصيدلية. يجب أن يصل إشعار «حجز جديد» خلال ثوانٍ، **حتى والتطبيق مغلق**.
4. على هاتف المواطن (في التطبيق): بعد الحجز، افتح صفحة متابعة الحجز، واضغط **تفعيل الإشعارات**. ثم اقبل الحجز من هاتف الصيدلي، فيجب أن يصل «تم قبول حجزك».
5. اضغط على الإشعار، فيجب أن تُفتح الصفحة الصحيحة.

### إن لم يصل شيء

```sql
select id, kind, attempts, last_error, sent_at, created_at from public.push_outbox order by id desc limit 20;
```

| ما تراه | المعنى | الحل |
|---|---|---|
| لا يوجد أي سطر | الحساب ليس له هاتف مسجّل | الخطوة 11.1، وتحقق من `private.push_tokens` |
| `attempts = 0` و`sent_at` فارغ | الـ webhook لا يستدعي الدالة | الخطوة 8، والـ webhook على **Insert** |
| سجل الدالة (Edge Functions ← send-push ← **Logs**) فيه `403 forbidden` | الترويسة لا تطابق السرّ | قيمة `x-dawai-push-secret` = `PUSH_WEBHOOK_SECRET` حرفياً |
| `401` قبل أن تُنفَّذ الدالة | Verify JWT ما زال مفعّلاً | الخطوة 7.5 |
| `fcm_not_configured` (503) | `FCM_SERVICE_ACCOUNT` غير صحيح | الصق ملف JSON كاملاً (الخطوة 5) |
| `last_error = fcm_403_PERMISSION_DENIED` | FCM API V1 مطفأ، أو حساب خدمة من مشروع آخر | الخطوة 4.2 |
| `rpc_push_claim_401` في السجل | مفتاح الخدمة القديم مطفأ | `DAWAI_SECRET_KEY` (الخطوة 5) |
| يصل والتطبيق مفتوح فقط، أو لا يصل أبداً على هاتف معيّن | توفير البطارية يوقف التطبيق | إعدادات الهاتف ← التطبيقات ← دوائي ← البطارية ← «غير مقيّد» |

## الأمان (ملخص)

- لا يوجد أي مفتاح سرّي في المستودع ولا في الواجهة. `google-services.json` يأتي من سرّ GitHub (وهو ملف تعريف للتطبيق، وليس مفتاح إرسال). أما حساب الخدمة فيبقى في أسرار Supabase فقط.
- `private.push_tokens` و`public.push_outbox`: تفعيل RLS، ولا policy، وسحب كل صلاحيات `anon` و`authenticated`. لا يستطيع أي عميل قراءة رموز الأجهزة أو الإشعارات.
- `push_claim` و`push_done` للدور `service_role` فقط.
- `register_push_token` متاحة للمواطن المجهول (anonymous) أيضاً، كي يصله رد الصيدلية. الحد 5 أجهزة لكل حساب، والجهاز يتبع آخر حساب سجّل الدخول عليه. وعند تسجيل الخروج يُحذف رمز الهاتف من الخادم.
- روابط الإشعارات صفحات داخلية فقط (`/pro/...` و`/r/...`)، ويرفض التطبيق أي رابط آخر.
