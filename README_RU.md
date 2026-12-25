<p align="center">
<a href="./README.md">简体中文</a> · <a href="./README_EN.md">English</a> · <a href="./README_JA.md">日本語</a> · <a href="./README_AR.md">العربية</a> · <a href="./README_ES.md">Español</a> · Русский
</p>

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM: Продакшн-ориентированный распределённый IM и ИИ-ассистент на LangGraph/RAG — 150 тыс. соединений, 22 тыс. сообщ./с и 29 закрытых уязвимостей">
</p>

<p align="center">
  <a href="https://github.com/598572/OkIM/tree/v2"><img src="https://img.shields.io/badge/Версия%20книги-v2-0F766E?style=flat-square" alt="Версия книги v2"></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/Лицензия-Community%20Learning-334155?style=flat-square" alt="Лицензия Community Learning"></a>
  <img src="https://img.shields.io/badge/Backend-Java%2021%20%7C%20Netty%20%7C%20gRPC-0D9488?style=flat-square" alt="Java 21 Netty gRPC">
  <img src="https://img.shields.io/badge/AI-FastAPI%20%7C%20LangGraph%20%7C%20Qdrant-2563EB?style=flat-square" alt="FastAPI LangGraph Qdrant">
  <img src="https://img.shields.io/badge/Clients-Flutter%20%7C%20Vue%203-475569?style=flat-square" alt="Flutter and Vue 3">
</p>

<p align="center">
  <a href="#showcase">Интерфейсы</a> ·
  <a href="#benchmarks">Нагрузка и безопасность</a> ·
  <a href="#architecture">Архитектура</a> ·
  <a href="#book">Книга</a> ·
  <a href="#quickstart">Быстрый старт</a> ·
  <a href="#source-map">Навигация по коду</a> ·
  <a href="https://gitee.com/xzll-gitee/OkIM">Зеркало Gitee</a>
</p>

---

**OkIM — полностековый распределённый мессенджер (IM) и платформа ИИ-инженерии, развиваемая по продакшн-стандартам.** Проект объединяет высоконагруженные личные и групповые чаты, ленту «Моменты», аудио/видеозвонки WebRTC и **ИИ-ассистента на базе LangGraph + Qdrant RAG** в единой кодовой базе: микросервисы Java 21, собственный Flutter IM SDK и мобильное приложение, админ-панель Vue 3 и ИИ-сервис на Python.

Репозиторий является полным исходным кодом к книге издательства Tsinghua University Press ***《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》*** (выход ожидается в конце декабря 2026 года): путь реальной эволюции существующего проекта от `V1` к `v2` через SDD, 17 раундов нагрузочного тестирования, многоролевой ИИ-аудит безопасности и CI/CD.

---

<a id="showcase"></a>
## Интерфейсы продукта

<p align="center">
  <img src="./assets/readme/showcase.webp" width="100%" alt="Реальные интерфейсы OkIM: список чатов с непрочитанными и @упоминаниями, лента Моменты с комментариями и консоль администратора Vue 3">
</p>

> Реальные скриншоты тестовых прогонов (сентябрь 2026 года, тестовые аккаунты и данные).

| Область | Реализованные возможности |
| :--- | :--- |
| **Сообщения и контакты** | Личные/групповые чаты, заявки в друзья, отзыв и пересылка, кросс-девайсные отметки прочтения, офлайн-синхронизация, счётчики непрочитанных и `@упоминания` |
| **Социальные функции и звонки** | Лента «Моменты» (сетка 9 фото), лайки и ветки комментариев, темы, люди рядом, сигналинг WebRTC / LiveKit |
| **ИИ-ассистент сообщений** | Сегментные сводки диалогов, ответы по истории со ссылками на исходные сообщения и извлечение задач с обязательным подтверждением пользователя |
| **Администрирование и модерация** | Дашборд, управление пользователями/группами/сообщениями, фильтр стоп-слов, жалобы, блокировки и контроль ИИ-задач |

---

<a id="benchmarks"></a>
## Подтверждённые бенчмарки, ИИ-ассистент и безопасность

### 1. Результаты нагрузочного тестирования (фиксированный стенд)

> Среда: ESXi, по 1 инстансу `im-connect` и `im-business`, один брокер RocketMQ, генератор нагрузки на Go с двух узлов, размер сообщения 256 байт. Результаты относятся к указанной конфигурации.

| Сценарий | Измеренные показатели | Стабильность и целостность |
| :--- | :--- | :--- |
| **Личные чаты (5 мин стабильной нагрузки)** | **22 000 сообщ./с** · Ack P99 `255 / 231 ms` · Доставка P99 `274 / 253 ms` | 0 потерь, запись в БД 1:1 |
| **Удержание длинных соединений** | **150 000** одновременных онлайн-соединений | `0` аномальных обрывов |
| **Шторм переподключений 50%** | Восстановление 50 000 разорванных соединений за **40.2 с** | Без каскадных отказов |
| **30-минутный прогон на выносливость** | 10K сообщ./с в течение 30 мин (всего **18,3 млн** сообщений) | `Missing = 0`, запись 1:1 |
| **Смешанная тяжёлая нагрузка** | 150K соед. + 15K/с личных (P99 `228 ms`); 150K соед. + ~50K/с групповой рассылки (P99 `495 ms`) | 0 аномальных обрывов, запись 1:1 |

### 2. RAG и ИИ-ассистент с продакшн-границами

- **Разделение ответственности Java / Python**: Java строго контролирует аутентификацию, доступ к чатам/группам и бизнес-статусы; Python (FastAPI) отвечает за вызовы LLM, поиск и оркестрацию.
- **Гибридный поиск и реранкинг**: **LangGraph** управляет многошаговыми сценариями, **Qdrant** реализует **векторный + ключевой поиск с RRF-слиянием и переранжированием**, возвращая проверяемые цитаты сообщений и сохраняя задачи только после подтверждения человека.
- **Количественная оценка**: офлайн-бенчмарк 4 стратегий поиска по качеству, задержке и стоимости токенов.

### 3. Многоролевой ИИ-аудит безопасности

- С помощью многоролевого воркфлоу в OpenCode (`lead`, `fix-engineer`, `dynamic-tester`) за 6 раундов проверок выявлены, исправлены и повторно верифицированы **29 проблем безопасности** (аутентификация, IDOR, подмена отправителя, харденинг конфигураций).

> **Нужен полный разбор?** Все **17 раундов нагрузочной оптимизации, 29 кейсов безопасности, оценка LangGraph/RAG и методология ИИ-инженерии** подробно изложены в книге [《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》](#book).

---

<a id="architecture"></a>
## Архитектура системы и ключевой код

<p align="center">
  <img src="./assets/readme/architecture.webp" width="100%" alt="Полная архитектура OkIM: клиенты и Go-генератор через Nginx к im-gateway и Netty im-connect, микросервисы Java 21, RocketMQ, хранилища MySQL/MongoDB/Redis и Python LangGraph + Qdrant RAG">
</p>

| Инженерная задача | Решение в OkIM | Код |
| :--- | :--- | :--- |
| **Надёжная доставка и прочтение** | Двойной ID (`clientMsgId` + `msgId`), подтверждения, ретраи, атомарная дедупликация Redis Lua | [Protobuf](./xzll-im-server/im-common/src/main/proto/message_service.proto) · [SDK Core](./xzll-im-flutter-sdk/lib/src/core/xzll_im_client.dart) |
| **Нестабильная сеть и реконнект** | Flutter SDK управляет жизненным циклом соединения, локальной SQLite и очередью отправки | [Flutter SDK](./xzll-im-flutter-sdk/lib/src/) |
| **Маршрутизация и сглаживание пиков** | Консистентное хеширование Nginx + Netty, gRPC между узлами, асинхронный RocketMQ | [Connect](./xzll-im-server/im-connect/) · [Business](./xzll-im-server/im-business/) |
| **Безопасная интеграция ИИ** | Проверка прав в Java + LangGraph/Qdrant в Python/FastAPI | [AI Flows](./xzll-im-ai-service/app/flows/) · [AI Docs](./xzll-im-ai-service/README.md) |
| **Нагрузочные тесты и деплой** | Shell + Docker Compose для 7 Java-сервисов, ИИ и инфраструктуры + Go-тестер | [Deploy](./deploy/) · [Go Stress Test](./xzll-im-server/im-stress-test/) |

---

<a id="book"></a>
## Книга: 《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》

**《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》**  
Tsinghua University Press · **13 глав + Приложение A (296 тыс. иероглифов)** · **Выход ожидается в конце декабря 2026 года**

| Разделы | Практика на основе данного репозитория |
| :--- | :--- |
| **Гл. 1–4 · Анализ и диагностика** | 6 принципов ИИ-инженерии, Skill/Hook/MCP/Subagent/Workflow, карты кода и диагностика с доказательствами |
| **Гл. 5–7 · SDD и кросс-платформа** | OpenSpec, права и прочтение в группах, WebRTC/LiveKit-звонки и полировка Flutter / Vue |
| **Гл. 8–10 · Нагрузка, безопасность, CI/CD** | **17 раундов нагрузочного тестирования**, **ИИ-аудит безопасности (29 исправлений)** и GitLab CI/CD под живым трафиком |
| **Гл. 11–13 · ИИ в продукте и методика** | База LLM/RAG/MCP/Agent, **ассистент LangGraph + Qdrant RAG и оценка**, измерение эффективности |

> Бесплатный репозиторий сопроводительных материалов откроется одновременно с выходом книги.

---

<a id="quickstart"></a>
## Быстрый старт

```bash
git clone --branch v2 https://github.com/598572/OkIM.git
cd OkIM
# Полный запуск на Linux x86_64 (Docker Compose v2, JDK 21, Maven 3.8+, от 8 ГБ ОЗУ)
sudo ./deploy/install.sh --mode docker
```

Зеркало Gitee: `git clone --branch v2 https://gitee.com/xzll-gitee/OkIM.git`

```bash
# Проверка сервисов и единого порта 8090 (HTTP + WS)
sudo docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml ps
curl -X POST http://127.0.0.1:8090/im-auth/verify/code/send \
  -H 'Content-Type: application/json' -d '{"phone":"13800000000"}'

# Сборка Android-клиента (Dart SDK >=3.9.0 <4.0.0)
cd xzll-im-flutter-client && flutter pub get
flutter build apk --dart-define=ENVIRONMENT=dev \
  --dart-define=HOST=192.168.1.100 --dart-define=HTTP_PORT=8090 --dart-define=WS_PORT=8090
```

<details>
<summary><strong>Подключение реальной LLM и эксплуатация</strong></summary>

Задайте `AI_CHAT_PROVIDER=openai_compat`, `AI_CHAT_BASE_URL`, `AI_CHAT_API_KEY` и `AI_CHAT_MODEL` в `deploy/.env` и пересоздайте `okim-ai`. Подробности: [`xzll-im-ai-service/README.md`](./xzll-im-ai-service/README.md) и [`deploy/env.example`](./deploy/env.example).

</details>

---

<a id="source-map"></a>
## Навигация по коду

| Модуль | Назначение | Стек |
| :--- | :--- | :--- |
| [`xzll-im-server`](./xzll-im-server/) | Шлюз, авторизация, соединения, бизнес-логика, соцсеть, админка и Go-тестер | Java 21, Spring Cloud, Netty, gRPC, RocketMQ, MySQL, MongoDB, Redis |
| [`xzll-im-flutter-sdk`](./xzll-im-flutter-sdk/) | Протокол, соединения, локальная SQLite, реконнект и подтверждения | Dart, Protobuf, SQLite |
| [`xzll-im-flutter-client`](./xzll-im-flutter-client/) | Чаты, Моменты, звонки и UI ИИ-ассистента | Flutter, GetX |
| [`xzll-im-console-web`](./xzll-im-console-web/) | Веб-консоль администрирования | Vue 3, Vite, Element Plus |
| [`xzll-im-ai-service`](./xzll-im-ai-service/) | LLM, гибридный поиск, оркестрация и оценка | Python, FastAPI, LangGraph, Qdrant, MongoDB |

> Ранее проект назывался `xzll-im`; история развития описана в [STORY.md](./STORY.md).

---

## Сообщество, вклад и лицензия

- **Технические колонки и обсуждение IM**: Knowledge Planet [**「蝎子莱莱爱打怪·AI与IM学习」**](https://t.zsxq.com/Vvopc) — цикл статей по **распределённой архитектуре IM**, практике ИИ-инженерии и **отдельные ветки для обсуждения IM и вопросов автору**. Публичные статьи также выходят в WeChat (`蝎子莱莱爱打怪`) и на [Juejin](https://juejin.cn/user/1239904847403927/posts). WeChat автора: `h15230853779` (добавьтесь, чтобы также вступить в технический чат).
- **Связанный open-source справочник**: [xzll-allin-ai](https://github.com/598572/xzll-allin-ai) (12 разделов, 150+ практических руководств).
- **Вклад и лицензия**: приветствуются [Issues](https://github.com/598572/OkIM/issues) и [PR](https://github.com/598572/OkIM/pulls). Распространяется по [лицензии OkIM Community Learning](./LICENSE) (бесплатно для некоммерческого обучения и исследований; коммерческое использование требует письменного согласия автора). См. [NOTICE.md](./NOTICE.md).

<details>
<summary>Отсканируйте в WeChat, чтобы присоединиться к Knowledge Planet「蝎子莱莱爱打怪·AI与IM学习」</summary>
<br />
<p align="left">
  <a href="https://t.zsxq.com/Vvopc">
    <img src="./assets/readme/zsxq-qr.jpg" width="180" alt="QR-код Knowledge Planet: 蝎子莱莱爱打怪·AI与IM学习">
  </a>
</p>
</details>
