<p align="center">
<a href="./README.md">简体中文</a> · <a href="./README_EN.md">English</a> · <a href="./README_JA.md">日本語</a> · العربية · <a href="./README_ES.md">Español</a> · <a href="./README_RU.md">Русский</a>
</p>

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM: نظام مراسلة فورية موزع بمستوى إنتاجي مع مساعد ذكاء اصطناعي LangGraph/RAG، اختُبر عند 150 ألف اتصال مستمر و22 ألف رسالة/ثانية مع إغلاق 29 ثغرة أمنية">
</p>

<p align="center">
  <a href="https://github.com/598572/OkIM/tree/v2"><img src="https://img.shields.io/badge/إصدار%20الكتاب-v2-0F766E?style=flat-square" alt="إصدار الكتاب v2"></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/الترخيص-التعلم%20المجتمعي-334155?style=flat-square" alt="ترخيص التعلم المجتمعي"></a>
  <img src="https://img.shields.io/badge/Backend-Java%2021%20%7C%20Netty%20%7C%20gRPC-0D9488?style=flat-square" alt="Java 21 Netty gRPC">
  <img src="https://img.shields.io/badge/AI-FastAPI%20%7C%20LangGraph%20%7C%20Qdrant-2563EB?style=flat-square" alt="FastAPI LangGraph Qdrant">
  <img src="https://img.shields.io/badge/Clients-Flutter%20%7C%20Vue%203-475569?style=flat-square" alt="Flutter and Vue 3">
</p>

<p align="center">
  <a href="#showcase">واجهات التطبيق</a> ·
  <a href="#benchmarks">الأداء والأمان</a> ·
  <a href="#architecture">المعمارية</a> ·
  <a href="#book">الكتاب المرافق</a> ·
  <a href="#quickstart">البدء السريع</a> ·
  <a href="#source-map">خريطة الشيفرة</a> ·
  <a href="https://gitee.com/xzll-gitee/OkIM">مرآة Gitee</a>
</p>

---

**OkIM هو مشروع متكامل وموزع للمراسلة الفورية (IM) وتطبيقات الذكاء الاصطناعي بمعايير هندسية إنتاجية.** يجمع بين المحادثات الثنائية والجماعية عالية التزامن، وخلاصة اللحظات (Moments)، ومكالمات الصوت والفيديو عبر WebRTC، و**مساعد رسائل ذكي مبني على LangGraph وQdrant RAG** ضمن منظومة واحدة تشمل خدمات Java 21 المصغّرة، وحزمة Flutter SDK وتطبيق الجوال، ولوحة إدارة Vue 3، وخدمة AI بلغة Python.

يُعد هذا المستودع الشيفرة المصدرية الكاملة المرافقة لكتاب دار نشر جامعة تسينغهوا **《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》** (متوقع صدوره أواخر ديسمبر 2026)، حيث يتتبع تطوير النظام القائم من `V1` إلى `v2` عبر التطوير الموجّه بالمواصفات، و17 جولة اختبار ضغط، ومراجعة أمنية متعددة الأدوار بالذكاء الاصطناعي، والنشر المستمر CI/CD.

---

<a id="showcase"></a>
## استعراض واجهات المنتج

<p align="center">
  <img src="./assets/readme/showcase.webp" width="100%" alt="واجهات OkIM الحقيقية: قائمة المحادثات مع عداد غير المقروء والإشارات @، خلاصة اللحظات والتعليقات، ولوحة إدارة Vue 3">
</p>

> لقطات حقيقية من اختبارات سبتمبر 2026 باستخدام حسابات وبيانات تجريبية.

| المجال | المزايا المنفّذة |
| :--- | :--- |
| **الرسائل والعلاقات** | محادثات ثنائية وجماعية، إدارة الأصدقاء، الاسترجاع وإعادة التوجيه، إيصالات القراءة متعددة الأجهزة، المزامنة دون اتصال، وشارات غير المقروء و`@الإشارات` |
| **التواصل الاجتماعي والمكالمات** | منشورات اللحظات (9 صور)، الإعجابات والتعليقات المتسلسلة، المواضيع، القريبون منك، ومكالمات WebRTC / LiveKit الصوتية والمرئية |
| **مساعد الرسائل الذكي** | تلخيص المحادثات على مقاطع، أسئلة وأجوبة تاريخية مع اقتباس الرسائل الأصلية، واستخراج المهام مع تأكيد بشري إلزامي |
| **الإدارة والحوكمة** | لوحة مؤشرات، إدارة المستخدمين والمجموعات والرسائل، فحص الكلمات الحساسة، البلاغات، الحظر، وإدارة مهام الذكاء الاصطناعي |

---

<a id="benchmarks"></a>
## نتائج الاختبارات الفعلية والأمان والذكاء الاصطناعي

### 1. نتائج اختبار الضغط على خط الأساس المجمّد

> بيئة الاختبار: خادم ESXi بنسخة واحدة لكل من `im-connect` و`im-business` ووسيط RocketMQ واحد، مع مولّد ضغط Go من جهازين وحمولة 256 بايت للرسالة. النتائج مقيدة بهذه البيئة.

| السيناريو | القياس الفعلي | الاستقرار والاتساق |
| :--- | :--- | :--- |
| **إنتاجية المحادثات الثنائية (5 دقائق مستقرة)** | **22,000 رسالة/ثانية** · زمن التأكيد P99 `255 / 231 ms` · التسليم P99 `274 / 253 ms` | صفر رسائل مفقودة، حفظ 1:1 في القاعدة |
| **سعة الاتصالات المستمرة** | **150,000** اتصال طويل متزامن | `0` انقطاعات غير طبيعية |
| **عاصفة إعادة اتصال 50%** | تعافي 50,000 اتصال منقطع خلال **40.2 ثانية** | استقرار كامل دون انهيار متسلسل |
| **اختبار التحمل (30 دقيقة)** | 10K رسالة/ثانية لمدة 30 دقيقة (إجمالي **18.3 مليون رسالة**) | `Missing = 0`، حفظ 1:1 |
| **الحمل المختلط الثقيل** | 150 ألف اتصال + 15K/ث ثنائي (P99 `228 ms`)؛ 150 ألف اتصال + ~50K/ث بث جماعي (P99 `495 ms`) | صفر سقوط غير طبيعي، حفظ 1:1 |

### 2. مساعد الذكاء الاصطناعي والـ RAG بحدود إنتاجية

- **فصل الصلاحيات عن التنفيذ**: تتولى Java التحقق من الهوية وصلاحيات الوصول للمحادثات، بينما تتولى Python (FastAPI) استدعاء النماذج والاسترجاع وتدفقات العمل.
- **استرجاع هجين وإعادة ترتيب**: ينسّق **LangGraph** المهام متعددة الخطوات، ويوفّر **Qdrant** استرجاعاً مزدوج المسار (دلالي + كلمات مفتاحية) مع دمج **RRF** واقتباس المصادر الأصلية وتأكيد بشري قبل حفظ المهام.
- **تقييم كمي**: مقارنة 4 استراتيجيات استرجاع وفق الجودة والكمون وتكلفة التوكنز.

### 3. المراجعة الأمنية متعددة الأدوار بالذكاء الاصطناعي

- عبر سير عمل OpenCode متعدد الأدوار (`lead` و`fix-engineer` و`dynamic-tester`)، تم اكتشاف وإصلاح وإعادة التحقق من **29 ثغرة ومسألة أمنية** (المصادقة، تجاوز الصلاحيات IDOR، انتحال الرسائل، وتحصين الإعدادات).

> **تريد التفاصيل الكاملة؟** جميع **جولات اختبار الضغط الـ 17، وتفاصيل إصلاح الثغرات الـ 29، وتقييم LangGraph/RAG، ومنهجية هندسة الذكاء الاصطناعي الكاملة** موثّقة في الكتاب المرافق [《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》](#book).

---

<a id="architecture"></a>
## معمارية النظام وأهم نقاط الشيفرة

<p align="center">
  <img src="./assets/readme/architecture.webp" width="100%" alt="معمارية OkIM الكاملة من تطبيق Flutter ولوحة Vue واختبار الضغط عبر Nginx وim-gateway وNetty إلى خدمات Java 21 وRocketMQ وقواعد البيانات ومحرك Python LangGraph وQdrant">
</p>

| التحدي الهندسي | طريقة الحل في OkIM | رابط الشيفرة |
| :--- | :--- | :--- |
| **عدم فقدان أو تكرار الرسائل** | معرفان `clientMsgId` و`msgId`، إيصالات وإعادة محاولة، إزالة تكرار ذرية بـ Redis Lua | [بروتوكول Protobuf](./xzll-im-server/im-common/src/main/proto/message_service.proto) · [نواة SDK](./xzll-im-flutter-sdk/lib/src/core/xzll_im_client.dart) |
| **انقطاع الشبكة وإعادة الاتصال** | Flutter SDK مخصص يدير دورة الاتصال وقاعدة SQLite المحلية وقائمة الانتظار | [Flutter SDK](./xzll-im-flutter-sdk/lib/src/) |
| **توجيه العقد وتخفيف الذروة** | Nginx بتجزئة متسقة + Netty، توجيه gRPC بين العقد، وRocketMQ للمعالجة غير المتزامنة | [خدمة الاتصال](./xzll-im-server/im-connect/) · [خدمة الأعمال](./xzll-im-server/im-business/) |
| **دمج آمن للذكاء الاصطناعي** | مراجعة الصلاحيات في Java وتنفيذ LangGraph + Qdrant في Python/FastAPI | [تدفقات AI](./xzll-im-ai-service/app/flows/) · [توثيق AI](./xzll-im-ai-service/README.md) |
| **قياس السعة والنشر الفوري** | سكربتات Shell + Docker Compose لبناء وتشغيل المنظومة + أداة ضغط بلغة Go | [ملفات النشر](./deploy/) · [أداة الضغط Go](./xzll-im-server/im-stress-test/) |

---

<a id="book"></a>
## الكتاب المرافق: 《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》

**《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》**  
دار نشر جامعة تسينغهوا · **13 فصلاً + ملحق A (296 ألف كلمة صينية)** · **متوقع الصدور أواخر ديسمبر 2026**

| الأقسام | المحتوى العملي المبني على هذا المستودع |
| :--- | :--- |
| **الفصول 1–4｜الفهم والتشخيص بالأدلة** | مبادئ الهندسة بالذكاء الاصطناعي، آليات Skill/Hook/MCP/Subagent/Workflow، وخرائط الشيفرة والفحص الموثّق بالأدلة |
| **الفصول 5–7｜التطوير بالمواصفات والتسليم** | OpenSpec (SDD)، صلاحيات المجموعات، مكالمات WebRTC/LiveKit، وتحسين تطبيق Flutter ولوحة Vue |
| **الفصول 8–10｜اختبار الضغط والأمان وCI/CD** | **17 جولة اختبار ضغط وتحسين**، **مراجعة أمنية بالذكاء الاصطناعي (إصلاح 29 ثغرة)**، ونشر GitLab CI/CD تحت حركة حية |
| **الفصول 11–13｜تطبيقات AI ومنهجية العمل** | أساسيات LLM/RAG/MCP/Agent، **مساعد LangGraph + Qdrant RAG والتقييم**، وقياس الإنتاجية والتفكير الهندسي |

> سيتم فتح مستودع المواد المرافقة المجاني (المهارات، MCP، سكربتات الضغط والأمان) بالتزامن مع صدور الكتاب.

---

<a id="quickstart"></a>
## البدء السريع

```bash
git clone --branch v2 https://github.com/598572/OkIM.git
cd OkIM
# تشغيل الخلفية كاملة على Linux x86_64 (يتطلب Docker Compose v2 وJDK 21 وMaven 3.8+ و8GB RAM)
sudo ./deploy/install.sh --mode docker
```

مرآة Gitee: `git clone --branch v2 https://gitee.com/xzll-gitee/OkIM.git`

```bash
# التحقق من الحالة ومنفذ 8090 الموحد لـ HTTP وWebSocket
sudo docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml ps
curl -X POST http://127.0.0.1:8090/im-auth/verify/code/send \
  -H 'Content-Type: application/json' -d '{"phone":"13800000000"}'

# بناء تطبيق Android (Dart SDK >=3.9.0 <4.0.0)
cd xzll-im-flutter-client && flutter pub get
flutter build apk --dart-define=ENVIRONMENT=dev \
  --dart-define=HOST=192.168.1.100 --dart-define=HTTP_PORT=8090 --dart-define=WS_PORT=8090
```

<details>
<summary><strong>إعداد نموذج LLM حقيقي وإدارة التشغيل</strong></summary>

أضف بيانات مزود متوافق مع OpenAI في `deploy/.env` (`AI_CHAT_PROVIDER=openai_compat`، `AI_CHAT_BASE_URL`، `AI_CHAT_API_KEY`، `AI_CHAT_MODEL`) ثم أعد تشغيل `okim-ai`، وراجع [`xzll-im-ai-service/README.md`](./xzll-im-ai-service/README.md) و[`deploy/env.example`](./deploy/env.example).

</details>

---

<a id="source-map"></a>
## خريطة الشيفرة

| الوحدة | الدور | التقنيات |
| :--- | :--- | :--- |
| [`xzll-im-server`](./xzll-im-server/) | البوابة، المصادقة، الاتصال، الأعمال، الاجتماعي، الإدارة، وأداة الضغط Go | Java 21, Spring Cloud, Netty, gRPC, RocketMQ, MySQL, MongoDB, Redis |
| [`xzll-im-flutter-sdk`](./xzll-im-flutter-sdk/) | البروتوكول، دورة الاتصال، SQLite المحلي، إعادة الاتصال والإيصالات | Dart, Protobuf, SQLite |
| [`xzll-im-flutter-client`](./xzll-im-flutter-client/) | تطبيق الدردشة واللحظات والمكالمات ومساعد الذكاء الاصطناعي | Flutter, GetX |
| [`xzll-im-console-web`](./xzll-im-console-web/) | لوحة الإدارة والحوكمة | Vue 3, Vite, Element Plus |
| [`xzll-im-ai-service`](./xzll-im-ai-service/) | النماذج، البحث الهجين، التنسيق والتقييم | Python, FastAPI, LangGraph, Qdrant, MongoDB |

> كان اسم المشروع سابقاً `xzll-im`؛ راجع القصة الكاملة في [STORY.md](./STORY.md).

---

## المجتمع والمساهمة والترخيص

- **المقالات التقنية ونقاشات IM**: مجتمع Knowledge Planet [**「蝎子莱莱爱打怪·AI与IM学习」**](https://t.zsxq.com/Vvopc) — سلسلة **معمارية IM الموزعة** وموضوعات نقاش وأسئلة مباشرة حول IM وهندسة AI. حساب WeChat الرسمي: `蝎子莱莱爱打怪` و[Juejin](https://juejin.cn/user/1239904847403927/posts). حساب WeChat للمؤلف: `h15230853779` (يمكنك إضافتي للانضمام إلى مجموعة النقاش التقني أيضاً).
- **دليل مفتوح المصدر مرافق**: [xzll-allin-ai](https://github.com/598572/xzll-allin-ai) (12 محوراً وأكثر من 150 وثيقة عملية).
- **المساهمة والترخيص**: نرحّب بـ [Issues](https://github.com/598572/OkIM/issues) و[PRs](https://github.com/598572/OkIM/pulls). يخضع المشروع لـ [ترخيص OkIM للتعلم المجتمعي](./LICENSE) (مجاني للتعلم والبحث غير التجاري؛ الاستخدام التجاري يتطلب إذناً كتابياً مسبقاً). راجع [NOTICE.md](./NOTICE.md).

<details>
<summary>امسح عبر WeChat للانضمام إلى Knowledge Planet「蝎子莱莱爱打怪·AI与IM学习」</summary>
<br />
<p align="left">
  <a href="https://t.zsxq.com/Vvopc">
    <img src="./assets/readme/zsxq-qr.jpg" width="180" alt="رمز QR لمجتمع Knowledge Planet: 蝎子莱莱爱打怪·AI与IM学习">
  </a>
</p>
</details>
