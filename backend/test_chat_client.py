from __future__ import annotations

import os
import threading
import time
import uuid
from typing import Any

import requests
from signalrcore.hub_connection_builder import HubConnectionBuilder


BASE_URL = os.getenv(
    "BASE_URL",
    "http://localhost:7123",
).rstrip("/")

HUB_URL = f"{BASE_URL}/hubs/chat"
TIMEOUT = 10
PASSWORD = "TestPassword123!"


def require_status(
    response: requests.Response,
    expected: int,
) -> requests.Response:
    if response.status_code != expected:
        raise RuntimeError(
            f"Expected HTTP {expected}, "
            f"got {response.status_code}\n"
            f"{response.request.method} {response.url}\n"
            f"Response: {response.text}"
        )

    return response


def auth_headers(token: str) -> dict[str, str]:
    return {
        "Authorization": f"Bearer {token}",
        "Accept": "application/json",
    }


def register_user(prefix: str) -> dict[str, Any]:
    suffix = uuid.uuid4().hex[:10]

    body = {
        "username": f"{prefix}_{suffix}",
        "email": f"{prefix}_{suffix}@example.com",
        "password": PASSWORD,
    }

    response = requests.post(
        f"{BASE_URL}/api/Auth/register",
        json=body,
        timeout=TIMEOUT,
    )

    require_status(response, 200)

    result = response.json()

    if not result.get("token"):
        raise RuntimeError(
            f"Registration returned no token: {result}"
        )

    if not result.get("userId"):
        raise RuntimeError(
            f"Registration returned no userId: {result}"
        )

    return {
        **body,
        **result,
    }


def create_chat(
    token: str,
    other_user_id: str,
) -> dict[str, Any]:
    response = requests.post(
        f"{BASE_URL}/api/chats",
        headers=auth_headers(token),
        json={
            "userIds": [other_user_id],
        },
        timeout=TIMEOUT,
    )

    require_status(response, 201)

    result = response.json()

    if not result.get("id"):
        raise RuntimeError(
            f"Create chat returned no id: {result}"
        )

    return result


def get_messages(
    token: str,
    chat_id: str,
    after: int | None = None,
) -> list[dict[str, Any]]:
    params = {}

    if after is not None:
        params["after"] = after

    response = requests.get(
        f"{BASE_URL}/api/chats/{chat_id}/messages",
        headers=auth_headers(token),
        params=params,
        timeout=TIMEOUT,
    )

    require_status(response, 200)

    return response.json()


def delete_chat(
    token: str,
    chat_id: str,
) -> None:
    response = requests.delete(
        f"{BASE_URL}/api/chats/{chat_id}",
        headers=auth_headers(token),
        timeout=TIMEOUT,
    )

    require_status(response, 204)


def delete_account(token: str) -> None:
    response = requests.delete(
        f"{BASE_URL}/api/Auth/delete-account",
        headers=auth_headers(token),
        timeout=TIMEOUT,
    )

    require_status(response, 200)


class SignalRTestClient:
    def __init__(
        self,
        name: str,
        token: str,
    ) -> None:
        self.name = name
        self.token = token

        self.connected = threading.Event()
        self.received_message = threading.Event()

        self.messages: list[dict[str, Any]] = []
        self.errors: list[str] = []

        self.connection = (
            HubConnectionBuilder()
            .with_url(
                HUB_URL,
                options={
                    "access_token_factory": lambda: self.token,
                },
            )
            .with_automatic_reconnect(
                {
                    "type": "raw",
                    "keep_alive_interval": 10,
                    "reconnect_interval": 2,
                    "max_attempts": 5,
                }
            )
            .build()
        )

        self.connection.on_open(self._on_open)
        self.connection.on_close(self._on_close)
        self.connection.on_error(self._on_error)

        self.connection.on(
            "MessageCreated",
            self._on_message_created,
        )

    def _on_open(self) -> None:
        print(f"[{self.name}] SignalR connected")
        self.connected.set()

    def _on_close(self) -> None:
        print(f"[{self.name}] SignalR disconnected")

    def _on_error(self, error: Any) -> None:
        message = str(error)
        self.errors.append(message)

        print(
            f"[{self.name}] SignalR error: {message}"
        )

    def _on_message_created(
        self,
        arguments: list[Any],
    ) -> None:
        print(
            f"[{self.name}] MessageCreated raw: "
            f"{arguments}"
        )

        if not arguments:
            self.errors.append(
                "MessageCreated had no arguments"
            )
            return

        message = arguments[0]

        if not isinstance(message, dict):
            self.errors.append(
                f"Expected message object, got: {message!r}"
            )
            return

        self.messages.append(message)
        self.received_message.set()

    def start(self) -> None:
        self.connection.start()

        if not self.connected.wait(timeout=TIMEOUT):
            raise TimeoutError(
                f"{self.name} did not connect to SignalR"
            )

    def send_message(
        self,
        chat_id: str,
        content: str,
    ) -> None:
        request = {
            "chatId": chat_id,
            "content": content,
        }

        print(
            f"[{self.name}] Sending: {request}"
        )

        # The C# method is:
        #
        # SendMessage(SendMessageRequest request)
        #
        # Therefore SignalR receives one argument,
        # which is the request object.
        self.connection.send(
            "SendMessage",
            [request],
        )

    def stop(self) -> None:
        self.connection.stop()


def main() -> None:
    alice: dict[str, Any] | None = None
    bob: dict[str, Any] | None = None
    chat: dict[str, Any] | None = None

    alice_client: SignalRTestClient | None = None
    bob_client: SignalRTestClient | None = None

    try:
        print(f"Testing backend: {BASE_URL}")
        print(f"SignalR hub:    {HUB_URL}")

        # --------------------------------------------------
        # 1. Create two users through REST
        # --------------------------------------------------

        alice = register_user("python_alice")
        bob = register_user("python_bob")

        print(
            f"Alice ID: {alice['userId']}"
        )
        print(
            f"Bob ID:   {bob['userId']}"
        )

        # --------------------------------------------------
        # 2. Alice creates a chat containing Bob
        # --------------------------------------------------

        chat = create_chat(
            token=alice["token"],
            other_user_id=bob["userId"],
        )

        chat_id = chat["id"]

        print(f"Chat ID:  {chat_id}")

        # --------------------------------------------------
        # 3. Connect both users to SignalR
        # --------------------------------------------------

        alice_client = SignalRTestClient(
            name="Alice",
            token=alice["token"],
        )

        bob_client = SignalRTestClient(
            name="Bob",
            token=bob["token"],
        )

        alice_client.start()
        bob_client.start()

        # Give both connections a moment to fully settle.
        time.sleep(0.5)

        # --------------------------------------------------
        # 4. Alice sends through ChatHub
        # --------------------------------------------------

        expected_content = (
            f"Hello from Python at {time.time()}"
        )

        alice_client.send_message(
            chat_id=chat_id,
            content=expected_content,
        )

        # --------------------------------------------------
        # 5. Verify Bob receives MessageCreated
        # --------------------------------------------------

        if not bob_client.received_message.wait(
            timeout=TIMEOUT
        ):
            raise TimeoutError(
                "Bob did not receive MessageCreated"
            )

        received = bob_client.messages[-1]

        assert received["chatId"] == chat_id, (
            f"Wrong chatId: {received}"
        )

        assert received["senderId"] == alice["userId"], (
            f"Wrong senderId: {received}"
        )

        assert received["content"] == expected_content, (
            f"Wrong content: {received}"
        )

        assert isinstance(received["seq"], int), (
            f"seq was not an integer: {received}"
        )

        assert received["seq"] > 0, (
            f"seq was not positive: {received}"
        )

        print()
        print("Real-time delivery passed.")
        print(f"Received message: {received}")

        # --------------------------------------------------
        # 6. Verify it was persisted in the database
        # --------------------------------------------------

        messages = get_messages(
            token=bob["token"],
            chat_id=chat_id,
            after=0,
        )

        persisted = next(
            (
                message
                for message in messages
                if message.get("messageId")
                == received.get("messageId")
            ),
            None,
        )

        if persisted is None:
            raise AssertionError(
                "The SignalR message was not found "
                "in REST message history"
            )

        print()
        print("Database persistence passed.")
        print(f"Persisted message: {persisted}")

        print()
        print("All chat integration tests passed.")

    finally:
        if alice_client is not None:
            alice_client.stop()

        if bob_client is not None:
            bob_client.stop()

        # Wait briefly before deleting authenticated accounts.
        time.sleep(0.2)

        if (
            alice is not None
            and chat is not None
        ):
            try:
                delete_chat(
                    alice["token"],
                    chat["id"],
                )
                print("Deleted temporary chat.")
            except Exception as error:
                print(
                    f"Could not delete chat: {error}"
                )

        for user in [alice, bob]:
            if user is None:
                continue

            try:
                delete_account(user["token"])
                print(
                    f"Deleted temporary user "
                    f"{user['username']}."
                )
            except Exception as error:
                print(
                    f"Could not delete temporary user: "
                    f"{error}"
                )


if __name__ == "__main__":
    main()