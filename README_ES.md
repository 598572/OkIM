[简体中文](./README.md) | [English](./README_EN.md) | [日本語](./README_JA.md) | [العربية](./README_AR.md) | Español | [Русский](./README_RU.md)

# OkIM

> Un sistema de mensajería instantánea listo para producción, construido desde cero: microservicios Spring Cloud + stack completo en Flutter (SDK / app / consola de administración) + asistente de IA.
> Este repositorio contiene el código de los 12 capítulos del libro homónimo (Editorial de la Universidad de Tsinghua, en preparación).

[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](./LICENSE)
![Java](https://img.shields.io/badge/Java-17-orange)
![Spring Boot](https://img.shields.io/badge/Spring%20Boot-3.x-brightgreen)
![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B)

> Sobre el nombre: el proyecto se llamaba XZLL-IM y ahora es **OkIM**. Los subdirectorios conservan el nombrado `xzll-im-*` y los componentes del código (`OkColors` / `OkRadius` / `OkSheet`…) mantienen el prefijo Ok.

## Qué hace

- **Chat 1:1 y grupal**: confirmaciones de lectura (mensaje a mensaje en 1:1, marca de agua en grupos), itinerancia de mensajes, sincronización offline, reenvío simple y combinado, menciones @
- **Momentos**: reconstruido al nivel de WeChat — publicación en cuadrícula de 3×3, formato de tiempo, muro de likes, comentarios por hilos, barra de comentarios fija
- **Llamadas de voz y vídeo**: señalización WebRTC + robustez (reconexión tras cortes de red, conflicto de llamadas, calidad de llamada)
- **Descubrir**: gente cerca (reporte de ubicación + filtro por distancia), saludos (aceptar/rechazar), temas, escáner QR
- **Asistente de IA**: resúmenes de conversación, trazas de ejecución de tareas, base de conocimiento RAG — con dataset de evaluación e iteración basada en revisión independiente
- **Consola de administración**: gobernanza completa de usuarios/grupos/contenidos
- **Suite de pruebas de carga**: simulaciones Gatling + plataforma en Go (orquestación de escenarios, panel en vivo, archivo ledger); escenario mixto de 100k conectados + 15K chats 1:1 simultáneos
- **Seguridad**: claves internas entre servicios (filtro fail-closed), corrección de IDOR, secretos únicamente por variables de entorno
- **CI/CD**: pipeline de GitLab con despliegue al hacer push (validate → test → build → deploy, cadena completa en ~10 minutos)

## Estructura del repositorio

| Directorio | Descripción | Tecnologías principales |
|---|---|---|
| `xzll-im-server` | Servidor: gateway / auth / business / connection / social / console + módulos de pruebas de carga | Java 17, Spring Boot 3, Spring Cloud, Netty, RocketMQ, MySQL, MongoDB, Redis, Nacos |
| `xzll-im-flutter-sdk` | SDK de IM para Flutter (protocolo, gestión de conexiones, almacenamiento local, confirmaciones de lectura) | Dart, protobuf, sqflite |
| `xzll-im-flutter-client` | App cliente Flutter (chat, momentos, llamadas, asistente de IA) | Flutter 3, GetX |
| `xzll-im-console-web` | Frontend de la consola de administración | Vue 3, Vite |
| `xzll-im-ai-service` | Servicio de IA (cola de tareas del asistente, RAG, acceso a modelos) | Python, FastAPI, MongoDB |

## Arquitectura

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

## Inicio rápido

> El script de despliegue todo-en-uno está en preparación; por ahora, despliega por subdirectorio.

```bash
# 1. Servidor (prepara antes el .env: Nacos/Redis/Mongo/claves internas — ver los compose)
cd xzll-im-server
docker compose up -d

# 2. Servicio de IA
cd xzll-im-ai-service
cp .env.example .env   # introduce la configuración del modelo

# 3. Cliente
cd xzll-im-flutter-client
flutter run
```

## Historia

Comenzó en mayo de 2024, programado a mano durante año y medio; en 2025 el proyecto calló en una fase de «está terminado, ¿y ahora qué?»; a comienzos de 2026 abrazó la colaboración con IA y, mientras se escribía el libro, se reconstruyó como microservicios + asistente de IA; en octubre de 2026 se completaron los 12 capítulos y se cumplió la promesa de volver a abrir el código. **Historia completa: [STORY.md](./STORY.md)** (en chino).

## Recursos

- 📖 **Libro complementario** (Editorial de la Universidad de Tsinghua, en preparación, en chino): 12 capítulos sobre diseño de protocolos, chat 1:1 y grupal, audio/vídeo, auditoría de seguridad, pruebas de carga y el asistente de IA
- 💬 **Cuenta oficial de WeChat**: 蝎子莱莱爱打怪

## Licencia

[Apache-2.0](./LICENSE). Para licencias comerciales, despliegue privado y soporte técnico, contacta a través de la cuenta oficial de WeChat.
