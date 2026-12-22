#!/usr/bin/env python3
"""Browser checks for tests/login.sh. The Keycloak side comes from infra-keycloak's test client."""
import http.client
import json
import os
import sys
import time
from urllib.parse import parse_qs, urlencode, urlsplit

from checks import PASSWORD, assign_client_role, config, create_user, finish_setup
from keycloak_client import Browser, http_request

GRAFANA = "https://grafana.uye.rocks"
AUTH = "https://auth.uye.rocks/realms/uye-internal/protocol/openid-connect"
REALM = "uye-internal"
PORT = int(os.environ["GRAFANA_PORT"])
ADMIN = {"user": "admin", "password": os.environ["GRAFANA_ADMIN_PASSWORD"]}
MONTH = 30 * 86400


def expect(condition, message):
    if not condition:
        raise AssertionError(message)
    print(f"  ok: {message}")


class Grafana:
    """One browser profile on the Grafana side."""

    def __init__(self):
        self.cookies, self.ages = {}, {}

    def request(self, method, path, body=None):
        connection = http.client.HTTPConnection("127.0.0.1", PORT, timeout=30)
        headers = {"Host": "grafana.uye.rocks", "Origin": GRAFANA, "Accept": "text/html"}
        if self.cookies:
            headers["Cookie"] = "; ".join(f"{k}={v}" for k, v in self.cookies.items())
        if body is not None:
            headers["Content-Type"] = "application/json"
        connection.request(method, path, None if body is None else json.dumps(body), headers)
        response = connection.getresponse()
        text = response.read().decode("utf-8", "replace")
        connection.close()
        for line in response.headers.get_all("Set-Cookie") or []:
            pair, *attributes = [part.strip() for part in line.split(";")]
            name, _, value = pair.partition("=")
            age = next((int(a.split("=")[1]) for a in attributes if a.lower().startswith("max-age=")), None)
            if value and (age is None or age > 0):
                self.cookies[name], self.ages[name] = value, age
            else:
                self.cookies.pop(name, None)
        return response.status, response.headers.get("Location"), text

    def json(self, path):
        status, _, text = self.request("GET", path)
        return json.loads(text) if status == 200 else status

    def start(self):
        """Press the Keycloak button; returns the address Grafana sends the browser to."""
        status, location, _ = self.request("GET", "/login/generic_oauth")
        assert status == 302, f"/login/generic_oauth answered {status}"
        return location

    def finish(self, sso):
        """Follow Keycloak's redirect back to Grafana."""
        assert sso.code and sso.url.startswith(GRAFANA + "/login/generic_oauth?"), sso.shown()
        self.callback = sso.url[len(GRAFANA):]
        return self.request("GET", self.callback)

    @property
    def logged_in(self):
        return self.json("/api/user") != 401

    def role(self):
        return self.json("/api/user/orgs")[0]["role"]


def login(username, sso=None, totp=None):
    """A full login. Returns Grafana's browser, Keycloak's browser and the TOTP app."""
    browser, sso = Grafana(), sso or Browser()
    sso.redirect_uri = GRAFANA + "/login/generic_oauth"
    sso.code = None
    sso._go("GET", browser.start())
    if not sso.code:
        sso.password(username, PASSWORD)
        if "kc-otp-login-form" in sso.forms:
            sso.submit("kc-otp-login-form", otp=totp.code())
        else:
            totp = finish_setup(sso)["totp"]
    browser.finish(sso)
    return browser, sso, totp


def local_admin():
    browser = Grafana()
    status, _, text = browser.request("POST", "/login", ADMIN)
    assert status == 200, f"local admin login answered {status}: {text[:200]}"
    return browser


def set_roles(username, *roles):
    user, client = config.user_id(REALM, username), config.client_uuid(REALM, "grafana")
    mapping = f"{REALM}/users/{user}/role-mappings/clients/{client}"
    current = config("GET", mapping)
    if current:
        config("DELETE", mapping, current)
    for role in roles:
        assign_client_role(REALM, username, "grafana", role)


def user_names(admin):
    return {user["login"]: user for user in admin.json("/api/users?perpage=100")}


def check_login():
    # The login page.
    browser = Grafana()
    status, location, page = browser.request("GET", "/login")
    expect(status == 200 and location is None, "the login page is shown, no automatic redirect to Keycloak")
    expect('"generic_oauth"' in page and '"disableLoginForm":false' in page, "it offers Keycloak and the login form")
    admin = local_admin()
    expect(admin.role() == "Admin", "the local admin logs in with the form")

    start = urlsplit(Grafana().start())
    query = {key: value[0] for key, value in parse_qs(start.query).items()}
    expect(f"{start.scheme}://{start.netloc}{start.path}" == AUTH + "/auth", "the browser goes to the public URL")
    expect(query["code_challenge_method"] == "S256" and query["client_id"] == "grafana"
           and query["redirect_uri"] == GRAFANA + "/login/generic_oauth"
           and set(query["scope"].split()) == {"openid", "profile", "email"}, "with PKCE S256 and the agreed parameters")

    # Roles.
    for role, wanted in (("admin", "Admin"), ("editor", "Editor"), ("viewer", "Viewer")):
        create_user(REALM, f"sso-{role}")
        set_roles(f"sso-{role}", role)
        browser, _, _ = login(f"sso-{role}")
        me = browser.json("/api/user")
        expect(browser.role() == wanted and me["login"] == f"sso-{role}" and me["email"] == f"sso-{role}@example.com"
               and me["isGrafanaAdmin"] is False, f"role {role} becomes {wanted}, never server admin")
    expect(MONTH - 60 <= browser.ages["grafana_session"] <= MONTH, "the session lasts 30 days")

    create_user(REALM, "sso-many")
    set_roles("sso-many", "viewer", "admin")
    browser, sso, totp = login("sso-many")
    expect(browser.role() == "Admin", "the highest of several roles wins")
    set_roles("sso-many", "viewer")
    expect(login("sso-many", sso)[0].role() == "Viewer", "a changed role is applied at the next login")
    set_roles("sso-many")
    browser, _, _ = login("sso-many", sso)
    expect(not browser.logged_in, "a user whose role was removed is refused at the next login")

    create_user(REALM, "sso-none")
    browser, _, _ = login("sso-none")
    expect(not browser.logged_in and "grafana_session" not in browser.cookies
           and "sso-none" not in user_names(admin), "a user without a role is refused and not created")

    browser = Grafana()
    browser.request("GET", "/login/generic_oauth?code=stolen&state=stolen")
    expect(not browser.logged_in, "a callback without this browser's state is refused")

    # Keycloak accounts with the local admin's login or email.
    before = user_names(admin)["admin"]
    for username, email in (("admin", "other@example.com"), ("sso-lookalike", before["email"])):
        create_user(REALM, username, email=email)
        set_roles(username, "viewer")
        browser, _, _ = login(username)
        expect(not browser.logged_in, f"{username} <{email}> is refused instead of becoming the local admin")
    after = user_names(admin)["admin"]
    expect(all(after[key] == before[key] for key in ("id", "email", "isAdmin", "authLabels"))
           and admin.role() == "Admin" and local_admin().role() == "Admin", "the local admin is unchanged")

    # Logout.
    set_roles("sso-many", "viewer")
    browser, sso, _ = login("sso-many", sso)
    _, location, _ = browser.request("GET", "/logout")
    query = parse_qs(urlsplit(location).query)
    expect(location.startswith(AUTH + "/logout?") and query["id_token_hint"]
           and query["post_logout_redirect_uri"] == [GRAFANA + "/login"], "logout goes on to Keycloak")
    cookies = "; ".join(f"{k}={v}" for k, v in sso.cookies.items())
    status, headers, _ = http_request("GET", location, {"Cookie": cookies})
    expect(status == 302 and headers["Location"] == GRAFANA + "/login", "Keycloak returns the browser without questions")
    fresh = Grafana()
    sso.code = None
    sso._go("GET", fresh.start())
    expect(not browser.logged_in and "kc-form-login" in sso.forms, "both sessions are over")

    # The session follows the Keycloak account through token refresh. Short tokens save time here.
    client = config.client_uuid(REALM, "grafana")
    settings = config("GET", f"{REALM}/clients/{client}")
    settings["attributes"]["access.token.lifespan"] = "25"
    config("PUT", f"{REALM}/clients/{client}", settings)
    set_roles("sso-many", "viewer")
    active, _, _ = login("sso-many", totp=totp)
    create_user(REALM, "sso-disabled")
    set_roles("sso-disabled", "viewer")
    disabled, _, _ = login("sso-disabled")
    expect(active.logged_in and disabled.logged_in, "two sessions with 25 second tokens")
    config("PUT", f"{REALM}/users/{config.user_id(REALM, 'sso-disabled')}", {"enabled": False})
    time.sleep(40)
    expect(active.logged_in, "an expired token is refreshed")
    expect(not disabled.logged_in, "a user disabled in Keycloak loses the Grafana session")


def check_without_keycloak():
    admin = local_admin()
    expect(admin.role() == "Admin" and admin.json("/api/health")["database"] == "ok",
           "the local admin logs in while Keycloak is down")
    expect(isinstance(admin.json("/api/datasources"), list), "and can use Grafana")


if __name__ == "__main__":
    try:
        {"login": check_login, "without-keycloak": check_without_keycloak}[sys.argv[1]]()
    except AssertionError as error:
        sys.exit(f"  FAILED: {error}")
