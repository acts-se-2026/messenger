# Untitled Messenger

A secure, end-to-end encrypted messenger consisting of two parts:

- **`backend/`** — an ASP.NET Core (.NET 10) Web API with PostgreSQL persistence, real-time delivery over SignalR, JWT authentication, and S3-compatible object storage for attachments.
- **`mobile/`** — a cross-platform Flutter client (Android, iOS, Web, Windows) that performs all message encryption/decryption on-device.

Messages are end-to-end encrypted: the server only ever stores ciphertext and per-recipient key envelopes. It never has access to plaintext or to users' private keys.

## Features

- **Authentication** — register, log in, and delete accounts. Passwords are hashed server-side; clients hold short-lived JWTs.
- **Direct and group chats** — create chats, list your chats, add/remove members, and delete chats.
- **End-to-end encrypted messaging** — send, edit, delete, and reply to messages. The server validates envelope structure and membership versions but never sees plaintext.
- **Encrypted history sharing** — when a new member joins, existing members can re-wrap selected past messages for that member under a configurable policy (none / last 50 / all available).
- **Attachments** — upload and download files through presigned S3 URLs (max size configurable, default 50 MB).
- **Real-time updates** — new messages, edits, deletions, membership changes, and history grants are pushed to connected clients via a SignalR hub.
- **Key management** — each user has a cryptographic profile (X25519 encryption key + Ed25519 signing key) with an encrypted key backup stored server-side.

## Cryptography overview

- **Key agreement:** X25519
- **Signatures:** Ed25519
- **Symmetric encryption:** AES-256-GCM
- **Key derivation:** HKDF (HMAC-SHA-256)

Each message is encrypted once with a random message key. That message key is then wrapped separately for every chat member ("envelope" per recipient), so the same ciphertext can be delivered to all members while only the intended recipients can unwrap the key.

## Tech stack

**Backend**
- ASP.NET Core Web API on .NET 10
- Entity Framework Core 10 with Npgsql (PostgreSQL)
- SignalR for real-time messaging
- JWT Bearer authentication
- AWSSDK.S3 for object storage (works with AWS S3 or a local MinIO instance)
- Swagger / Swashbuckle for API documentation

**Mobile**
- Flutter (Dart SDK `^3.12.2`)
- Key packages: `cryptography`, `cryptography_flutter`, `flutter_secure_storage`, `web_socket_channel`, `http`, `shared_preferences`, `file_picker`, `uuid`

## Repository structure

```
.
├── backend/                 # ASP.NET Core Web API
│   ├── Auth/                # Registration, login, JWT token service
│   ├── Chats/               # Chats, encrypted messages, crypto profiles
│   ├── Attachments/         # Presigned upload/download via S3
│   ├── Hubs/                # SignalR chat hub and real-time notifier
│   ├── Models/              # EF Core entities and DTOs
│   ├── Data/                # AppDbContext
│   ├── Migrations/          # EF Core migrations
│   ├── Backend.Tests/       # Integration tests
│   ├── Dockerfile
│   ├── docker-compose.yml
│   ├── DATABASE_SCHEMA.md   # Entity-relationship diagram
│   └── openapi.yaml         # OpenAPI specification
└── mobile/                  # Flutter client
    └── lib/
        ├── crypto/          # On-device E2EE: identity, key backup, envelopes
        ├── models/          # Chat, message, and attachment models
        ├── screens/         # Login, register, home, chat, group info
        ├── services/        # HTTP, auth, chat, SignalR, attachments, keys
        └── config.dart      # API/WebSocket endpoints
```

## Getting started

### Prerequisites

- [.NET 10 SDK](https://dotnet.microsoft.com/download) (for the backend)
- [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart `^3.12.2`)
- [Docker](https://www.docker.com/) (optional, for running the backend and its dependencies via Compose)
- PostgreSQL (only if running the backend outside Docker)

### Backend

The backend always runs in Docker — either locally via Docker Compose or on the deployment VM (see [Deployment](#deployment)). The Compose stack in `backend/docker-compose.yml` runs the API, a PostgreSQL database, and a MinIO (S3-compatible) instance.

```bash
cd backend
# Provide required environment variables (e.g. via a .env file), then:
docker compose up -d
```

Relevant environment variables:

| Variable | Description |
| --- | --- |
| `POSTGRES_PASSWORD` | Password for the PostgreSQL instance (required) |
| `USE_LOCAL_STORAGE` | Set to `true` to use the bundled MinIO instead of AWS S3 |
| `AWS_ACCESS_KEY` / `AWS_SECRET_KEY` | AWS credentials (when using real S3) |
| `AWS_LOCAL_SERVICE_URL` | MinIO endpoint the API talks to (e.g. `http://minio:9000`) |
| `AWS_LOCAL_PUBLIC_SERVICE_URL` | MinIO endpoint used in presigned URLs handed to clients (e.g. `http://localhost:9000`) |
| `AWS_LOCAL_ACCESS_KEY` / `AWS_LOCAL_SECRET_KEY` | MinIO credentials (defaults: `local_access_key` / `local_secret_key`) |
| `APP_VERSION` | Docker image tag to run (defaults to `latest`) |

The API is exposed on port **7123**. MinIO is available on **9000** (API) and **9001** (console).

To build the image locally instead of pulling it, `docker-compose.override.yml` is already set up to build from `backend/Dockerfile`.

Database migrations are applied automatically on container startup. In the `Development` environment, Swagger UI is available at `/swagger`.

#### Deployment

Deployment is automated by the `docker image` GitHub Actions workflow (`.github/workflows/docker_image.yml`) and triggers when a GitHub release is published:

1. The backend Docker image is built and pushed to Docker Hub, tagged with the release tag and `latest`.
2. `backend/docker-compose.yml` is copied to the deployment VM over SSH.
3. On the VM, `APP_VERSION` is pinned to the release tag and the stack is restarted with `docker compose up -d`.

#### Configuration

Key settings live in `backend/appsettings.json`:

#### Tests

```bash
cd backend
dotnet test Backend.Tests/Backend.Tests.csproj
```

### Mobile

```bash
cd mobile
flutter pub get
flutter run
```

Point the client at your backend in `mobile/lib/config.dart`:

```dart
class Config {
  static const String host = "10.0.2.2"; // Android emulator loopback to host
  static const int port = 7123;
  static const String apiBaseUrl = "http://$host:$port";
  static const String wsBaseUrl = "ws://$host:$port";
}
```

- Use `10.0.2.2` to reach a backend running on your host machine from the Android emulator.
- Use `localhost` for the iOS simulator, web, or desktop.
- Use your machine's LAN IP for a physical device.

Run the analyzer and tests with:

```bash
flutter analyze
flutter test
```

## API surface

Full details are in `backend/openapi.yaml`. High-level endpoints:

See `backend/DATABASE_SCHEMA.md` for the data model.

## Continuous integration

GitHub Actions workflows in `.github/workflows/`:

- **backend workflow** — builds, lints, and runs backend tests on pull requests touching `.cs` files.
- **frontend workflow** — runs `flutter analyze` and builds a debug APK on pull requests touching `.dart` files.
- **docker image** — builds and pushes the backend Docker image and redeploys on published releases.
