<p align="center">
<a href="./README.md">简体中文</a> | <a href="./README_EN.md">English</a> | <a href="./README_JA.md">日本語</a> | العربية | <a href="./README_ES.md">Español</a> | <a href="./README_RU.md">Русский</a>
</p>

<h1 align="center">OkIM</h1>

<p align="center">
نظام مراسلة فورية جاهز للإنتاج، بُني من الصفر: خدمات مصغّرة Spring Cloud + حزمة Flutter كاملة (SDK / تطبيق / لوحة إدارة) + مساعد ذكاء اصطناعي<br>
الشيفرة المصدرية المرافقة لكتاب 《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》
</p>

## إصدار الكتاب

يطوّر الكتاب مشروع V1 القائم حتى V2. تحفظ علامة Git المسماة `v2` الحالة النهائية عند اكتمال الكتاب. استخدم هذه العلامة أو أرشيف الشيفرة المرافق للدراسة. يستمر التطوير انطلاقًا من هذا الإصدار في الفرع الافتراضي، بينما تبقى علامة `v2` ثابتة. للإصدارات الوسيطة راجع `repos/branches.md` في المواد المرافقة.

<p align="center">
<a href="https://github.com/598572/OkIM/stargazers"><img src="https://img.shields.io/github/stars/598572/OkIM?style=for-the-badge&logo=github" alt="Stars"></a>
<a href="https://github.com/598572/OkIM/network/members"><img src="https://img.shields.io/github/forks/598572/OkIM?style=for-the-badge&logo=github" alt="Forks"></a>
<a href="./LICENSE"><img src="https://img.shields.io/badge/License-Community%20Learning-blue?style=for-the-badge" alt="License"></a>
<img src="https://img.shields.io/badge/Java-17-orange?style=for-the-badge&logo=openjdk&logoColor=white" alt="Java 17">
<img src="https://img.shields.io/badge/Spring%20Boot-3.x-brightgreen?style=for-the-badge&logo=springboot&logoColor=white" alt="Spring Boot 3">
<img src="https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter 3">
</p>

> عن الاسم: كان اسم المشروع في الأصل XZLL-IM وأصبح الآن **OkIM**. تحتفظ المجلدات الفرعية بتسمية `xzll-im-*`، وتحافظ مكونات الشيفرة (`OkColors` / `OkRadius` / `OkSheet`…) على البادئة Ok.

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM: one command boots a full production-grade IM system; chat mock shows the verified end-to-end flow">
</p>

## ✨ ماذا يفعل

- **محادثات ثنائية وجماعية**: إيصالات قراءة (لكل رسالة في الثنائية، وعلامة مائية في الجماعية)، تجوال الرسائل، مزامنة دون اتصال، إعادة توجيه/توجيه مجمّع، وإشارات @
- **لحظات (Moments)**: إعادة بناء بمستوى WeChat — نشر شبكي 3×3، تنسيق الوقت، جدار الإعجابات، تعليقات متسلسلة، شريط تعليقات مثبّت
- **مكالمات صوت/فيديو**: إشارات WebRTC + تعزيز المتانة (إعادة الاتصال بعد الانقطاع، تعارض المكالمات، جودة الاتصال)
- **صفحة الاكتشاف**: أشخاص قريبون (تقارير الموقع + فلترة بالمسافة)، تحيات (قبول/رفض)، مواضيع، ماسح QR
- **المساعد الذكي**: تلخيص المحادثات، تتبع تنفيذ المهام، قاعدة معرفة RAG — مع مجموعة بيانات تقييم ودورة تحسين قائمة على مراجعة مستقلة
- **لوحة الإدارة**: دورة كاملة لإدارة المستخدمين/المجموعات/المحتوى
- **حزمة اختبار الضغط**: محاكاة Gatling + منصة مبنية بـ Go (تشكيل السيناريوهات، لوحة مباشرة، أرشيف ledger)؛ سيناريو مختلط 100 ألف متصل + 15 ألف محادثة ثنائية متزامنة
- **تعزيز الأمان**: مفاتيح داخلية بين الخدمات (فلتر fail-closed)، إصلاحات IDOR، الأسرار عبر متغيرات البيئة فقط
- **CI/CD**: خط GitLab «النشر عند الـpush» (validate → test → build → deploy، السلسلة كاملة في ~10 دقائق)

## 🏆 أبرز الجوانب التقنية

> «خداع» أنظمة المراسلة أنها تبدو سهلة للجميع؛ لكن الفجوة بين نموذج تجريبي ونظام إنتاجي قد تكون أكبر من الفجوة بين Java وJavaScript. هذا الجدول ثمرة سنتين من الممارسة.

| المشكلة | لماذا هي صعبة | الحل |
|---|---|---|
| عدم فقدان الرسائل | تذبذب الشبكة أو إعادة تشغيل الخادم أو انهيار العميل قد يُفقد رسالة في أي مرحلة | قائمة إعادة محاولة مؤجلة على Redis ZSet + احتياط تخزين RocketMQ، بإعادة محاولة تدريجية 5s→30s→300s |
| منع التكرار | إعادة المحاولة وإعادة الإرسال وإعادة الاتصال تولّد نسخًا مكررة | معرّفان: `clientMsgId` (UUID) لإزالة التكرار في العميل + `msgId` (Snowflake) للترتيب في الخادم |
| عاصفة إيصالات القراءة | إيصالات ACK لكل رسالة تستنزف النطاق الترددي | آلية العلامة المائية: إرسال `lastReadMsgId` واحد فقط ويحدّثها الخادم دفعة واحدة |
| إعادة الاتصال | تبديل الجوال المتكرر بين Wi-Fi و4G دون فقدان رسائل | إعادة اتصال بتراجع أسي (1s→30s) + طابور الإرسال المعلّق يُفرَّغ تلقائيًا |
| التوصيل عبر العقد | المرسل والمستقبل على عقدتي اتصال مختلفتين | توجيه ثلاثي الطبقات: دفع محلي ← تحويل عبر gRPC ← دفع-سحب دون اتصال |
| بث المجموعات | رسالة واحدة يجب أن تصل إلى 500 عضو | استهلاك بث RocketMQ؛ كل im-connect يدفع لمتصليه المحليين فقط، مع تخزين نسخة واحدة (قراءة موسّعة) |

## 📂 بنية المستودع

| المجلد | الوصف | التقنيات الرئيسية |
|---|---|---|
| `xzll-im-server` | الخادم: البوابة / المصادقة / الأعمال / الاتصال / الاجتماعي / لوحة الإدارة + وحدات اختبار الضغط | Java 17 وSpring Boot 3 وSpring Cloud وNetty وRocketMQ وMySQL وMongoDB وRedis وNacos |
| `xzll-im-flutter-sdk` | حزمة Flutter IM SDK (البروتوكول، إدارة الاتصال، التخزين المحلي، إيصالات القراءة) | Dart وprotobuf وsqflite |
| `xzll-im-flutter-client` | تطبيق العميل Flutter (المحادثات، اللحظات، المكالمات، المساعد الذكي) | Flutter 3 وGetX |
| `xzll-im-console-web` | الواجهة الأمامية للوحة الإدارة | Vue 3 وVite |
| `xzll-im-ai-service` | خدمة الذكاء الاصطناعي (قائمة مهام المساعد، RAG، الاتصال بالنماذج) | Python وFastAPI وMongoDB |

## 🏛️ المعمارية

```mermaid
flowchart LR
    subgraph Clients
        A[Flutter App]
        B[Console Web]
    end
    A -->|HTTPS / WebSocket| G[im-gateway<br/>Gateway + RBAC]
    B --> G
    G --> AUTH[im-auth<br/>Auth]
    G --> BIZ[im-business<br/>Business Logic]
    G --> SOC[im-social<br/>Social / Moments]
    G --> CON[im-console<br/>Admin API]
    BIZ <-->|RocketMQ| CONN[im-connect<br/>Realtime Push]
    BIZ --> DB[(MySQL / MongoDB / Redis)]
    SOC --> DB
    BIZ -.->|Internal key| AI[im-ai-service<br/>AI Assistant]
    AI --> AIDB[(AI MongoDB)]
```

## 🚀 البدء السريع

> 一键部署脚本已就绪（beta）——`sudo ./deploy/install.sh`（Docker / systemd 双模式，说明见中文或英文 README）。

```bash
git clone --branch v2 https://github.com/598572/OkIM && cd OkIM
sudo ./deploy/install.sh
```
bash
# 1. الخادم (جهّز ملف .env أولًا: Nacos/Redis/Mongo/المفاتيح الداخلية — انظر ملفات compose)
cd xzll-im-server
docker compose up -d

# 2. خدمة الذكاء الاصطناعي
cd xzll-im-ai-service
cp .env.example .env   # املأ إعدادات النموذج

# 3. العميل
cd xzll-im-flutter-client
flutter run
```

## 🗺️ خطة الطريق

- [x] توحيد monorepo + README بست لغات
- [x] التثبيت بأمر واحد `deploy/install.sh` (وضعا Docker / systemd)
- [x] التحقق الكامل على خادم Linux حقيقي (تسجيل / دخول / أصدقاء / رسالة من جهاز حقيقي ✓)
- [ ] لقطات شاشة حقيقية ومقاطع تجريبية
- [ ] حزمة uniapp SDK
- [ ] استكمال الوثائق الإنجليزية

## 📜 المسيرة

بدأ المشروع في مايو 2024 ببرمجة يدوية لمدة عام ونصف؛ في 2025 صمت المشروع وسط سؤال «انتهى العمل، وماذا بعد؟»؛ في مطلع 2026 تبنّى التعاون مع الذكاء الاصطناعي وأُعيد بناء النظام إلى خدمات مصغّرة + مساعد ذكي أثناء كتابة الكتاب؛ في أكتوبر 2026 اكتملت المخطوطة وأُتيحت الشيفرة المرافقة باسم OkIM. **القصة الكاملة: [STORY.md](./STORY.md)** (بالصينية).

## 🤝 المساهمة

يُرحَّب بـ Issues وطلبات السحب (PR). تأكد من نجاح `flutter analyze` / `mvn test` قبل الإرسال؛ وللتغييرات المعمارية أو المتعلقة بالبروتوكول، افتح Issue أولًا.

## ⭐ تاريخ النجوم

[![Star History Chart](https://api.star-history.com/svg?repos=598572/OkIM&type=Date)](https://star-history.com/#598572/OkIM&Date)

## 📮 المجتمع والمصادر

- 💬 **حساب WeChat الرسمي**: 蝎子莱莱爱打怪
- 📝 **مقالات تقنية**: [Juejin (掘金)](https://juejin.cn/user/1239904847403927/posts) (سلسلة متعمقة في IM + ممارسات التعاون مع الذكاء الاصطناعي، بالصينية)
- 📖 **الكتاب المرافق** (دار نشر جامعة تسينغهوا، بالصينية): 13 فصلًا من تصميم البروتوكول إلى المحادثات والصوت والفيديو وتدقيق الأمان واختبار الضغط والمساعد الذكي

## 📄 الترخيص

يستخدم المشروع ترخيص OkIM للتعلم المجتمعي، مع استخدام مجاني للتعلم والتعليم والبحث والتجارب غير التجارية. يتطلب الاستخدام التجاري للمواد المشمولة إذنًا كتابيًا مسبقًا. راجع LICENSE للشروط وNOTICE.md لمواد الأطراف الثالثة. للتواصل: WeChat h15230853779.
