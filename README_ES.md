<p align="center">
<a href="./README.md">简体中文</a> | <a href="./README_EN.md">English</a> | <a href="./README_JA.md">日本語</a> | <a href="./README_AR.md">العربية</a> | Español | <a href="./README_RU.md">Русский</a>
</p>

<h1 align="center">OkIM</h1>

<p align="center">
Un sistema de mensajería instantánea listo para producción, construido desde cero: microservicios Spring Cloud + stack completo en Flutter (SDK / app / consola de administración) + asistente de IA<br>
Código fuente complementario de 《驾驭存量项目：Claude Code+OpenCode实现AI全链路开发》
</p>

## Versión del libro

El libro desarrolla un proyecto V1 existente hasta V2. La etiqueta Git `v2` conserva el estado final al completar el libro. Utilice esta etiqueta o el archivo de código complementario. El desarrollo continuará desde esta versión en la rama predeterminada, manteniendo fija la etiqueta `v2`. Para versiones intermedias, consulte `repos/branches.md` en los materiales complementarios.

<p align="center">
<a href="https://github.com/598572/OkIM/stargazers"><img src="https://img.shields.io/github/stars/598572/OkIM?style=for-the-badge&logo=github" alt="Stars"></a>
<a href="https://github.com/598572/OkIM/network/members"><img src="https://img.shields.io/github/forks/598572/OkIM?style=for-the-badge&logo=github" alt="Forks"></a>
<a href="./LICENSE"><img src="https://img.shields.io/badge/License-Community%20Learning-blue?style=for-the-badge" alt="License"></a>
<img src="https://img.shields.io/badge/Java-17-orange?style=for-the-badge&logo=openjdk&logoColor=white" alt="Java 17">
<img src="https://img.shields.io/badge/Spring%20Boot-3.x-brightgreen?style=for-the-badge&logo=springboot&logoColor=white" alt="Spring Boot 3">
<img src="https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter 3">
</p>

> Sobre el nombre: el proyecto se llamaba XZLL-IM y ahora es **OkIM**. Los subdirectorios conservan el nombrado `xzll-im-*` y los componentes del código (`OkColors` / `OkRadius` / `OkSheet`…) mantienen el prefijo Ok.

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="OkIM: one command boots a full production-grade IM system; chat mock shows the verified end-to-end flow">
</p>

## ✨ Qué hace

- **Chat 1:1 y grupal**: confirmaciones de lectura (mensaje a mensaje en 1:1, marca de agua en grupos), itinerancia de mensajes, sincronización offline, reenvío simple y combinado, menciones @
- **Momentos**: reconstruido al nivel de WeChat — publicación en cuadrícula de 3×3, formato de tiempo, muro de likes, comentarios por hilos, barra de comentarios fija
- **Llamadas de voz y vídeo**: señalización WebRTC + robustez (reconexión tras cortes de red, conflicto de llamadas, calidad de llamada)
- **Descubrir**: gente cerca (reporte de ubicación + filtro por distancia), saludos (aceptar/rechazar), temas, escáner QR
- **Asistente de IA**: resúmenes de conversación, trazas de ejecución de tareas, base de conocimiento RAG — con dataset de evaluación e iteración basada en revisión independiente
- **Consola de administración**: gobernanza completa de usuarios/grupos/contenidos
- **Suite de pruebas de carga**: simulaciones Gatling + plataforma en Go (orquestación de escenarios, panel en vivo, archivo ledger); escenario mixto de 100k conectados + 15K chats 1:1 simultáneos
- **Seguridad**: claves internas entre servicios (filtro fail-closed), corrección de IDOR, secretos únicamente por variables de entorno
- **CI/CD**: pipeline de GitLab con despliegue al hacer push (validate → test → build → deploy, cadena completa en ~10 minutos)

## 🏆 Puntos técnicos destacados

> El «engaño» de la mensajería instantánea es que parece que cualquiera puede escribir una; la distancia entre una demo y un sistema de producción puede ser mayor que la que hay entre Java y JavaScript. Esta tabla costó dos años de cicatrices de combate.

| Problema | Por qué es difícil | Solución |
|---|---|---|
| Cero pérdida de mensajes | Un giro de red, reinicio o cuelgue puede perder mensajes en cualquier salto | Cola de reintentos diferidos en Redis ZSet + respaldo persistente en RocketMQ; reintentos progresivos 5s→30s→300s |
| Sin duplicados | Reintentos, retransmisiones y reconexiones crean copias | Doble ID: `clientMsgId` (UUID) deduplica en el cliente + `msgId` (snowflake) ordena en el servidor |
| Tormenta de confirmaciones de lectura | Los ACK mensaje a mensaje saturan el ancho de banda | Mecanismo de marca de agua: un solo `lastReadMsgId` y el servidor marca todo en lote |
| Reconexión | La red móvil alterna entre Wi-Fi y 4G sin permitirse pérdida | Reconexión con backoff exponencial (1s→30s) + cola pendiente `_pendingSends` vaciada automáticamente |
| Sobrecoste del protocolo | JSON es pesado y lento de parsear, un cuello de botella a alta frecuencia | Patrón sobre de Protobuf + optimización de campos `fixed64`/`bytes`; chatId calculado, nunca transmitido |
| Entrega entre nodos | Emisor y receptor en nodos de conexión distintos | Enrutado de tres niveles: push local → reenvío gRPC → push-pull offline |
| Difusión grupal | Un mensaje debe llegar a los 500 miembros del grupo | Consumo en difusión de RocketMQ; cada im-connect solo empuja a sus conectados locales, con almacenamiento de lectura única |

## 📂 Estructura del repositorio

| Directorio | Descripción | Tecnologías principales |
|---|---|---|
| `xzll-im-server` | Servidor: gateway / auth / business / connection / social / console + módulos de pruebas de carga | Java 17, Spring Boot 3, Spring Cloud, Netty, RocketMQ, MySQL, MongoDB, Redis, Nacos |
| `xzll-im-flutter-sdk` | SDK de IM para Flutter (protocolo, gestión de conexiones, almacenamiento local, confirmaciones de lectura) | Dart, protobuf, sqflite |
| `xzll-im-flutter-client` | App cliente Flutter (chat, momentos, llamadas, asistente de IA) | Flutter 3, GetX |
| `xzll-im-console-web` | Frontend de la consola de administración | Vue 3, Vite |
| `xzll-im-ai-service` | Servicio de IA (cola de tareas del asistente, RAG, acceso a modelos) | Python, FastAPI, MongoDB |

## 🏛️ Arquitectura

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

## 🚀 Inicio rápido

> 一键部署脚本已就绪（beta）——`sudo ./deploy/install.sh`（Docker / systemd 双模式，说明见中文或英文 README）。

```bash
git clone --branch v2 https://github.com/598572/OkIM && cd OkIM
sudo ./deploy/install.sh
```
bash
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

## 🗺️ Hoja de ruta

- [x] consolidación en monorepo + README en seis idiomas
- [x] despliegue con un comando `deploy/install.sh` (modos Docker / systemd)
- [x] verificación de cadena completa en un host Linux (registro / login / amigos / mensaje desde dispositivo real ✓)
- [ ] capturas de pantalla reales y GIFs de demostración
- [ ] uniapp SDK
- [ ] documentación completa en inglés

## 📜 Historia

Comenzó en mayo de 2024, programado a mano durante año y medio; en 2025 el proyecto calló en una fase de «está terminado, ¿y ahora qué?»; a comienzos de 2026 abrazó la colaboración con IA y, mientras se escribía el libro, se reconstruyó como microservicios + asistente de IA; en octubre de 2026 se completó el manuscrito y se proporcionó el código complementario como OkIM. **Historia completa: [STORY.md](./STORY.md)** (en chino).

## 🤝 Contribuir

Issues y PRs son bienvenidos. Asegúrate de que `flutter analyze` / `mvn test` pasen antes de enviar; para cambios de arquitectura o protocolo, abre primero un issue.

## ⭐ Historial de estrellas

[![Star History Chart](https://api.star-history.com/svg?repos=598572/OkIM&type=Date)](https://star-history.com/#598572/OkIM&Date)

## 📮 Comunidad y recursos

- 💬 **Cuenta oficial de WeChat**: 蝎子莱莱爱打怪
- 📝 **Artículos técnicos**: [Juejin (掘金)](https://juejin.cn/user/1239904847403927/posts) (serie de deep-dives de IM + prácticas de colaboración con IA, en chino)
- 📖 **Libro complementario** (Editorial de la Universidad de Tsinghua, en chino): 13 capítulos desde el diseño de protocolos hasta chats, audio/vídeo, auditoría de seguridad, pruebas de carga y el asistente de IA

## 📄 Licencia

Este proyecto utiliza la licencia de aprendizaje comunitario de OkIM: uso gratuito para aprendizaje, enseñanza, investigación y experimentos no comerciales. El uso comercial del material cubierto requiere autorización previa por escrito. Consulte LICENSE y NOTICE.md para los materiales de terceros. Contacto: WeChat h15230853779.
