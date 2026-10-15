<p align="center">
<a href="./README.md">简体中文</a> | <a href="./README_EN.md">English</a> | <a href="./README_JA.md">日本語</a> | <a href="./README_AR.md">العربية</a> | <a href="./README_ES.md">Español</a> | Русский
</p>

<h1 align="center">OkIM</h1>

<p align="center">
Продакшн-система мгновенного обмена сообщениями, построенная с нуля: микросервисы Spring Cloud + полноценный стек на Flutter (SDK / приложение / консоль администратора) + ИИ-ассистент<br>
Исходный код к книге 《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》
</p>

## Версия для книги

В книге существующий проект V1 развивается до V2. Git-тег `v2` фиксирует итоговое состояние V2 на момент завершения книги. Для изучения используйте этот тег или архив исходного кода к книге. Разработка продолжится на основе этой версии в основной ветке, а тег `v2` останется неизменным. Промежуточные версии глав указаны в `repos/branches.md` сопроводительных материалов.

<p align="center">
<a href="https://github.com/598572/OkIM/stargazers"><img src="https://img.shields.io/github/stars/598572/OkIM?style=for-the-badge&logo=github" alt="Stars"></a>
<a href="https://github.com/598572/OkIM/network/members"><img src="https://img.shields.io/github/forks/598572/OkIM?style=for-the-badge&logo=github" alt="Forks"></a>
<a href="./LICENSE"><img src="https://img.shields.io/badge/License-Community%20Learning-blue?style=for-the-badge" alt="License"></a>
<img src="https://img.shields.io/badge/Java-17-orange?style=for-the-badge&logo=openjdk&logoColor=white" alt="Java 17">
<img src="https://img.shields.io/badge/Spring%20Boot-3.x-brightgreen?style=for-the-badge&logo=springboot&logoColor=white" alt="Spring Boot 3">
<img src="https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter 3">
</p>

> О названии: проект изначально назывался XZLL-IM, теперь это **OkIM**. Подкаталоги сохраняют именование `xzll-im-*`, а компоненты в коде (`OkColors` / `OkRadius` / `OkSheet`…) используют префикс Ok.

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM: one command boots a full production-grade IM system; chat mock shows the verified end-to-end flow">
</p>

## ✨ Что умеет

- **Личные и групповые чаты**: отметки о прочтении (в личных — по каждому сообщению, в группах — по «водяному знаку»), роуминг сообщений, офлайн-синхронизация, пересылка обычная и сводная, @упоминания
- **Моменты (лента)**: пересобрано на уровне WeChat — публикация сеткой 3×3, форматирование времени, стена лайков, древовидные комментарии, закреплённая панель комментариев
- **Аудио- и видеозвонки**: сигналинг WebRTC + отказоустойчивость (переподключение после обрыва, конфликт звонков, качество связи)
- **Раздел «Обзор»**: люди рядом (отчёты о геолокации + фильтр по расстоянию), приветствия (принять/отклонить), темы, QR-сканер
- **ИИ-ассистент**: сводки диалогов, трассировка выполнения задач, база знаний RAG — с датасетом для оценки и циклом итераций по итогам независимой проверки
- **Консоль администратора**: полный цикл управления пользователями/группами/контентом
- **Комплекс нагрузочного тестирования**: симуляции Gatling + платформа на Go (оркестрация сценариев, live-панель, архив ledger); смешанный сценарий 100 тыс. онлайн + 15 тыс. параллельных личных чатов
- **Безопасность**: внутренние ключи между сервисами (fail-closed фильтр), исправления IDOR, секреты только через переменные окружения
- **CI/CD**: GitLab-пайплайн «push = деплой» (validate → test → build → deploy, вся цепочка ~10 минут)

## 🏆 Технические highlights

> «Обманчивость» мессенджеров в том, что кажется, будто их может написать каждый; разрыв между демо и продакшн-системой может быть больше, чем между Java и JavaScript. Эта таблица — результат двух лет шрамов.

| Проблема | В чём сложность | Решение |
|---|---|---|
| Нулевая потеря сообщений | Скачки сети, перезапуск сервера или падение клиента теряют сообщения на любом участке | Очередь отложенных повторов на Redis ZSet + резервное хранение в RocketMQ; прогрессивные повторы 5s→30s→300s |
| Без дубликатов | Повторы, ретрансмиссии и переподключения создают копии | Двойной ID: `clientMsgId` (UUID) дедуплицирует на клиенте + `msgId` (snowflake) упорядочивает на сервере |
| Шторм отметок о прочтении | ACK на каждое сообщение забивают канал | Механизм «водяного знака»: отправляется один `lastReadMsgId`, сервер отмечает всё сразу |
| Переподключение | Мобильная сеть скачет между Wi-Fi и 4G, терять сообщения нельзя | Переподключение с экспоненциальной задержкой (1s→30s) + автоочистка очереди `_pendingSends` |
| Накладные расходы протокола | JSON громоздок и медленно парсится — узкое место при высокой частоте | Конверт Protobuf + оптимизация полей `fixed64`/`bytes`; chatId вычисляется, а не передаётся |
| Доставка между узлами | Отправитель и получатель на разных узлах подключения | Трёхуровневая маршрутизация: локальный push → пересылка через gRPC → офлайн push-pull |
| Групповая рассылка | Одно сообщение должно дойти до 500 участников | Широковещательное потребление RocketMQ; каждый im-connect пушит только своим локальным подключениям, хранение одной копии |

## 📂 Структура репозитория

| Каталог | Описание | Основные технологии |
|---|---|---|
| `xzll-im-server` | Сервер: gateway / auth / business / connection / social / console + модули нагрузочного тестирования | Java 17, Spring Boot 3, Spring Cloud, Netty, RocketMQ, MySQL, MongoDB, Redis, Nacos |
| `xzll-im-flutter-sdk` | Flutter IM SDK (протокол, управление соединениями, локальное хранилище, отметки о прочтении) | Dart, protobuf, sqflite |
| `xzll-im-flutter-client` | Клиентское приложение Flutter (чаты, моменты, звонки, ИИ-ассистент) | Flutter 3, GetX |
| `xzll-im-console-web` | Фронтенд консоли администратора | Vue 3, Vite |
| `xzll-im-ai-service` | Сервис ИИ (очередь задач ассистента, RAG, доступ к моделям) | Python, FastAPI, MongoDB |

## 🏛️ Архитектура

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

## 🚀 Быстрый старт

> 一键部署脚本已就绪（beta）——`sudo ./deploy/install.sh`（Docker / systemd 双模式，说明见中文或英文 README）。

```bash
git clone --branch v2 https://github.com/598572/OkIM && cd OkIM
sudo ./deploy/install.sh
```
bash
# 1. Сервер (сначала подготовьте .env: Nacos/Redis/Mongo/внутренние ключи — см. compose-файлы)
cd xzll-im-server
docker compose up -d

# 2. Сервис ИИ
cd xzll-im-ai-service
cp .env.example .env   # укажите конфигурацию модели

# 3. Клиент
cd xzll-im-flutter-client
flutter run
```

## 🗺️ Дорожная карта

- [x] консолидация в monorepo + README на шести языках
- [x] развёртывание одной командой `deploy/install.sh` (режимы Docker / systemd)
- [x] полная проверка на реальном Linux-хосте (регистрация / вход / друзья / сообщение с реального устройства ✓)
- [ ] скриншоты с устройств и демо-GIF
- [ ] uniapp SDK
- [ ] полная английская документация

## 📜 История

Старт — май 2024, полтора года ручного кодинга; в 2025 проект затих в фазе «готово — и что дальше?»; в начале 2026 проект перешёл к сотрудничеству с ИИ и, параллельно с книгой, был перестроен в микросервисы + ИИ-ассистент; в октябре 2026 завершена рукопись и предоставлен сопроводительный код OkIM. **Полная история: [STORY.md](./STORY.md)** (на китайском).

## 🤝 Участие в разработке

Issues и PR приветствуются. Перед отправкой убедитесь, что проходят `flutter analyze` / `mvn test`; для изменений архитектуры или протокола сначала откройте issue.

## ⭐ История звёзд

[![Star History Chart](https://api.star-history.com/svg?repos=598572/OkIM&type=Date)](https://star-history.com/#598572/OkIM&Date)

## 📮 Сообщество и материалы

- 💬 **Официальный аккаунт WeChat**: 蝎子莱莱爱打怪
- 📝 **Технические статьи**: [Juejin (掘金)](https://juejin.cn/user/1239904847403927/posts) (серия глубоких разборов IM + практика работы с ИИ, на китайском)
- 📖 **Книга-компаньон** (Издательство Университета Цинхуа, на китайском): 13 глав — от проектирования протоколов до чатов, аудио/видео, аудита безопасности, нагрузочного тестирования и ИИ-ассистента

## 📄 Лицензия

Проект распространяется по учебной лицензии сообщества OkIM: бесплатно для некоммерческого обучения, преподавания, исследований и экспериментов. Коммерческое использование охватываемых материалов требует предварительного письменного разрешения. Условия приведены в LICENSE, сведения о сторонних материалах — в NOTICE.md. Контакт: WeChat h15230853779.
