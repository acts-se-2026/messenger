# Database schema

```mermaid
erDiagram
  USERS ||--o{ CHAT_USERS : joins
  CHATS ||--o{ CHAT_USERS : includes
  CHATS ||--o{ MESSAGES : contains
  USERS ||--o{ MESSAGES : sends
  USERS ||--o{ TOKENS : owns

  USERS {
    int id PK
    string username
    string encrypted_password
  }
  CHATS {
    int id PK
    datetime creation_time
  }
  CHAT_USERS {
    int id PK
    int chat_id FK
    int user_id FK
  }
  MESSAGES {
    int id PK
    int chat_id FK
    int sender_id FK
    int seq
    string content
    datetime send_time
  }
  TOKENS {
    int id PK
    string token
    int user_id FK
    datetime created_at
    datetime expires_at
  }
```