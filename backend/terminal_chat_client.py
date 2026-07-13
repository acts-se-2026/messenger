#!/usr/bin/env python3
from __future__ import annotations

import getpass
import json
import os
import sys
import threading
from typing import Any
from uuid import UUID

import requests
from signalrcore.hub_connection_builder import HubConnectionBuilder

DEFAULT_BASE_URL = "http://localhost:7123"
HTTP_TIMEOUT_SECONDS = 10


def normalize_guid(value: str, name: str = "ID") -> str:
    try:
        return str(UUID(value.strip()))
    except ValueError as exc:
        raise ValueError(f"{name} is not a valid GUID: {value}") from exc


class MessengerClient:
    def __init__(self, base_url: str) -> None:
        self.base_url = base_url.rstrip("/")
        self.hub_url = f"{self.base_url}/hubs/chat"
        self.session = requests.Session()
        self.session.headers.update({"Accept": "application/json"})

        self.token: str | None = None
        self.user_id: str | None = None
        self.username: str | None = None
        self.current_chat_id: str | None = None

        self.connection: Any = None
        self.connected = threading.Event()
        self.print_lock = threading.Lock()

    def print(self, *values: object) -> None:
        with self.print_lock:
            print(*values, flush=True)

    @staticmethod
    def _expect(response: requests.Response, *allowed: int) -> requests.Response:
        if response.status_code not in allowed:
            try:
                body = json.dumps(response.json(), indent=2)
            except ValueError:
                body = response.text
            raise RuntimeError(
                f"HTTP {response.status_code} for "
                f"{response.request.method} {response.url}\n{body}"
            )
        return response

    def register(self, username: str, email: str, password: str) -> None:
        response = self.session.post(
            f"{self.base_url}/api/Auth/register",
            json={"username": username, "email": email, "password": password},
            timeout=HTTP_TIMEOUT_SECONDS,
        )
        self._expect(response, 200)
        self._apply_auth_response(response.json())

    def login(self, email: str, password: str) -> None:
        response = self.session.post(
            f"{self.base_url}/api/Auth/login",
            json={"email": email, "password": password},
            timeout=HTTP_TIMEOUT_SECONDS,
        )
        self._expect(response, 200)
        self._apply_auth_response(response.json())

    def _apply_auth_response(self, body: dict[str, Any]) -> None:
        token = body.get("token")
        user_id = body.get("userId")

        if not isinstance(token, str) or not token:
            raise RuntimeError(f"Authentication response has no token: {body}")
        if not isinstance(user_id, str) or not user_id:
            raise RuntimeError(f"Authentication response has no userId: {body}")

        self.token = token
        self.user_id = normalize_guid(user_id, "userId")
        self.username = body.get("username") or body.get("email") or self.user_id
        self.session.headers.update({"Authorization": f"Bearer {self.token}"})

    def list_chats(self) -> list[dict[str, Any]]:
        response = self.session.get(
            f"{self.base_url}/api/chats",
            timeout=HTTP_TIMEOUT_SECONDS,
        )
        self._expect(response, 200)
        body = response.json()
        if not isinstance(body, list):
            raise RuntimeError(f"Expected a chat list, got: {body}")
        return body

    def create_chat(self, user_ids: list[str]) -> dict[str, Any]:
        normalized_ids = [normalize_guid(value, "userId") for value in user_ids]
        response = self.session.post(
            f"{self.base_url}/api/chats",
            json={"userIds": normalized_ids},
            timeout=HTTP_TIMEOUT_SECONDS,
        )
        self._expect(response, 201)
        chat = response.json()
        chat_id = chat.get("id")
        if not isinstance(chat_id, str):
            raise RuntimeError(f"Create chat response has no id: {chat}")
        self.current_chat_id = normalize_guid(chat_id, "chatId")
        return chat

    def get_messages(self, chat_id: str, after: int | None = None) -> list[dict[str, Any]]:
        params: dict[str, int] = {}
        if after is not None:
            params["after"] = after

        response = self.session.get(
            f"{self.base_url}/api/chats/{chat_id}/messages",
            params=params,
            timeout=HTTP_TIMEOUT_SECONDS,
        )
        self._expect(response, 200)
        body = response.json()
        if not isinstance(body, list):
            raise RuntimeError(f"Expected a message list, got: {body}")
        return body

    def connect(self) -> None:
        if not self.token:
            raise RuntimeError("Log in before connecting to SignalR.")

        self.connection = (
            HubConnectionBuilder()
            .with_url(
                self.hub_url,
                options={"access_token_factory": lambda: self.token},
            )
            .build()
        )

        self.connection.on_open(self._on_open)
        self.connection.on_close(self._on_close)
        self.connection.on_error(self._on_error)
        self.connection.on("MessageCreated", self._on_message_created)
        self.connection.on("ChatCreated", self._on_chat_created)
        self.connection.on("UserAdded", self._on_user_added)
        self.connection.on("UserRemoved", self._on_user_removed)
        self.connection.on("ChatDeleted", self._on_chat_deleted)

        self.connection.start()
        if not self.connected.wait(timeout=HTTP_TIMEOUT_SECONDS):
            raise TimeoutError(
                "SignalR did not connect. Check /hubs/chat, JWT handling, "
                "the backend URL, and Docker port mapping."
            )

    def disconnect(self) -> None:
        if self.connection is not None:
            try:
                self.connection.stop()
            except Exception as exc:
                self.print(f"[warning] Could not stop SignalR cleanly: {exc}")

    def send_message(self, content: str) -> None:
        if not self.current_chat_id:
            raise RuntimeError(
                "No chat selected. Use /create <user-id> or /chat <chat-id>."
            )
        content = content.strip()
        if not content:
            return

        request = {"chatId": self.current_chat_id, "content": content}
        self.connection.send("SendMessage", [request])

    def _on_open(self) -> None:
        self.connected.set()
        self.print(f"\n[connected] {self.hub_url}")

    def _on_close(self) -> None:
        self.connected.clear()
        self.print("\n[disconnected] SignalR connection closed.")

    def _on_error(self, error: Any) -> None:
        self.print(f"\n[SignalR error] {error}")

    def _on_message_created(self, arguments: list[Any]) -> None:
        if not arguments or not isinstance(arguments[0], dict):
            self.print(f"\n[bad MessageCreated payload] {arguments!r}")
            return

        message = arguments[0]
        chat_id = str(message.get("chatId", "?"))
        sender_id = str(message.get("senderId", "?"))
        seq = message.get("seq", "?")
        content = message.get("content", "")
        sender_label = "me" if sender_id == self.user_id else sender_id
        self.print(f"\n[{chat_id} #{seq}] {sender_label}: {content}")

    def _on_chat_created(self, arguments: list[Any]) -> None:
        if not arguments or not isinstance(arguments[0], dict):
            self.print(f"\n[bad ChatCreated payload] {arguments!r}")
            return

        chat = arguments[0]
        chat_id = chat.get("id")
        self.print(f"\n[chat created] {chat_id}")

        if self.current_chat_id is None and isinstance(chat_id, str):
            try:
                self.current_chat_id = normalize_guid(chat_id, "chatId")
                self.print(f"[selected chat] {self.current_chat_id}")
            except ValueError:
                pass

    def _on_user_added(self, arguments: list[Any]) -> None:
        self.print(f"\n[user added] {arguments}")

    def _on_user_removed(self, arguments: list[Any]) -> None:
        self.print(f"\n[user removed] {arguments}")

    def _on_chat_deleted(self, arguments: list[Any]) -> None:
        self.print(f"\n[chat deleted] {arguments}")
        if arguments and str(arguments[0]) == self.current_chat_id:
            self.current_chat_id = None
            self.print("[selected chat cleared]")

    def show_chats(self) -> None:
        chats = self.list_chats()
        if not chats:
            self.print("You do not have any chats.")
            return

        self.print("\nYour chats:")
        for chat in chats:
            chat_id = str(chat.get("id", "?"))
            chatters = chat.get("chatters") or []
            usernames = [
                str(chatter.get("username", chatter.get("id", "?")))
                for chatter in chatters
                if isinstance(chatter, dict)
            ]
            selected = "  <selected>" if chat_id == self.current_chat_id else ""
            self.print(
                f"  {chat_id}: {', '.join(usernames) or '(no users)'}{selected}"
            )

    def show_history(self, after: int | None = None) -> None:
        if not self.current_chat_id:
            raise RuntimeError("No chat selected.")

        messages = self.get_messages(self.current_chat_id, after)
        if not messages:
            self.print("No messages found.")
            return

        self.print(f"\nHistory for {self.current_chat_id}:")
        for message in messages:
            sender_id = str(message.get("senderId", "?"))
            sender_label = "me" if sender_id == self.user_id else sender_id
            self.print(
                f"  #{message.get('seq', '?')} "
                f"{sender_label}: {message.get('content', '')}"
            )

    def print_help(self) -> None:
        self.print(
            """
Commands:
  /help
      Show this help.

  /whoami
      Show your user ID. Give this ID to the other terminal.

  /create <user-guid> [more-user-guids...]
      Create a chat and select it.

  /chats
      List chats visible to your user.

  /chat <chat-guid>
      Select an existing chat.

  /history
      Load all messages in the selected chat through REST.

  /history <after-seq>
      Load messages with seq greater than the supplied number.

  /current
      Show the selected chat.

  /quit
      Disconnect and exit.

Any other text is sent as a message to the selected chat.
"""
        )

    def command_loop(self) -> None:
        self.print_help()
        self.print(f"Logged in as {self.username} ({self.user_id})")

        while True:
            selected = self.current_chat_id or "no-chat"
            try:
                line = input(f"[{selected}] > ").strip()
            except (EOFError, KeyboardInterrupt):
                self.print("\nExiting.")
                return

            if not line:
                continue

            try:
                if not line.startswith("/"):
                    self.send_message(line)
                    continue

                parts = line.split()
                command = parts[0].lower()
                args = parts[1:]

                if command in {"/quit", "/exit"}:
                    return
                if command == "/help":
                    self.print_help()
                elif command == "/whoami":
                    self.print(f"Username: {self.username}\nUser ID:  {self.user_id}")
                elif command == "/current":
                    self.print(f"Selected chat: {self.current_chat_id or '(none)'}")
                elif command == "/chats":
                    self.show_chats()
                elif command == "/chat":
                    if len(args) != 1:
                        raise ValueError("Usage: /chat <chat-guid>")
                    self.current_chat_id = normalize_guid(args[0], "chatId")
                    self.print(f"Selected chat {self.current_chat_id}")
                elif command == "/create":
                    if not args:
                        raise ValueError(
                            "Usage: /create <user-guid> [more-user-guids...]"
                        )
                    chat = self.create_chat(args)
                    self.print(f"Created and selected chat {chat['id']}")
                elif command == "/history":
                    if len(args) > 1:
                        raise ValueError("Usage: /history [after-seq]")
                    after = int(args[0]) if args else None
                    self.show_history(after)
                else:
                    self.print(f"Unknown command: {command}. Use /help.")

            except (ValueError, RuntimeError, requests.RequestException) as exc:
                self.print(f"[error] {exc}")


def prompt_authentication(client: MessengerClient) -> None:
    while True:
        choice = input("Login or register? [l/r]: ").strip().lower()
        try:
            if choice in {"l", "login"}:
                email = input("Email: ").strip()
                password = getpass.getpass("Password: ")
                client.login(email, password)
                return
            if choice in {"r", "register"}:
                username = input("Username: ").strip()
                email = input("Email: ").strip()
                password = getpass.getpass("Password: ")
                client.register(username, email, password)
                return
            print("Enter 'l' to log in or 'r' to register.")
        except (RuntimeError, requests.RequestException) as exc:
            print(f"Authentication failed: {exc}", file=sys.stderr)


def main() -> int:
    base_url = os.getenv("BASE_URL", DEFAULT_BASE_URL)
    print(f"Backend: {base_url}")
    client = MessengerClient(base_url)

    try:
        prompt_authentication(client)
        client.connect()
        client.command_loop()
        return 0
    except (RuntimeError, TimeoutError, requests.RequestException) as exc:
        print(f"Fatal error: {exc}", file=sys.stderr)
        return 1
    finally:
        client.disconnect()


if __name__ == "__main__":
    raise SystemExit(main())
