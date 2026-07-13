import requests

BASE_URL = "http://localhost:7123"


def register(username: str, email: str, password: str) -> dict:
    response = requests.post(
        f"{BASE_URL}/api/Auth/register",
        json={
            "username": username,
            "email": email,
            "password": password,
        },
        timeout=10
    )

    print(response.status_code, response.text)
    response.raise_for_status()
    text = "Username: " + username + "\nToken: " + response.json()["token"] + "\n"
    with open("registered_py.txt", 'a') as f:
        f.write(text)
        f.close()
    return response.json()


def login(email: str, password: str) -> dict:
    response = requests.post(
        f"{BASE_URL}/api/Auth/login",
        json={
            "email": email,
            "password": password,
        },
        timeout=10,
    )

    print(response.status_code, response.text)
    response.raise_for_status()
    return response.json()

def delete_account(token):
    try:
        response = requests.delete(
            f"{BASE_URL}/api/Auth/delete-account",
            headers={
            "Authorization": f"Bearer {token}"
            },
            timeout=10,
        )

        print(response.status_code, response.text)
        response.raise_for_status()
    except:
        print("Already deleted, or doesn't exist")


def auth_headers(token: str) -> dict[str, str]:
    return {
        "Authorization": f"Bearer {token}",
        "Accept": "application/json",
    }


def get_chats(token: str) -> list:
    response = requests.get(
        f"{BASE_URL}/api/chats",
        headers=auth_headers(token),
        timeout=10,
    )

    print(response.status_code, response.text)
    response.raise_for_status()
    return response.json()


def create_chat(token: str, user_ids: list[str]) -> dict:
    response = requests.post(
        f"{BASE_URL}/api/chats",
        headers=auth_headers(token),
        json={"userIds": user_ids},
        timeout=10,
    )

    print(response.status_code, response.text)
    response.raise_for_status()
    return response.json()


def get_messages(
    token: str,
    chat_id: str,
    after: int | None = None,
) -> list:
    params = {}

    if after is not None:
        params["after"] = after

    response = requests.get(
        f"{BASE_URL}/api/chats/{chat_id}/messages",
        headers=auth_headers(token),
        params=params,
        timeout=10,
    )

    print(response.status_code, response.text)
    response.raise_for_status()
    return response.json()


def add_user_to_chat(
    token: str,
    chat_id: str,
    user_id: str,
) -> None:
    response = requests.post(
        f"{BASE_URL}/api/chats/{chat_id}/users",
        headers=auth_headers(token),
        json={"userId": user_id},
        timeout=10,
    )

    print(response.status_code, response.text)
    response.raise_for_status()


def remove_user_from_chat(
    token: str,
    chat_id: str,
    user_id: str,
) -> None:
    response = requests.delete(
        f"{BASE_URL}/api/chats/{chat_id}/users/{user_id}",
        headers=auth_headers(token),
        timeout=10,
    )

    print(response.status_code, response.text)
    response.raise_for_status()


def delete_chat(token: str, chat_id: str) -> None:
    response = requests.delete(
        f"{BASE_URL}/api/chats/{chat_id}",
        headers=auth_headers(token),
        timeout=10,
    )

    print(response.status_code, response.text)
    response.raise_for_status()


def main() -> None:
    password = "TestPassword123!"

    with open("registered_py.txt", 'r') as f:
        line = f.readline()
        while line != "\n" and line != "":
            delete_account(line.strip())
            line = f.readline()
        f.close()

    with open("registered_py.txt", 'w') as f:
        f.close()

    alice = register(
        "python_alice",
        "python_alice@example.com",
        password,
    )

    bob = register(
        "python_bob",
        "python_bob@example.com",
        password,
    )



    login_result = login(
        "python_alice@example.com",
        password,
    )

    token = login_result["token"]

    chat = create_chat(
        token,
        [bob["userId"], alice["userId"]],
    )

    chat_id = chat["id"]

    print("Chats:", get_chats(token))
    print("Messages:", get_messages(token, chat_id))
    print("Messages after 0:", get_messages(token, chat_id, after=0))

    delete_chat(token, chat_id)


if __name__ == "__main__":
    main()