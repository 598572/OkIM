<p align="center">
<a href="./README.md">简体中文</a> · <a href="./README_EN.md">English</a> · <a href="./README_JA.md">日本語</a> · <a href="./README_AR.md">العربية</a> · Español · <a href="./README_RU.md">Русский</a>
</p>

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM: Sistema distribuido de mensajería instantánea listo para producción con asistente de IA LangGraph/RAG, 150K conexiones persistentes, 22K msg/s y 29 hallazgos de seguridad cerrados">
</p>

<p align="center">
  <a href="https://github.com/598572/OkIM/tree/v2"><img src="https://img.shields.io/badge/Versión%20Libro-v2-0F766E?style=flat-square" alt="Versión del libro v2"></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/Licencia-Aprendizaje%20Comunitario-334155?style=flat-square" alt="Licencia de Aprendizaje Comunitario"></a>
  <img src="https://img.shields.io/badge/Backend-Java%2021%20%7C%20Netty%20%7C%20gRPC-0D9488?style=flat-square" alt="Java 21 Netty gRPC">
  <img src="https://img.shields.io/badge/AI-FastAPI%20%7C%20LangGraph%20%7C%20Qdrant-2563EB?style=flat-square" alt="FastAPI LangGraph Qdrant">
  <img src="https://img.shields.io/badge/Clients-Flutter%20%7C%20Vue%203-475569?style=flat-square" alt="Flutter and Vue 3">
</p>

<p align="center">
  <a href="#showcase">Interfaces</a> ·
  <a href="#benchmarks">Benchmarks y Seguridad</a> ·
  <a href="#architecture">Arquitectura</a> ·
  <a href="#book">Libro Complementario</a> ·
  <a href="#quickstart">Inicio Rápido</a> ·
  <a href="#source-map">Mapa de Código</a> ·
  <a href="https://gitee.com/xzll-gitee/OkIM">Espejo Gitee</a>
</p>

---

**OkIM es un proyecto full-stack distribuido de mensajería instantánea (IM) e ingeniería de IA evolucionado con estándares de producción.** Integra chat 1:1 y grupal de alta concurrencia, feed social tipo Momentos, llamadas de audio/vídeo WebRTC y un **asistente de mensajes con IA sobre LangGraph + Qdrant RAG**, abarcando microservicios Java 21, SDK y app Flutter propios, consola web Vue 3 y servicio de IA en Python.

Este repositorio contiene el código fuente complementario del libro de Tsinghua University Press ***《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》*** (publicación prevista a finales de diciembre de 2026): partiendo de una base existente V1, recorre desarrollo guiado por especificaciones, entrega multiplataforma, 17 rondas de pruebas de carga, auditoría de seguridad multi-rol con IA y despliegue CI/CD hasta la versión abierta `v2`.

---

<a id="showcase"></a>
## Interfaces del Producto

<p align="center">
  <img src="./assets/readme/showcase.webp" width="100%" alt="Interfaces reales de OkIM: lista de conversaciones con no leídos y @menciones, Momentos con comentarios y consola administrativa Vue 3">
</p>

> Capturas reales de pruebas en septiembre de 2026 con cuentas y datos de prueba.

| Dominio | Capacidades Implementadas |
| :--- | :--- |
| **Mensajería y Contactos** | Chat 1:1 y grupal, solicitudes de amistad, retirada y reenvío, confirmaciones de lectura multidispositivo, sincronización offline, no leídos y `@menciones` |
| **Social y Llamadas** | Momentos con cuadrícula de 9 fotos, likes y comentarios anidados, temas, gente cerca y señalización WebRTC / LiveKit |
| **Asistente de IA** | Resúmenes segmentados de chats, preguntas con citas verificables a mensajes originales y extracción de tareas con confirmación humana |
| **Administración y Gobernanza** | Panel analítico, moderación de usuarios/grupos/mensajes, palabras sensibles, reportes, bloqueos y control de tareas de IA |

---

<a id="benchmarks"></a>
## Benchmarks Verificados, Asistente IA y Cierre de Seguridad

### 1. Resultados de Pruebas de Carga (Línea Base Congelada)

> Entorno: ESXi de instancia única (1 `im-connect` + 1 `im-business`, broker RocketMQ único, generador de carga Go en dos nodos, payload de 256 bytes). Resultados válidos bajo estas condiciones.

| Escenario | Métricas Medidas | Estabilidad y Consistencia |
| :--- | :--- | :--- |
| **Alto rendimiento 1:1 (5 min estables)** | **22,000 msg/s** subida · Ack P99 `255 / 231 ms` · Entrega P99 `274 / 253 ms` | Cero pérdidas, persistencia DB 1:1 |
| **Conexiones persistentes** | **150,000** conexiones concurrentes en línea | `0` desconexiones anómalas |
| **Tormenta de reconexión 50%** | 50,000 conexiones recuperadas en **40.2 s** | Recuperación estable sin efecto cascada |
| **Resistencia de 30 minutos** | 10K msg/s durante 30 min (**18.3M** mensajes totales) | `Missing = 0`, persistencia 1:1 |
| **Carga mixta intensiva** | 150K conn + 15K/s 1:1 (P99 `228 ms`); 150K conn + ~50K/s difusión grupal (P99 `495 ms`) | Cero caídas anómalas, persistencia 1:1 |

### 2. RAG y Asistente de IA con Límites de Producción

- **Separación Java / Python**: Java aplica autenticación, permisos de conversación/grupo y estado de negocio; Python (FastAPI) ejecuta modelos, recuperación y flujos asíncronos.
- **Recuperación híbrida y reordenamiento**: **LangGraph** orquesta flujos multipaso y **Qdrant** combina **búsqueda vectorial + palabras clave con fusión RRF**, citando mensajes fuente y exigiendo confirmación humana para guardar tareas.
- **Evaluación cuantitativa**: comparativa offline de 4 estrategias según calidad, latencia y coste de tokens.

### 3. Auditoría de Seguridad Multi-Rol con IA

- Mediante flujos multi-rol en OpenCode (`lead`, `fix-engineer`, `dynamic-tester`), se detectaron, corrigieron y re-verificaron **29 problemas de seguridad** en 6 rondas (autenticación, IDOR, suplantación de mensajes y endurecimiento de configuración).

> **¿Quieres ver el proceso completo?** Las **17 rondas de pruebas de carga, los 29 casos de seguridad corregidos, la evaluación LangGraph/RAG y la metodología completa de ingeniería con IA** se detallan en [《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》](#book).

---

<a id="architecture"></a>
## Arquitectura del Sistema y Puntos Clave del Código

<p align="center">
  <img src="./assets/readme/architecture.webp" width="100%" alt="Arquitectura completa de OkIM: clientes y generador Go a través de Nginx hacia im-gateway y Netty im-connect, microservicios Java 21, RocketMQ, almacenamiento multimodelo y motor Python LangGraph + Qdrant RAG">
</p>

| Reto de Ingeniería | Solución en OkIM | Código |
| :--- | :--- | :--- |
| **Entrega fiable y estado de lectura** | Doble ID (`clientMsgId` + `msgId`), acuses, reintentos y deduplicación atómica Redis Lua | [Protobuf](./xzll-im-server/im-common/src/main/proto/message_service.proto) · [SDK Core](./xzll-im-flutter-sdk/lib/src/core/xzll_im_client.dart) |
| **Red inestable y reconexión** | SDK Flutter con máquina de estados, SQLite local y cola de reenvío automático | [Flutter SDK](./xzll-im-flutter-sdk/lib/src/) |
| **Enrutamiento y control de picos** | Hash consistente en Nginx + Netty, reenvío gRPC entre nodos y RocketMQ asíncrono | [Connect](./xzll-im-server/im-connect/) · [Business](./xzll-im-server/im-business/) |
| **Integración segura de IA** | Validación de permisos en Java + flujos LangGraph/Qdrant en Python/FastAPI | [AI Flows](./xzll-im-ai-service/app/flows/) · [AI Docs](./xzll-im-ai-service/README.md) |
| **Verificación y despliegue rápido** | Shell + Docker Compose para 7 servicios Java, IA y middleware + tester en Go | [Deploy](./deploy/) · [Go Stress Test](./xzll-im-server/im-stress-test/) |

---

<a id="book"></a>
## Libro Complementario: 《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》

**《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》**  
Tsinghua University Press · **13 capítulos + Apéndice A (296,000 caracteres chinos)** · **Previsto para finales de diciembre de 2026**

| Bloques | Prácticas reales documentadas sobre este repositorio |
| :--- | :--- |
| **Cap. 1–4 · Comprensión y evidencia** | 6 principios de ingeniería IA, Skill/Hook/MCP/Subagent/Workflow, mapas de código y auditoría asistida por evidencia |
| **Cap. 5–7 · SDD y entrega multiplataforma** | OpenSpec, permisos/lectura grupal, llamadas WebRTC/LiveKit y pulido continuo de Flutter y Vue |
| **Cap. 8–10 · Carga, seguridad y CI/CD** | **17 rondas de pruebas de carga**, **auditoría de seguridad multi-rol (29 correcciones)** y GitLab CI/CD bajo tráfico continuo |
| **Cap. 11–13 · IA en producto y método** | Fundamentos LLM/RAG/MCP/Agent, **asistente LangGraph + Qdrant RAG y evaluación**, más métricas de productividad |

> El repositorio gratuito de materiales complementarios se abrirá junto con la publicación del libro.

---

<a id="quickstart"></a>
## Inicio Rápido

```bash
git clone --branch v2 https://github.com/598572/OkIM.git
cd OkIM
# Despliegue completo en Linux x86_64 (Docker Compose v2, JDK 21, Maven 3.8+, 8 GB+ RAM)
sudo ./deploy/install.sh --mode docker
```

Espejo Gitee: `git clone --branch v2 https://gitee.com/xzll-gitee/OkIM.git`

```bash
# Comprobar servicios y entrada unificada en puerto 8090 (HTTP + WS)
sudo docker compose -p okim --env-file deploy/.env -f deploy/docker-compose.okim.yml ps
curl -X POST http://127.0.0.1:8090/im-auth/verify/code/send \
  -H 'Content-Type: application/json' -d '{"phone":"13800000000"}'

# Compilar Android App (Dart SDK >=3.9.0 <4.0.0)
cd xzll-im-flutter-client && flutter pub get
flutter build apk --dart-define=ENVIRONMENT=dev \
  --dart-define=HOST=192.168.1.100 --dart-define=HTTP_PORT=8090 --dart-define=WS_PORT=8090
```

<details>
<summary><strong>Conectar un LLM real y gestión operativa</strong></summary>

Configura `AI_CHAT_PROVIDER=openai_compat`, `AI_CHAT_BASE_URL`, `AI_CHAT_API_KEY` y `AI_CHAT_MODEL` en `deploy/.env` y recrea `okim-ai`. Consulta [`xzll-im-ai-service/README.md`](./xzll-im-ai-service/README.md) y [`deploy/env.example`](./deploy/env.example).

</details>

---

<a id="source-map"></a>
## Mapa de Código

| Módulo | Responsabilidades | Tecnologías |
| :--- | :--- | :--- |
| [`xzll-im-server`](./xzll-im-server/) | Gateway, auth, connect, business, social, console, sync y tester Go | Java 21, Spring Cloud, Netty, gRPC, RocketMQ, MySQL, MongoDB, Redis |
| [`xzll-im-flutter-sdk`](./xzll-im-flutter-sdk/) | Protocolo, conexiones, SQLite local, reconexión y acuses | Dart, Protobuf, SQLite |
| [`xzll-im-flutter-client`](./xzll-im-flutter-client/) | Chat, Momentos, llamadas y UI del asistente IA | Flutter, GetX |
| [`xzll-im-console-web`](./xzll-im-console-web/) | Consola de administración y moderación | Vue 3, Vite, Element Plus |
| [`xzll-im-ai-service`](./xzll-im-ai-service/) | Modelos, recuperación híbrida, orquestación y evaluación | Python, FastAPI, LangGraph, Qdrant, MongoDB |

> Antiguamente llamado `xzll-im`; conoce toda la historia en [STORY.md](./STORY.md).

---

## Comunidad, Contribuciones y Licencia

- **Columnas técnicas y debate IM**: Knowledge Planet [**「蝎子莱莱爱打怪·AI与IM学习」**](https://t.zsxq.com/Vvopc) — serie continua de **arquitectura IM distribuida**, ingeniería de IA y **temas dedicados a dudas sobre IM**. Artículos públicos en WeChat (`蝎子莱莱爱打怪`) y [Juejin](https://juejin.cn/user/1239904847403927/posts). WeChat del autor: `h15230853779` (agrégame también para unirte al grupo técnico de discusión).
- **Guía Open-Source Complementaria**: [xzll-allin-ai](https://github.com/598572/xzll-allin-ai) (12 áreas, 150+ guías prácticas).
- **Contribución y Licencia**: [Issues](https://github.com/598572/OkIM/issues) y [PRs](https://github.com/598572/OkIM/pulls) bienvenidos. Publicado bajo la [Licencia de Aprendizaje Comunitario OkIM](./LICENSE) (gratuita para aprendizaje e investigación no comercial; uso comercial sujeto a autorización escrita). Ver [NOTICE.md](./NOTICE.md).

<details>
<summary>Escanea en WeChat para unirte a Knowledge Planet「蝎子莱莱爱打怪·AI与IM学习」</summary>
<br />
<p align="left">
  <a href="https://t.zsxq.com/Vvopc">
    <img src="./assets/readme/zsxq-qr.jpg" width="180" alt="Código QR de Knowledge Planet: 蝎子莱莱爱打怪·AI与IM学习">
  </a>
</p>
</details>
