# GameForge API Contract (v1)

All REST and WebSocket JSON payloads use **camelCase** field names identically across the Go backend and Flutter clients.
Timestamps are formatted as RFC 3339 strings in UTC (e.g. `2026-12-21T18:00:00Z`).
Array fields are always returned as `[]` (never `null`), and map fields as `{}`.

## Base URL & Authentication

- Default base URL: `http://localhost:8080`
- API prefix: `/api/v1`
- Authentication: HS256 JWT issued by `/api/v1/auth/login` or `/api/v1/auth/register`.
  - REST endpoints: `Authorization: Bearer <token>` header.
  - WebSocket console endpoint: `?token=<jwt>` query parameter (or `Authorization: Bearer <token>` header).
- Seeded demo account (created on startup if absent):
  - Email: `demo@gameforge.app`
  - Password: `demo1234`
  - Display Name: `Demo Admin`
- Seeded local host node: `host_local` (`isLocal: true`).
- Error format:
  ```json
  { "error": "Human-readable message" }
  ```

---

## Core Object Shapes

### User
```json
{
  "id": "usr_...",
  "email": "demo@gameforge.app",
  "displayName": "Demo Admin",
  "createdAt": "2026-12-21T18:00:00Z"
}
```

### HostNode
```json
{
  "id": "host_local",
  "name": "Local Host",
  "baseUrl": "http://127.0.0.1:8080",
  "apiKey": "",
  "region": "local",
  "tags": ["local"],
  "isLocal": true,
  "status": "online",
  "latencyMs": 1,
  "dockerAvailable": true,
  "createdAt": "2026-12-21T18:00:00Z"
}
```
- `status`: `"online" | "offline" | "unknown"`

### ConfigFieldSpec
```json
{
  "key": "DIFFICULTY",
  "label": "Difficulty",
  "type": "select",
  "defaultValue": "normal",
  "options": ["peaceful", "easy", "normal", "hard"],
  "description": "World combat difficulty"
}
```
- `type`: `"string" | "int" | "bool" | "select"`

### GameTemplate
```json
{
  "id": "minecraft-java",
  "name": "Minecraft Java Edition",
  "category": "sandbox",
  "description": "...",
  "iconKey": "minecraft_java",
  "dockerImage": "itzg/minecraft-server",
  "defaultTag": "latest",
  "defaultPort": 25565,
  "protocol": "tcp",
  "minMemoryMb": 1024,
  "recommendedMemoryMb": 4096,
  "defaultMaxPlayers": 20,
  "supportsRcon": true,
  "supportsWhitelist": true,
  "configFields": [],
  "defaultEnv": {},
  "defaultProperties": {}
}
```
- `category`: `"sandbox" | "survival" | "factory" | "custom" | "lan"`
- `protocol`: `"tcp" | "udp" | "tcp+udp" | "ws"`
- Included templates (8 total):
  1. `minecraft-java` — `itzg/minecraft-server`, TCP 25565, `sandbox`
  2. `minecraft-bedrock` — `itzg/minecraft-bedrock-server`, UDP 19132, `sandbox`
  3. `palworld` — `thijsvanloef/palworld-server-docker`, UDP 8211, `survival`
  4. `terraria` — `ryshe/terraria`, TCP 7777, `sandbox`
  5. `valheim` — `lloesche/valheim-server`, UDP 2456, `survival`
  6. `factorio` — `factoriotools/factorio`, UDP 34197, `factory`
  7. `custom-docker` — custom Docker image/tag/ports/env/volumes/startupCommand, `custom`
  8. `lan-room` — built-in lightweight WebSocket/HTTP multiplayer room server, `ws`, `lan`

### AutoSleepConfig
```json
{
  "enabled": false,
  "idleMinutes": 15,
  "scheduleEnabled": false,
  "sleepStartHour": 2,
  "sleepEndHour": 7
}
```

### ServerConfig
```json
{
  "properties": {},
  "envVars": {},
  "volumeMounts": [],
  "startupCommand": "",
  "whitelistEnabled": false,
  "whitelist": [],
  "autoSleep": {
    "enabled": false,
    "idleMinutes": 15,
    "scheduleEnabled": false,
    "sleepStartHour": 2,
    "sleepEndHour": 7
  }
}
```

### GameServer
```json
{
  "id": "srv_...",
  "name": "Survival SMP",
  "templateId": "minecraft-java",
  "templateName": "Minecraft Java Edition",
  "category": "sandbox",
  "hostId": "host_local",
  "status": "stopped",
  "runtimeType": "mock",
  "containerId": "",
  "connectAddress": "127.0.0.1:25565",
  "port": 25565,
  "protocol": "tcp",
  "dockerImage": "itzg/minecraft-server",
  "dockerTag": "latest",
  "maxPlayers": 20,
  "onlinePlayers": 0,
  "memoryLimitMb": 4096,
  "cpuLimitCores": 2,
  "cpuPercent": 0,
  "memoryUsedMb": 0,
  "config": {},
  "lastActivityAt": "2026-12-21T18:00:00Z",
  "createdAt": "2026-12-21T18:00:00Z",
  "updatedAt": "2026-12-21T18:00:00Z"
}
```
- `status`: `"stopped" | "starting" | "running" | "stopping" | "sleeping" | "error"`
- `runtimeType`: `"docker" | "mock" | "room"`

### MetricsPoint
```json
{
  "timestamp": "2026-12-21T18:00:00Z",
  "cpuPercent": 14.5,
  "memoryUsedMb": 1420.2,
  "memoryLimitMb": 4096,
  "onlinePlayers": 2,
  "tps": 20.0
}
```

### OnlinePlayer
```json
{
  "name": "Steve",
  "uuid": "550e8400-e29b-41d4-a716-446655440000",
  "joinedAt": "2026-12-21T18:00:00Z",
  "pingMs": 32,
  "isOp": false
}
```

### ConsoleLogEntry
```json
{
  "id": "log_...",
  "timestamp": "2026-12-21T18:00:00Z",
  "level": "info",
  "message": "Done (2.14s)! For help, type \"help\""
}
```
- `level`: `"info" | "warn" | "error" | "cmd" | "system"`

### BackupRecord
```json
{
  "id": "bkp_...",
  "serverId": "srv_...",
  "label": "pre-update",
  "sizeBytes": 4096,
  "createdAt": "2026-12-21T18:00:00Z",
  "filePath": "data/backups/srv_.../bkp_....tar.gz"
}
```

### RoomPlayer & RoomMessage
```json
{
  "id": "ply_...",
  "name": "Alice",
  "isHost": true,
  "isReady": false,
  "joinedAt": "2026-12-21T18:00:00Z"
}
```
```json
{
  "id": "msg_...",
  "sender": "Alice",
  "text": "Ready!",
  "timestamp": "2026-12-21T18:00:00Z",
  "type": "chat"
}
```
- `RoomMessage.type`: `"chat" | "system" | "event"`

---

## Endpoints

### Health & Auth

| Method | Path | Auth | Response |
| --- | --- | --- | --- |
| `GET` | `/api/v1/health` | Public | `200`: `{status, version, runtimeMode, dockerAvailable, hostname, os, arch, totalMemoryMb, cpuCores, activeServers}` |
| `POST` | `/api/v1/auth/register` | Public | Body: `{email, password, displayName}` -> `201`: `{token, user}` |
| `POST` | `/api/v1/auth/login` | Public | Body: `{email, password}` -> `200`: `{token, user}` |
| `GET` | `/api/v1/auth/me` | Bearer | `200`: `{user}` |

### Hosts

| Method | Path | Auth | Response |
| --- | --- | --- | --- |
| `GET` | `/api/v1/hosts` | Bearer | `200`: `{hosts: HostNode[]}` |
| `POST` | `/api/v1/hosts` | Bearer | Body: `{name, baseUrl, apiKey?, region?, tags?}` -> `201`: `{host}` |
| `PUT` | `/api/v1/hosts/{id}` | Bearer | Body: `{name?, baseUrl?, apiKey?, region?, tags?}` -> `200`: `{host}` |
| `DELETE` | `/api/v1/hosts/{id}` | Bearer | `204 No Content` (local host cannot be deleted) |
| `POST` | `/api/v1/hosts/{id}/ping` | Bearer | `200`: `{reachable, latencyMs, runtimeMode, dockerAvailable, error?}` |

### Templates

| Method | Path | Auth | Response |
| --- | --- | --- | --- |
| `GET` | `/api/v1/templates` | Public | `200`: `{templates: GameTemplate[]}` |

### Game Servers

| Method | Path | Auth | Response |
| --- | --- | --- | --- |
| `GET` | `/api/v1/servers` | Bearer | Optional `?hostId=&status=&templateId=` -> `200`: `{servers: GameServer[]}` |
| `POST` | `/api/v1/servers` | Bearer | Body: `{name, templateId, hostId?, port?, maxPlayers, memoryLimitMb, cpuLimitCores, dockerImage?, dockerTag?, envVars?, properties?, volumeMounts?, startupCommand?, autoSleep?}` -> `201`: `{server}` (`dockerImage` required for `custom-docker`) |
| `GET` | `/api/v1/servers/{id}` | Bearer | `200`: `{server}` |
| `DELETE` | `/api/v1/servers/{id}` | Bearer | `204 No Content` |
| `POST` | `/api/v1/servers/{id}/start` | Bearer | `200`: `{server}` |
| `POST` | `/api/v1/servers/{id}/stop` | Bearer | `200`: `{server}` |
| `POST` | `/api/v1/servers/{id}/restart` | Bearer | `200`: `{server}` |
| `GET` | `/api/v1/servers/{id}/metrics` | Bearer | `200`: `{current: MetricsPoint, history: MetricsPoint[], players: OnlinePlayer[]}` |
| `GET` | `/api/v1/servers/{id}/logs` | Bearer | Query `?tail=100` -> `200`: `{logs: ConsoleLogEntry[]}` |
| `POST` | `/api/v1/servers/{id}/command` | Bearer | Body: `{command}` -> `200`: `{output, timestamp}` |
| `GET` | `/api/v1/servers/{id}/config` | Bearer | `200`: `{config: ServerConfig}` |
| `PUT` | `/api/v1/servers/{id}/config` | Bearer | Body: partial `ServerConfig` -> `200`: `{config, server}`. Only fields present in the body are updated; omitted (or `null`) fields keep their current value. A present field replaces the stored value as a whole (`properties`, `envVars`, `volumeMounts`, `whitelist` are replaced, not merged; send `{}`/`[]`/`""`/`false` to clear). `autoSleep` is updated per sub-field. |
| `GET` | `/api/v1/servers/{id}/backups` | Bearer | `200`: `{backups: BackupRecord[]}` |
| `POST` | `/api/v1/servers/{id}/backups` | Bearer | Body: `{label?}` -> `201`: `{backup}` |
| `POST` | `/api/v1/servers/{id}/backups/{backupId}/restore` | Bearer | `200`: `{server, message}` |
| `DELETE` | `/api/v1/servers/{id}/backups/{backupId}` | Bearer | `204 No Content` |

### WebSocket Console

- `WS /api/v1/servers/{id}/console?token=<jwt>`
- Server -> Client JSON frames:
  - `{ "type": "log", "entry": ConsoleLogEntry }`
  - `{ "type": "metrics", "data": MetricsPoint, "players": OnlinePlayer[] }`
  - `{ "type": "status", "status": "running" }`
- Client -> Server JSON frames:
  - `{ "type": "command", "command": "list" }`

### LAN Multiplayer Rooms

- `GET /api/v1/rooms/{serverId}` (accessible to authenticated users and LAN room guests)
  - `200`: `{roomCode, serverName, hostAddress, players: RoomPlayer[], state, messages: RoomMessage[]}`
- `WS /api/v1/rooms/{serverId}/ws?player=<name>` (open to room participants)
  - Client -> Server JSON frames:
    - `{ "type": "chat", "text": "hello" }`
    - `{ "type": "ready", "ready": true }` (omitting `ready` toggles)
    - `{ "type": "start" }`
    - `{ "type": "reset" }`
    - `{ "type": "ping" }`
  - Server -> Client JSON frames:
    - `{ "type": "snapshot", "roomCode", "serverName", "hostAddress", "state", "players", "messages" }`
    - `{ "type": "join", "player", "players", "message" }`
    - `{ "type": "leave", "player", "players", "message" }`
    - `{ "type": "chat", "message" }`
    - `{ "type": "ready", "player", "players" }`
    - `{ "type": "start", "state", "message", "players" }`
    - `{ "type": "event", "state", "message", "players" }`
    - `{ "type": "pong" }`

---

## Reverse Tunnel Relay (External Access for Android / LAN)

Allows Android devices (including 4G/5G/CGNAT networks) and home PCs to expose local game servers through outbound WebSocket tunneling without manual router port forwarding.

- `WS /api/v1/tunnel/register` (agent registration)
  - Agent sends initial JSON frame: `{ "type": "register", "serverName": "...", "protocol": "ws|tcp|udp|mc-java", "localPort": 19135, "roomCode": "AB12CD", "enableTcp": true }`
  - Relay responds: `{ "type": "registered", "tunnel": TunnelInfo }`
  - `TunnelInfo`: `{ tunnelId, serverName, protocol, localPort, roomCode, publicWsUrl, publicHttpUrl, publicTcpAddr, publicTcpPort, connectedClients, bytesIn, bytesOut, createdAt }`
  - Relay forwards: `http_req`/`http_res`, `ws_open`/`ws_data`/`ws_close`, `tcp_open`/`tcp_data` (base64)/`tcp_close`, `ping`/`pong`.
- `GET /api/v1/tunnels` -> `200`: `{ "tunnels": TunnelInfo[] }`
- `GET /t/{tunnelId}/info` -> proxied HTTP response from agent's `http://127.0.0.1:<localPort>/info`
- `GET /t/{tunnelId}/health` -> proxied HTTP response from agent's `http://127.0.0.1:<localPort>/health`
- `WS /t/{tunnelId}/ws?player=<name>` -> proxied WebSocket stream to agent's `ws://127.0.0.1:<localPort>/ws?player=<name>`

---

## Auto-Sleep Rules

The background monitor ticks every 3 seconds and keeps a 60-point metrics ring buffer per server:
- When `status == "running"` and `onlinePlayers > 0`, `lastActivityAt` is refreshed.
- When `autoSleep.enabled == true`, `status == "running"`, `onlinePlayers == 0`, `idleMinutes > 0`, and `now - lastActivityAt >= idleMinutes`, the server is stopped and transitioned to `"sleeping"`.
- When `autoSleep.scheduleEnabled == true`, `status == "running"`, `onlinePlayers == 0`, and `now.Hour()` falls within `[sleepStartHour, sleepEndHour)` (supports overnight wrap such as `23` to `7`; equal start and end is a no-op), the server is stopped and transitioned to `"sleeping"`.
- Starting a sleeping server sets `status = "running"` and resets `lastActivityAt`.

---

## Environment Variables

| Variable | Default | Description |
| --- | --- | --- |
| `PORT` | `8080` | HTTP/WebSocket listen port |
| `DATA_DIR` | `./data` | Directory for `state.json`, server data, and `.tar.gz` backups |
| `JWT_SECRET` | auto-generated (persisted in `DATA_DIR/jwt.secret`) | HS256 signing secret |
| `RUNTIME_MODE` | `auto` | `auto` (uses Docker if socket ping succeeds, else mock), `docker`, or `mock` |
| `PUBLIC_HOST` | `127.0.0.1` | Hostname/IP used in generated `connectAddress` and tunnel URLs |
| `PUBLIC_SCHEME` | `http` | `http` or `https` used when constructing public tunnel URLs (`ws`/`wss`) |
| `TUNNEL_PORT_MIN` | `0` | Optional min TCP port allocated for reverse tunnel TCP forwarding (`0` = ephemeral) |
| `TUNNEL_PORT_MAX` | `0` | Optional max TCP port allocated for reverse tunnel TCP forwarding (`0` = ephemeral) |
| `DOCKER_SOCK` | `/var/run/docker.sock` | Unix socket path for unversioned Docker Engine HTTP API calls |
| `SEED_SAMPLE_SERVERS` | `false` | Optional sample servers seeded on an empty store when `true` |
| `WEB_DIR` | `""` | Optional path to built Flutter Web bundle for single-origin SPA serving |
