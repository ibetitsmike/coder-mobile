# 03. Authentication: Coder as an OAuth2 authorization server

Source commit: `5f61a045ab6c50b93603b520fea62f2911ac232a`. Every claim cites `path:line` in that tree. Statements marked `INFERRED:` are conclusions drawn from code rather than read directly. Statements marked `NOT FOUND:` say where I looked.

The native app signs in with the authorization code grant plus PKCE against the deployment the user typed. The resulting access token is an ordinary Coder API key, so the app then calls the same `/api/v2/**` endpoints the web dashboard calls.

## 1. Preconditions

| Precondition | Fact | Source |
|---|---|---|
| Provider must be enabled | Flag `--oauth2-provider-enable`, env `CODER_OAUTH2_PROVIDER_ENABLE`, YAML `oauth2.provider.enable`. `Default: "false"`. | `codersdk/deployment.go:2830-2839`, `docs/admin/integrations/oauth2-provider/index.md:36-42` |
| Disabled behaviour | Every request under `/oauth2`, `/.well-known/oauth-authorization-server` and `/.well-known/oauth-protected-resource` returns the generic route 404. "There is no bypass for development builds." | `coderd/httpmw/oauth2provider.go:9-25`, `coderd/coderd.go:1269-1293` |
| Flag is read once at startup | Changing it needs a restart. | `coderd/coderd.go:1104-1107` |
| Experiment | None required. The old `oauth2` experiment "has been removed" and "only logs a warning and does nothing". | `docs/admin/integrations/oauth2-provider/index.md:5-9` |
| Licence | NOT FOUND: no entitlement or licence middleware on these routes. The whole `/oauth2` tree is mounted in the AGPL router with only `RequireOAuth2Provider`, `NoStore`, rate limiting and app extraction. The Swagger annotations use `@Tags Enterprise` (documentation grouping only). Looked in `coderd/coderd.go:1268-1342` and `coderd/oauth2.go:17-237`. | |
| Dynamic client registration (DCR) | Separate runtime setting, stored as `site_configs` key `oauth2_dcr_enabled`, default `false` when the row is absent. An owner turns it on in the UI, with `coder oauth2-provider dcr enable`, or `PUT /api/v2/oauth2-provider/settings` body `{"dynamic_client_registration_enabled": true}`. | `coderd/database/queries/siteconfig.sql:143-147`, `coderd/oauth2.go:246-325`, `docs/admin/integrations/oauth2-provider/index.md:144-178` |
| Public (secretless) clients | "Available only through Dynamic Client Registration ... apps created through the admin UI or API are always confidential." Admin create hardcodes `ClientType: database.OAuth2ProviderAppClientTypeConfidential`. | `docs/admin/integrations/oauth2-provider/integration-patterns.md:19-21`, `coderd/oauth2provider/apps.go:239` |
| Signed-in browser session | The session that approves consent must hold every requested scope and an allow list of `*:*`. "which every browser session has". | `coderd/oauth2provider/authorize.go:197-211`, `docs/admin/integrations/oauth2-provider/scopes.md:8` |
| Minimum server version | NOT FOUND: the checkout is a single-commit shallow clone with no tags (`git describe --tags` prints nothing, `git log` has one commit), and `docs/changelogs` has no entry naming the flag. Detect support at runtime instead (section 2.1). | |

How the app can tell before it starts: `GET /api/v2/buildinfo` is unauthenticated (`coderd/coderd.go:1480`, mounted before any API key middleware) and returns `oauth2_provider` (bool) "reports whether the OAuth 2.1 authorization server is enabled" (`codersdk/deployment.go:5469-5471`, set at `coderd/coderd.go:774`).

## 2. Step-by-step native flow

All `/oauth2/**` responses carry no-store cache headers (`coderd/coderd.go:1293-1298`). Every `/oauth2` route and both discovery routes share the login rate limit, `60` requests per minute (`coderd/coderd.go:468-470`, `coderd/coderd.go:1274`, `1300`, `1310`, `1324`, `1330`, `1335`). A throttled request returns HTTP 429 with body `{"error":"temporarily_unavailable","error_description":"You've been rate limited for sending more than 60 requests in 1m0s.","message":"..."}` (`coderd/httpmw/ratelimit.go:49-65`, `74-80`).

### 2.1 Discovery

```http
GET {base}/.well-known/oauth-authorization-server
```

No authentication (`coderd/coderd.go:1269-1277`). The route is `/*`, so a path suffix is accepted. Handler: `coderd/oauth2provider/metadata.go:16-49`. Response type `OAuth2AuthorizationServerMetadata` (`codersdk/oauth2.go:535-546`):

| JSON field | Value actually returned | Source |
|---|---|---|
| `issuer` | `accessURL.String()` | `metadata.go:32` |
| `authorization_endpoint` | `{accessURL}/oauth2/authorize` | `metadata.go:33` |
| `token_endpoint` | `{accessURL}/oauth2/tokens` (plural) | `metadata.go:34` |
| `revocation_endpoint` | `{accessURL}/oauth2/revoke` | `metadata.go:35` |
| `registration_endpoint` | `{accessURL}/oauth2/register`, present only while DCR is enabled (`omitempty`) | `metadata.go:44-46`, `codersdk/oauth2.go:539` |
| `response_types_supported` | `["code"]` | `metadata.go:36` |
| `grant_types_supported` | `["authorization_code","refresh_token"]` | `metadata.go:37` |
| `code_challenge_methods_supported` | `["S256"]` | `metadata.go:38` |
| `scopes_supported` | `rbac.ExternalScopeNames()` (section 4) | `metadata.go:39` |
| `token_endpoint_auth_methods_supported` | `["client_secret_basic","client_secret_post","none"]`, not gated on DCR | `metadata.go:40-42`, `codersdk/oauth2.go:313-329` |

The absence of `registration_endpoint` is the signal that the app cannot self-register (`docs/admin/integrations/oauth2-provider/integration-patterns.md:141-143`).

URLs are built from the configured access URL, not from the host the user typed (`metadata.go:32-35`). INFERRED: if the user typed an alias host, use the endpoints from the metadata document, not string concatenation on the typed URL.

Protected resource metadata, `GET {base}/.well-known/oauth-protected-resource` (`metadata.go:52-76`): `resource` = access URL, `authorization_servers` = `[accessURL]`, `scopes_supported`, `bearer_methods_supported` = `["header","query"]`. Note that `query` is advertised but OAuth2 access tokens in the query string are refused (section 3.2).

NOT FOUND: an OIDC `/.well-known/openid-configuration`, a `userinfo` endpoint, an `introspection_endpoint` or a `device_authorization_endpoint`. Looked in `coderd/coderd.go:1268-1342` and `coderd/oauth2provider/metadata.go`.

### 2.2 Dynamic client registration (RFC 7591)

```http
POST {base}/oauth2/register
Content-Type: application/json
```

Open endpoint: "RFC 7591 Dynamic Client Registration - Public endpoint", no API key middleware (`coderd/coderd.go:1329-1331`). If DCR is disabled it returns HTTP 403 `{"error":"invalid_request","error_description":"Dynamic client registration is disabled on this deployment"}` (`coderd/oauth2provider/registration.go:63-73`). Body limit is 4 MiB (`registration.go:667`, `coderd/httpapi/httpapi.go:249`).

Request fields accepted (`codersdk/oauth2.go:557-574`):

| Field | Rule | Source |
|---|---|---|
| `redirect_uris` (array) | Required: "redirect_uris is required for authorization code flow". At most 32 entries, each at most 2048 bytes. | `codersdk/oauth2_validation.go:43-45`, `13-17`, `206-212`, `230-232` |
| `token_endpoint_auth_method` | One of `client_secret_basic`, `client_secret_post`, `none`. Omitted defaults to `client_secret_basic`. Only `none` makes the client public. | `codersdk/oauth2.go:303-307`, `592-597`, `615-620` |
| `grant_types` | Only `authorization_code` and `refresh_token` accepted, and `authorization_code` must be present. Default: both. | `codersdk/oauth2_validation.go:297-319`, `codersdk/oauth2.go:578-583` |
| `response_types` | Only `code`. Default `["code"]`. | `codersdk/oauth2_validation.go:322-334`, `codersdk/oauth2.go:586-590` |
| `client_name` | Default `Dynamically Registered Client`. Names longer than 64 chars are cut and suffixed with `-` plus 8 hex chars of a SHA-256. This is the name shown on the consent page. | `codersdk/oauth2.go:600-602`, `623-633`, `coderd/oauth2provider/registration.go:133`, `146` |
| `scope` | Optional space-separated allowlist. At most 4096 bytes and 100 names. Names the deployment does not offer are dropped. If none remain: 400 `invalid_client_metadata`. Empty or omitted means no allowlist. | `codersdk/oauth2_validation.go:18-39`, `coderd/oauth2provider/registration.go:33-50`, `95-100` |
| `logo_uri` | Absolute `http` or `https` URL. Stored as the app icon and shown on the consent page. | `codersdk/oauth2_validation.go:366-391`, `registration.go:147` |
| `client_uri`, `tos_uri`, `policy_uri`, `jwks_uri` | Absolute `http` or `https` URL. | `codersdk/oauth2_validation.go:75-103`, `366-391` |
| `jwks`, `software_id`, `software_version`, `contacts` | Stored and echoed. | `registration.go:158-166` |
| `software_statement` | Declared in the type. NOT FOUND: any use in `registration.go`. | `codersdk/oauth2.go:568` |

Redirect URI rules for a public (native) client (`codersdk/oauth2_validation.go:225-294`, `docs/admin/integrations/oauth2-provider/callback-url-schemes.md:7-30`):

- Custom schemes are allowed: "Legitimate custom schemes for native apps (e.g. vscode://, jetbrains://) are allowed" (`oauth2_validation.go:113-114`, `283-289`).
- The URI must "name a host or a path". The bare opaque form is rejected: `com.example.app:/callback` and `com.example.app://auth/callback` pass, `com.example.app:callback` fails with "must name a host or a path" (`oauth2_validation.go:148-150`, `callback-url-schemes.md:9-10`).
- No fragment: "must not contain a fragment component" (`oauth2_validation.go:139-141`).
- Blocked schemes: `javascript`, `data`, `file`, `ftp` (`oauth2_validation.go:189-194`).
- Public clients may not use `mailto`, `tel`, `sms` (`oauth2_validation.go:278-281`).
- `http` is allowed for a public client only to `localhost`, `127.0.0.1`, `::1`; `https` to any host (`oauth2_validation.go:252-266`, `403-407`).
- `urn:ietf:wg:oauth:2.0:oob` is the only URN accepted (`oauth2_validation.go:180-185`).
- Matching at authorize and token time is exact string equality, except that the port of a registered `http` loopback URI is ignored (`oauth2_validation.go:154-172`).

Example request for an iOS public client:

```json
{
  "client_name": "Coder for iOS",
  "redirect_uris": ["com.example.coder:/oauth/callback"],
  "token_endpoint_auth_method": "none",
  "grant_types": ["authorization_code", "refresh_token"],
  "response_types": ["code"]
}
```

Success: HTTP 201 with `OAuth2ClientRegistrationResponse` (`registration.go:216-240`, `codersdk/oauth2.go:661-683`):

| Field | Notes |
|---|---|
| `client_id` | A UUID (`registration.go:110`, `217`). |
| `client_secret` | Present only for confidential clients. A public client gets none: "Public clients authenticate with PKCE alone and never receive a secret" and the JSON tag is `omitempty` (`registration.go:108-121`, `codersdk/oauth2.go:663`). |
| `client_id_issued_at` | Unix seconds. |
| `client_secret_expires_at` | Always `0` ("No expiration"), so it is omitted by `omitempty` (`registration.go:220`, `codersdk/oauth2.go:665`). |
| `redirect_uris`, `client_name`, `client_uri`, `logo_uri`, `tos_uri`, `policy_uri`, `jwks_uri`, `jwks`, `software_id`, `software_version`, `contacts` | Echo of stored values. |
| `grant_types`, `response_types`, `token_endpoint_auth_method`, `scope` | Stored values after defaults and scope filtering. |
| `registration_access_token` | Returned only here. Generated with `apikey.GenerateSecret(secretLength)` where `secretLength = 40`. Stored hashed (`registration.go:124`, `167`, `649-651`, `coderd/oauth2provider/secrets.go:20`). |
| `registration_client_uri` | `{accessURL}/oauth2/clients/{client_id}` (`registration.go:171`). |

Client management (RFC 7592), all authenticated only by `Authorization: Bearer {registration_access_token}` (`coderd/coderd.go:1333-1341`, `registration.go:539-614`):

| Method and path | Result |
|---|---|
| `GET /oauth2/clients/{client_id}` | 200 `OAuth2ClientConfiguration`. Never returns the secret or the registration access token (`registration.go:245-305`). |
| `PUT /oauth2/clients/{client_id}` | Full replacement with the same body shape as registration. Cannot move a client between public and confidential (`registration.go:308-475`, `381-406`). |
| `DELETE /oauth2/clients/{client_id}` | 204. Deletes the client "and all associated data (tokens, secrets, etc.)" (`registration.go:478-536`). |

Registration writes an audit log entry (`registration.go:75-81`).

INFERRED: because registration is per deployment and the response is the only time the app sees `registration_access_token`, the app should store `client_id` and `registration_access_token` in the Keychain keyed by deployment URL and reuse the `client_id` on later sign-ins. Nothing in the server deduplicates repeated registrations (`registration.go:110` always generates a new UUID).

### 2.3 Authorization request

Open this URL in a browser context that can hold the user's Coder session cookie:

```text
GET {authorization_endpoint}
  ?response_type=code
  &client_id={client_id}
  &redirect_uri={one registered URI}
  &state={random}
  &code_challenge={BASE64URL(SHA256(code_verifier)) without padding}
  &code_challenge_method=S256
  &scope={space separated, optional}
  &resource={absolute URI, optional}
```

Middleware order: provider gate, no-store, rate limit, app lookup by `client_id`, then `apiKeyMiddlewareRedirect` (`coderd/coderd.go:1299-1307`).

| Parameter | Rule | Source |
|---|---|---|
| `client_id` | Required. Must be a UUID of a registered app. Read from the query string first. | `coderd/oauth2provider/authorize.go:334`, `coderd/httpmw/oauth2.go:470-500` |
| `response_type` | Required. Only `code`. Anything else redirects with `unsupported_response_type`. | `authorize.go:250-254`, `687-692` |
| `redirect_uri` | Optional. Omitted means the first registered URI. If sent it "must match one of the application's registered redirect URIs; only the port of a loopback URI may differ". If it was sent here, the same value must be sent at token exchange. | `authorize.go:515`, `coderd/httpapi/queryparams.go:225-249`, `authorize.go:835`, `coderd/oauth2provider/tokens.go:584-590` |
| `state` | Optional. Echoed back unchanged on success and on error whenever it was sent. A SHA-256 of it is stored with the code. | `authorize.go:516`, `559-561`, `834`, `858-869` |
| `code_challenge` | Required for `response_type=code`. "must be 43 to 128 characters from the unreserved character set [A-Za-z0-9-._~]". | `authorize.go:359-372`, `coderd/oauth2provider/pkce.go:9-46` |
| `code_challenge_method` | Optional, defaults to `S256` on POST. `plain` is rejected: "code_challenge_method 'plain' is not supported; use 'S256'". Other values: "unsupported code_challenge_method: {value}". | `authorize.go:697-701`, `779-788`, `codersdk/oauth2_validation.go:347-363` |
| `scope` | Optional, split on whitespace. See section 4 for names and negotiation. | `authorize.go:346`, `149-195` |
| `resource` | Optional RFC 8707 indicator. "must be an absolute URI without fragment". Stored on the code, becomes the token audience. See section 3.3 before using it. | `authorize.go:374-380`, `831`, `tokens.go:906-925` |
| anything else | Ignored (logged at debug). A repeated known parameter is rejected. | `authorize.go:382-388` |

PKCE verification is S256 only: `BASE64URL-ENCODE(SHA256(ASCII(code_verifier))) == code_challenge` using unpadded URL-safe base64 (`pkce.go:48-59`).

### 2.4 What the user sees

Not signed in: `apiKeyMiddlewareRedirect` has `RedirectToLogin: true` (`coderd/coderd.go:1122-1132`). The server answers HTTP 303 to `/login?message={reason}&redirect={original path and query}` (`coderd/httpmw/apikey.go:1121-1147`). The login page is the normal dashboard sign-in (password, GitHub, OIDC as configured). After sign-in the SPA detects `redirectTo.startsWith("/oauth2/authorize")` and sets `location.href` so the browser re-requests the authorize URL from the backend (`site/src/pages/LoginPage/LoginPage.tsx:31-33`, `47-56`, `75-82`).

Signed in: `GET /oauth2/authorize` renders the static consent page `site/static/oauth2allow.html` (`authorize.go:722-734`). The handler validates everything first, so a request that cannot succeed never renders the page (`authorize.go:694-714`).

Consent page strings, verbatim (`site/static/oauth2allow.html`):

| Element | Text | Line |
|---|---|---|
| `<title>` | `Application {{.AppName}}` | 9 |
| Heading | `Authorize {{ .AppName }}` | 130 |
| Body when scopes are listed | `Allow {{ .AppName }} to access your {{ .Username }} account with these permissions?` | 132-136 |
| Scope list | one `<li>` per granted scope name, raw technical names | 139-143 |
| Disclaimer | `These are technical permission names. Grant them only to an application you trust.` | 146-149 |
| Body when the grant is unrestricted | `Allow {{ .AppName }} to have full access to your {{ .Username }} account?` | 151-154 |
| Primary button | `Allow` | 159 |
| Secondary link | `Cancel` | 161 |
| After Allow | `{appName} is now authorized to access your account. This window can now be closed.` then the form submits after 500 ms | 185-194 |
| After Cancel | `{appName} was denied access to your account. This window can now be closed.` then navigation after 500 ms | 196-205 |

The page shows the app icon plus `+` plus the Coder logo when the app has an icon (`oauth2allow.html:123-129`). `Username` is the signed-in user's `FriendlyName` (`authorize.go:731`). The grant is "unrestricted" when the negotiated scope contains `coder:all`, in which case no scope list is shown (`authorize.go:224-235`).

Allow is an HTML form `POST` to the same URL with a hidden `csrf_token` (`oauth2allow.html:157-160`). CSRF is enforced on `/oauth2/authorize` (`coderd/httpmw/csrf.go:67-74`). The native app never issues this POST itself. Cancel is a plain link to the redirect URI carrying `error=access_denied` (`authorize.go:716-720`).

NOT FOUND: any way to skip the consent page for a previously approved app (no `prompt` handling, no remembered-consent check in `ShowAuthorizePage`, `authorize.go:626-736`).

INFERRED: on iOS this means `ASWebAuthenticationSession` (or equivalent) pointed at the authorize URL with the registered custom scheme as the callback scheme. Nothing in the server is specific to that API.

### 2.5 Redirect back

Both outcomes are HTTP 302 to the callback (`authorize.go:609-611`, `852-854`). Query parameters already present on the registered URI are kept, except `code`, `error`, `error_description` and `state`, which are stripped before the response values are set (`authorize.go:540-564`).

Success (`authorize.go:592-597`):

```text
{redirect_uri}?code={code}&state={state}
```

- `code` format is `coder_{10 char prefix}_{40 char secret}` (`coderd/oauth2provider/secrets.go:44-85`).
- The code expires 10 minutes after issue (`authorize.go:819-826`).
- Issuing a new code deletes any earlier unredeemed code for the same app and user (`authorize.go:806-813`).
- The code carries the negotiated scope, the PKCE challenge, the `resource`, and the `redirect_uri` if one was sent (`authorize.go:827-839`).

Error (`authorize.go:584-590`):

```text
{redirect_uri}?error={code}&error_description={text}&state={state}
```

`error_description` is restricted to printable ASCII, with `"` rewritten to `'`, and capped at 2048 bytes plus ` (truncated)` (`authorize.go:237-248`, `566-582`).

Errors that are not delivered to the callback: if the failure involves the `redirect_uri` or the `client_id`, the answer stays on the server as an HTML error page (GET) or JSON (POST) (`authorize.go:296-322`, `664-670`, `759-760`). The user sees a page titled `Invalid Query Parameters` with `One or more query parameters are missing or invalid.` and a `Back to site` button (`authorize.go:631-645`, `669-670`). The native app receives no callback in that case and must treat a dismissed browser session as failure.

### 2.6 Token exchange

```http
POST {token_endpoint}
Content-Type: application/x-www-form-urlencoded

grant_type=authorization_code
&client_id={client_id}
&code={code}
&code_verifier={verifier}
&redirect_uri={same value as in the authorize request, if one was sent}
```

No API key is required: "will be called from an unauthorized client" (`coderd/coderd.go:1318-1320`). Form fields read (`tokens.go:185-195`): `grant_type`, `client_id`, `client_secret`, `code`, `redirect_uri`, `refresh_token`, `code_verifier`, `resource`, `scope`. Unknown fields are ignored and a repeated known field is rejected (`tokens.go:242-252`).

Rules:

- `client_id` may be in the query string, the form body or the HTTP Basic username. The app-lookup middleware checks them in that order (`coderd/httpmw/oauth2.go:470-493`).
- A public client sends no `client_secret`: "Public clients have no secret; PKCE is their proof of possession" (`tokens.go:210-217`, `541-552`).
- `client_secret` in the URL query string is refused for every client (`tokens.go:366-371`).
- `code_verifier` must be 43 to 128 unreserved characters or the request is `invalid_request` (`tokens.go:218-229`). A well-formed but wrong verifier is `invalid_grant` and the code is deleted, so the app cannot retry with the same code (`tokens.go:592-609`, `510-531`).
- If `redirect_uri` was sent at authorize it must be byte-equal here (`tokens.go:584-590`). If it is sent here it must still match a registered URI (`tokens.go:231-232`).
- `resource` must be identical to the authorize value, and must be absent if it was absent at authorize (`tokens.go:611-623`).
- Optional `scope` may only narrow the grant for this access token (`tokens.go:636-642`, `96-138`).
- The code is single use and is spent in the same transaction that creates the token (`tokens.go:686-700`).

Success: HTTP 200 JSON `OAuth2TokenResponse` (`tokens.go:741-748`, `codersdk/oauth2.go:469-478`):

```json
{
  "access_token": "{10 chars}-{22 chars}",
  "token_type": "Bearer",
  "expires_in": 86400,
  "refresh_token": "coder_{10 chars}_{40 chars}",
  "scope": "coder:all",
  "expiry": "2026-11-20T15:19:28Z"
}
```

| Field | Fact | Source |
|---|---|---|
| `access_token` | A normal Coder API key, `{keyID}-{keySecret}` with a 10 character ID and a 22 character secret, login type `oauth2_provider_app`. Opaque, not a JWT. | `coderd/apikey/apikey.go:54-63`, `102`, `tokens.go:657-665`, `coderd/httpmw/apikey.go:1092-1113`, `codersdk/apikey.go:39`, `docs/admin/integrations/oauth2-provider/security.md:41` |
| `token_type` | `Bearer` | `tokens.go:743`, `codersdk/oauth2.go:375` |
| `expires_in` | Seconds until the key's `ExpiresAt`. Lifetime is `Sessions.DefaultDuration`: flag `--session-duration`, env `CODER_SESSION_DURATION`, default 24 hours. | `tokens.go:661`, `745`, `codersdk/deployment.go:957-958`, `3890-3894` |
| `expiry` | Absolute timestamp, "not part of RFC 6749 but is included for compatibility". | `tokens.go:747`, `codersdk/oauth2.go:475-477` |
| `refresh_token` | `coder_{prefix}_{secret}`. Lifetime is `Sessions.RefreshDefaultDuration` (flag `--default-oauth-refresh-lifetime`, env `CODER_DEFAULT_OAUTH_REFRESH_LIFETIME`, default 30 days), falling back to the session duration when it is 0. | `tokens.go:650-653`, `680-684`, `codersdk/deployment.go:3569-3577` |
| `scope` | The scope of this access token (after any narrowing). | `tokens.go:746` |

Two behaviours that differ from what `expires_in` suggests:

- Sliding expiry. On each authenticated request, for any key whose login type is not `token`, the server extends `ExpiresAt` to `now + lifetime` once less than `lifetime - 1h` remains, unless `--disable-session-expiry-refresh` is set (`coderd/httpmw/apikey.go:471-481`, `codersdk/deployment.go:3901-3904`). INFERRED: an OAuth2 access token that is used regularly outlives its `expires_in`. Treat HTTP 401 as the authoritative expiry signal.
- One token per app and user. "For now, we allow only one token per app and user at a time." The token name is `{userID}_{appID}_oauth_session_token` and a code exchange deletes the previous key of that name (`tokens.go:656-665`, `702-712`). INFERRED: two devices that share one `client_id` and the same user invalidate each other on sign-in. Per-install DCR avoids this.

### 2.7 Refresh

```http
POST {token_endpoint}
Content-Type: application/x-www-form-urlencoded

grant_type=refresh_token
&client_id={client_id}
&refresh_token={refresh_token}
```

Handler: `tokens.go:751-902`.

- Public clients send only `client_id` (`tokens.go:752-756`, `docs/admin/integrations/oauth2-provider/token-management.md:38-47`).
- The token must belong to the `client_id` presented (`tokens.go:776-784`).
- Rotation: the presented refresh token is invalidated and a new access token and a new refresh token are returned on every refresh. The old API key row is deleted, which "cascades to the token" (`tokens.go:845-889`). The old access token stops working at the same moment.
- Reuse detection: of two concurrent refreshes with the same token, only one succeeds. The other gets `invalid_grant` "The refresh token is invalid or expired" (`tokens.go:847-858`, `472-475`). INFERRED: serialize refreshes in the app and persist the new pair before using it.
- The new refresh token gets a fresh lifetime from now (`tokens.go:838-843`).
- Optional `scope` narrows the new access token only. The stored grant is unchanged and "a refresh cannot widen a grant" (`tokens.go:799-802`, `879-883`, `59`).
- Optional `resource` must equal the original audience (`tokens.go:791-797`).
- Narrowing an app's registered scopes later does not break refresh (`tokens.go:66-68`).
- The response shape is the same as for the code exchange (`tokens.go:894-901`).

A refresh token can outlive its access token: "An expired API key can be refreshed if this token is not yet expired" (`coderd/database/dump.sql:3075`).

### 2.8 Revocation (sign out in the app)

```http
POST {revocation_endpoint}
Content-Type: application/x-www-form-urlencoded

token={refresh_token or access_token}&client_id={client_id}
```

Handler: `coderd/oauth2provider/revoke.go:70-185`. Fields: `token` (required), `token_type_hint`, `client_id`, `client_secret` (`revoke.go:39-44`). NOT FOUND: any use of `token_type_hint`; the handler decides by prefix, a token starting with `coder_` is treated as a refresh token and anything else as an access token (`revoke.go:134-137`).

- Public clients present no secret (`revoke.go:109-116`).
- Revoking a refresh token deletes the associated API key, which removes the access token too (`revoke.go:216-222`). Revoking an access token deletes the API key, and the refresh token row goes with it (`revoke.go:272-277`, `coderd/database/dump.sql:5881-5882`).
- Returns HTTP 200 with an empty body on success, and also when the token is unknown, belongs to another client, or is not an OAuth2 token (`revoke.go:148-165`, `182-183`).
- A token that cannot be parsed returns 400 `invalid_request` "Invalid token format" (`revoke.go:166-173`).

Alternative: `DELETE {base}/oauth2/tokens?client_id={client_id}` authenticated with the user's API key removes all of this user's codes and tokens for that app and returns 204 (`coderd/coderd.go:1314-1317`, `revoke.go:282-313`).

### 2.9 What invalidates tokens from outside the app

| Event | Effect on the app's tokens | Source |
|---|---|---|
| User signs out of the web dashboard | `POST /api/v2/users/logout` deletes only the API key that made the request, then deletes every API key of that user whose scopes include `coder:application_connect`. An OAuth2 key is untouched unless it was granted `coder:application_connect`. | `coderd/userauth.go:710-738`, `coderd/database/queries/apikeys.sql:109-114` |
| The native app itself calls `POST /api/v2/users/logout` with its access token | Deletes its own API key. The refresh token row is removed by the foreign key cascade. | `coderd/userauth.go:711-716`, `coderd/database/dump.sql:5881-5882` |
| User revokes the app on the web | `DELETE /oauth2/tokens?client_id=` deletes the token rows. A database trigger then deletes the matching API keys. | `revoke.go:297-303`, `coderd/database/dump.sql:1000-1009`, `5546` |
| Admin deletes the application | `DELETE /api/v2/oauth2-provider/apps/{app}` cascades to codes, secrets and tokens, and the trigger deletes the API keys. "it revokes every token issued under it, for every user". Later token requests get 401 `invalid_client`. | `coderd/oauth2provider/apps.go:380-404`, `coderd/database/dump.sql:5873`, `5879`, `5885`, `docs/admin/integrations/oauth2-provider/token-management.md:83-85`, `coderd/httpmw/oauth2.go:426-428` |
| Client deletes itself with RFC 7592 | Same cascade. | `registration.go:522-524` |
| Admin disables DCR | Nothing. "Disabling only blocks new self-registrations." | `docs/admin/integrations/oauth2-provider/index.md:185-187` |
| Admin disables the provider | Access tokens "keep authenticating to the regular Coder API while the OAuth2 refresh and revocation endpoints return 404". | `docs/admin/integrations/oauth2-provider/index.md:53-56` |
| User is suspended or dormant | API requests return 401 `User is not active (status = "...")`. Dormant users are reactivated on the standard API middleware. | `coderd/httpmw/apikey.go:750-771`, `coderd/coderd.go:1108-1120` |

## 3. Calling the API with the token

### 3.1 Which header

Token extraction order (`coderd/httpmw/apikey.go:1015-1058`):

1. Cookie `coder_session_token`
2. Query parameter `coder_session_token`
3. Header `Coder-Session-Token`
4. Header `Authorization: Bearer {token}` (scheme compared case-insensitively)
5. Query parameter `access_token`

Names: `codersdk/client.go:35`, `39`. The docs example uses `Authorization: Bearer $ACCESS_TOKEN` (`docs/admin/integrations/oauth2-provider/integration-patterns.md:113-121`). Either header works for an OAuth2 access token.

A cookie wins over both headers. INFERRED: give the app's `URLSession` no cookie storage, so a stray `coder_session_token` cookie can never shadow the header or turn on CSRF checks (section 3.4).

For comparison, the web dashboard authenticates with the session cookie plus an `X-CSRF-TOKEN` header, and only sets `Coder-Session-Token` in embedded contexts (`site/src/api/api.ts:4396-4399`, `4463-4465`).

### 3.2 OAuth2 access tokens are refused in the query string

If the key's login type is `oauth2_provider_app` and the token appears only in `coder_session_token` or `access_token` query parameters, the request is treated as unauthenticated: 401 with message `OAuth2 access token in the URL query string was ignored.` (`coderd/httpmw/apikey.go:613-638`, `158-160`, `1070-1090`). "Coder session tokens still work in the query string because browsers cannot set headers on WebSocket connections."

### 3.3 Audience check

For every OAuth2 key the API middleware loads the token row and, if it has an audience (the `resource` sent at authorize), compares it after URI normalization with the deployment access URL. A mismatch returns 403 `Token audience validation failed` (`coderd/httpmw/apikey.go:735-748`, `780-812`, `962-981`). A token with no audience passes "for backward compatibility" (`apikey.go:790-793`). INFERRED: omit `resource`, or send exactly the `issuer` value, when the token is meant for `/api/v2`.

### 3.4 WebSocket routes

The web opens sockets with the browser cookie, or with `?coder_session_token=` when a header token is set (`site/src/api/api.ts:4419-4437`). The second form does not work for an OAuth2 token (section 3.2). A native client must put `Authorization: Bearer` or `Coder-Session-Token` on the upgrade request, which is what the Go SDK does for the terminal (`codersdk/workspacesdk/workspacesdk.go:459-467`).

Origin: API sockets are accepted with `websocket.Accept(rw, r, nil)` (for example `coderd/workspaces.go:2396`, `coderd/httpapi/httpapi.go:501`). The terminal socket sets `OriginPatterns` to the dashboard and access URL hosts (`coderd/workspaceapps/proxy.go:826-834`). NOT FOUND: the Origin verification rules themselves, which live in the `github.com/coder/websocket` dependency and are not vendored in this repository (module cache was not available). INFERRED: send no `Origin` header, or one whose host equals the deployment host.

### 3.5 CSRF and CORS middleware

CSRF (`coderd/httpmw/csrf.go:19-126`, mounted globally at `coderd/coderd.go:1220`) is exempt when any of these holds:

- The method is GET ("All GET requests are exempt by default", `csrf.go:43-44`).
- The path is outside `/api` and `/oauth2/authorize` (`csrf.go:71-74`).
- The request has no `coder_session_token` cookie: "If no cookie is present, then there is no risk of CSRF" (`csrf.go:76-81`).
- An `Authorization: Bearer` header is present (`csrf.go:110-114`).

A header-only native client is therefore never subject to CSRF. A failure would be HTTP 400 plain text `Something is wrong with your CSRF token. Please refresh the page. If this error persists, try clearing your cookies.` (`csrf.go:40`).

CORS only affects browsers. `/oauth2/*` except `/oauth2/authorize`, and `/.well-known/oauth-*`, are permissive; the rest of the API allows no cross-origin use by default (`coderd/httpmw/cors.go:32-106`).

### 3.6 Scope enforcement

The key's scopes become the RBAC scope of the request subject (`coderd/httpmw/apikey.go:519-520`). "A token can never do more than its user can" and is "bounded by the scope negotiated when the user authorized it" (`docs/admin/integrations/oauth2-provider/scopes.md:5-6`). A request outside the scope gets 403, and middleware-level 401 and 403 responses carry a `WWW-Authenticate: Bearer realm="coder", ...` header (`coderd/httpmw/apikey.go:662-665`, `920-960`).

### 3.7 Common failure responses on API calls

Standard error body is `codersdk.Response`: `message`, `detail`, `validations[]` (`codersdk/client.go:793-816`).

| Status | `message` | When | Source |
|---|---|---|---|
| 401 | `You are signed out or your session has expired. Please sign in again to continue.` | No token, malformed token, unknown key, wrong secret, expired key. `detail` says which. | `coderd/httpmw/apikey.go:149`, `557-611`, `308-316` |
| 401 | `OAuth2 access token in the URL query string was ignored.` | Section 3.2. | `apikey.go:631-637` |
| 401 | `User is not active (status = "..."). Contact an admin to reactivate your account.` | Suspended user. | `apikey.go:767-771` |
| 403 | `Token audience validation failed` | Section 3.3. | `apikey.go:744-746` |
| 429 | Rate limit. `/api/v2` allows 512 requests per minute by default. | | `coderd/coderd.go:465-467`, `1153`, `1471` |

Every response carries header `X-Coder-Build-Version` (`coderd/coderd.go:1197-1202`, `codersdk/client.go:109`).

## 4. Scopes

### 4.1 Names a client can request

`scopes_supported` and `GET /api/v2/auth/scopes` (unauthenticated, returns `{"external": [...]}`) both come from `rbac.ExternalScopeNames()` (`coderd/oauth2provider/metadata.go:39`, `coderd/coderd.go:1478`, `coderd/scopes_catalog.go:20-30`, `codersdk/scopes_catalog.go:3-5`). The full set (`coderd/rbac/scopes_catalog.go:14-98`, `198-216`):

| Group | Names |
|---|---|
| Special | `coder:all`, `coder:application_connect` |
| Composite | `coder:workspaces.create`, `coder:workspaces.operate`, `coder:workspaces.delete`, `coder:workspaces.access`, `coder:templates.build`, `coder:templates.author`, `coder:apikeys.manage_self` |
| Workspaces | `workspace:read`, `workspace:create`, `workspace:update`, `workspace:delete`, `workspace:ssh`, `workspace:start`, `workspace:stop`, `workspace:application_connect`, `workspace:*` |
| Templates | `template:read`, `template:create`, `template:update`, `template:delete`, `template:use`, `template:*` |
| API keys | `api_key:read`, `api_key:create`, `api_key:update`, `api_key:delete`, `api_key:*` |
| Chat model configs | `chat_model_config:read`, `chat_model_config:share` |
| Files | `file:read`, `file:create`, `file:*` |
| Inbox | `inbox_notification:read`, `inbox_notification:update` |
| Users | `user:read`, `user:read_personal`, `user:update_personal`, `user:*` |
| User secrets | `user_secret:read`, `user_secret:create`, `user_secret:update`, `user_secret:delete`, `user_secret:*` |
| User skills | `user_skill:read`, `user_skill:create`, `user_skill:update`, `user_skill:delete`, `user_skill:*` |
| Organization skills | `organization_skill:read`, `organization_skill:create`, `organization_skill:update`, `organization_skill:delete`, `organization_skill:share`, `organization_skill:*` |
| Organizations | `organization:read`, `organization:update`, `organization:delete`, `organization:*` |

Aliases `all` and `application_connect` are accepted and rewritten to the `coder:` spellings (`scopes_catalog.go:107-110`, `164-169`). Retired names `task:create`, `task:read`, `task:update`, `task:delete`, `task:*` are ignored when sent beside a supported scope and rejected when they are the only scopes (`scopes_catalog.go:114-120`, `coderd/oauth2provider/authorize.go:62-84`).

What the composites expand to (`coderd/rbac/scopes.go:130-171`):

| Composite | Permissions |
|---|---|
| `coder:workspaces.create` | `template`: read, use. `workspace`: stop, start, create, update, read. `workspace_secret`: create. `organization_member`: read. |
| `coder:workspaces.operate` | `template`: read. `workspace`: stop, start, read, update. `workspace_secret`: create. `organization_member`: read. |
| `coder:workspaces.delete` | `template`: read, use. `workspace`: read, delete. `workspace_secret`: create. `organization_member`: read. |
| `coder:workspaces.access` | `template`: read. `organization_member`: read. `workspace`: read, ssh, application_connect. |
| `coder:templates.build` | `template`: read. `file`: create, read. `provisioner_jobs`: read. |
| `coder:templates.author` | `template`: read, create, update, delete, view_insights. `file`: create, read. |
| `coder:apikeys.manage_self` | `api_key`: read, create, update, delete. |

`coder:all` allows every resource and action and is "an unrestricted grant" (`coderd/rbac/scopes.go:75-88`, `docs/admin/integrations/oauth2-provider/scopes.md:12`).

### 4.2 Scope syntax and negotiation

`scope` is space separated (`authorize.go:346`). Decision table (`authorize.go:149-195`):

| App allowlist | `scope` in request | Granted |
|---|---|---|
| absent | absent | `coder:all` |
| absent | present | the request, minus retired names |
| present | absent | the whole allowlist |
| present | present | the request, which must be covered by the allowlist |

Coverage is by permission, not by name: "a ceiling of `coder:workspaces.access` covers `workspace:read`" (`authorize.go:123-128`). A request beyond the allowlist is rejected, not trimmed (`authorize.go:187-193`). The grant must also be within the approving session (`authorize.go:197-211`).

What the consent page lists: the granted names verbatim, or the full-access sentence when the grant contains `coder:all` (`authorize.go:224-235`, `site/site.go:802-815`).

## 5. Post-sign-in bootstrap

These are the requests the dashboard makes on load (`site/src/contexts/auth/AuthProvider.tsx:44-54`, `site/src/modules/dashboard/DashboardProvider.tsx:41-45`). Send each with the access token header.

| Purpose | Request | `api.ts` function | Response fields the app needs |
|---|---|---|---|
| Build info and version | `GET /api/v2/buildinfo` (no auth required) | `getBuildInfo` (`site/src/api/api.ts:1587-1590`) | `version`, `external_url`, `dashboard_url`, `telemetry`, `oauth2_provider`, `workspace_proxy`, `agent_api_version`, `provisioner_api_version`, `upgrade_message`, `deployment_id`, `webpush_public_key` (`codersdk/deployment.go:5460-5489`, `coderd/coderd.go:763-775`, `1480`) |
| Current user | `GET /api/v2/users/me` | `getAuthenticatedUser` (`api.ts:522-523`) | `id`, `username`, `name`, `avatar_url`, `email`, `created_at`, `updated_at`, `last_seen_at`, `status`, `login_type`, `is_service_account`, `organization_ids`, `roles[]`, `has_ai_seat` (`codersdk/users.go:68-103`, route `coderd/coderd.go:1766`, `coderd/users.go:778`) |
| Organizations | `GET /api/v2/organizations` | `getOrganizations` (`api.ts:813-818`) | array of `id`, `name`, `display_name`, `icon`, `description`, `created_at`, `updated_at`, `is_default`, `default_org_member_roles` (`codersdk/organizations.go:44-62`, route `coderd/coderd.go:1563-1567`). `GET /api/v2/users/me/organizations` also exists (`api.ts:820-823`, `coderd/coderd.go:1803-1806`). |
| Experiments | `GET /api/v2/experiments` | `getExperiments` (`api.ts:1933-1937`) | JSON array of enabled experiment name strings, evaluated per user and served `no-store` (`coderd/experiments.go:23-36`, `coderd/coderd.go:1497-1501`). Known names: `codersdk/deployment.go:5528-5545`. |
| Permissions, including Agents | `POST /api/v2/authcheck` | `checkAuthorization` (`api.ts:566-575`) | object mapping each check key to a boolean (`codersdk/authorization.go:8`) |

The web also loads `GET /api/v2/entitlements` and `GET /api/v2/appearance` in the same provider (`DashboardProvider.tsx:41-43`). `getEntitlements` treats a 404 as "no licence, all features disabled" (`api.ts:1910-1927`); the route is registered in the enterprise router (`enterprise/coderd/coderd.go:381`).

### 5.1 The authcheck request

Request type (`codersdk/authorization.go:13-59`):

```json
{
  "checks": {
    "<any key>": {
      "object": {
        "resource_type": "<rbac resource>",
        "owner_id": "<user id or 'me'>",
        "organization_id": "<uuid>",
        "resource_id": "<uuid>",
        "any_org": true
      },
      "action": "<rbac action>"
    }
  }
}
```

The dashboard sends all entries of `site/permissions.json` (45 checks) in one call as `{ checks: permissionChecks }` (`site/src/contexts/auth/AuthProvider.tsx:48-52`, `site/src/modules/permissions/index.ts:14-16`).

The Agents check, verbatim from `site/permissions.json:162-165`:

```json
{
  "checks": {
    "createChat": {
      "object": { "resource_type": "chat", "any_org": true, "owner_id": "me" },
      "action": "create"
    }
  }
}
```

Response: `{"createChat": true}` or `false`. The navbar shows the `Agents` link to `/agents` only when `permissions.createChat` is true (`site/src/modules/dashboard/Navbar/Navbar.tsx:65`, `site/src/modules/dashboard/Navbar/NavbarView.tsx:182-191`). The workspaces page uses the same flag to decide whether to query chats by workspace (`site/src/pages/WorkspacesPage/WorkspacesPage.tsx:137-144`).

Server behaviour: `owner_id: "me"` is replaced by the caller's ID, at most 10 checks may carry `resource_id`, `resource_type` is required, and the result "factor[s] in the current user's roles and the API key scopes" (`coderd/authorize.go:181-182`, `210-258`).

NOT FOUND: an experiment or build-info flag that gates the Agents nav item. The only condition in `NavbarView.tsx:182` is `canCreateChat`.

## 6. Every OAuth2 error the server can return

Body shape for JSON errors is `{"error": "...", "error_description": "..."}` (`codersdk/oauth2.go:448-452`, `coderd/httpapi/httpapi.go:582-593`). A 401 `invalid_client` also sets `WWW-Authenticate: Basic realm="coder"` (`httpapi.go:585-587`).

### 6.1 All `/oauth2/**` and discovery routes

| HTTP | `error` | When | Source |
|---|---|---|---|
| 404 | (generic route 404, not OAuth2 shaped) | Provider disabled | `coderd/httpmw/oauth2provider.go:15-25` |
| 429 | `temporarily_unavailable` | More than 60 requests per minute | `coderd/httpmw/ratelimit.go:49-65` |

### 6.2 Client lookup (authorize, tokens, revoke)

| HTTP | `error` | `error_description` | When | Source |
|---|---|---|---|---|
| 400 | `invalid_request` | `Missing client_id parameter` | No `client_id` in query, form or Basic | `coderd/httpmw/oauth2.go:418-420`, `494-497` |
| 401 | `invalid_client` | `The client credentials are invalid` | `client_id` is not a UUID, or no such app (also after the app is deleted) | `oauth2.go:422-428`, `500-510` |
| 413 | `invalid_request` | `Maximum request body size is {n} bytes.` | Form body over 4 MiB | `oauth2.go:430-432`, `coderd/httpapi/httpapi.go:603-607` |

### 6.3 `GET` and `POST /oauth2/authorize`

Delivered by 302 to the callback unless noted.

| `error` | `error_description` | When | Source |
|---|---|---|---|
| `invalid_request` | `Invalid query params: {field}: {detail}; ...` | Missing or malformed `response_type`, `client_id`, `code_challenge`, `state`, or several fields at once | `authorize.go:390-401`, `289-294` |
| `invalid_target` | `Invalid query params: resource: must be an absolute URI without fragment` | `resource` is the only invalid field | `authorize.go:402-409` |
| `unsupported_response_type` | `Only response_type=code is supported` | `response_type` is not `code` | `authorize.go:687-692`, `772-777` |
| `invalid_request` | `code_challenge_method 'plain' is not supported; use 'S256'` or `unsupported code_challenge_method: {value}` | Bad PKCE method | `authorize.go:697-701`, `784-788`, `codersdk/oauth2_validation.go:354-360` |
| `invalid_scope` | `'{name}': unknown or unsupported scope` | Name outside the catalog, or only retired names | `authorize.go:34`, `76-82`, `221` |
| `invalid_scope` | `none of the scopes registered for this app are supported by this deployment; change the app's registered scopes to supported ones` | The app's allowlist has no grantable name | `authorize.go:39`, `174-181` |
| `invalid_scope` | `"{name}": scope requests permissions beyond this app's allowed scopes` | Request exceeds the allowlist | `authorize.go:41`, `191-193` |
| `invalid_scope` | `"{name}": scope requests permissions beyond the signed-in session` | Approving session is itself scoped | `authorize.go:46`, `207-209` |
| `invalid_scope` | `the signed-in session is restricted to an allow list; authorize from an unrestricted session` | Approving session has a resource allow list | `authorize.go:48`, `200-202` |
| `server_error` | `The requested scope could not be evaluated` | Scope coverage check failed internally | `authorize.go:217-222` |
| `access_denied` | `The resource owner or authorization server denied the request` | User selected Cancel | `authorize.go:716-720` |

Not delivered to the callback:

| HTTP | Shape | When | Source |
|---|---|---|---|
| 400 | GET: HTML page `Invalid Query Parameters`. POST: JSON with the code above. | The failure names `redirect_uri` (no match, unparsable) or the `client_id` is in doubt | `authorize.go:664-670`, `759-760`, `432-460` |
| 500 | GET: HTML page `Invalid Redirect URI`. POST: JSON `server_error` `One of the application's registered redirect URIs is not usable`. | A stored redirect URI is corrupt | `authorize.go:650-653`, `749-753` |
| 500 | JSON `server_error` `Failed to generate OAuth2 app authorization code` or `Failed to generate OAuth2 authorization code` | Internal failure on POST | `authorize.go:800-803`, `847-850` |
| 303 | Redirect to `/login?message=...&redirect=...` | No valid Coder session | `coderd/httpmw/apikey.go:656-660`, `1121-1147` |
| 400 | Plain text CSRF message | POST without a valid CSRF token | `coderd/httpmw/csrf.go:23-41`, `67-74` |

### 6.4 `POST /oauth2/tokens`

| HTTP | `error` | `error_description` | When | Source |
|---|---|---|---|---|
| 400 | `invalid_request` | `client_secret was sent in the URL query string; send it in the request body or the Authorization header, and rotate the secret that was exposed` | Secret in the query string | `tokens.go:32`, `366-371` |
| 400 | `invalid_request` | `Conflicting client credentials between Authorization header and request body` | Basic and form credentials differ | `tokens.go:33`, `392-395` |
| 400 | `invalid_request` | `Parameter {name} was provided more than once` | Repeated known field | `tokens.go:396-399` |
| 400 | `unsupported_grant_type` | `The grant type is missing or unsupported` | `grant_type` missing or not a known enum value | `tokens.go:402-407` |
| 400 | `unsupported_grant_type` | `The grant type "{value}" is not supported` | Known enum value other than `authorization_code` or `refresh_token` (for example `password`, `client_credentials`, `implicit`) | `tokens.go:444-448`, `codersdk/oauth2.go:270-274` |
| 400 | `invalid_request` | `Missing required parameter: code` / `client_id` / `client_secret` | First missing required field. `client_secret` only for confidential clients. | `tokens.go:409-417`, `203-217` |
| 400 | `invalid_request` | `The code_verifier parameter must be 43 to 128 characters from the unreserved character set [A-Za-z0-9-._~] (RFC 7636 section 4.1)` | Malformed verifier | `tokens.go:423-429` |
| 400 | `invalid_request` | `The request is missing required parameters or is otherwise malformed` | Other validation failures, including a missing `refresh_token`, a `redirect_uri` that matches no registered URI, or a malformed `resource` | `tokens.go:431-433`, `179-180`, `231-240` |
| 401 | `invalid_client` | `The client credentials are invalid` | Confidential client with a missing, wrong or foreign secret | `tokens.go:450-459`, `329-349` |
| 400 | `invalid_grant` | `The authorization code is invalid or expired` | Unparsable, unknown, wrong hash, other app's code, expired, `redirect_uri` mismatch, or already used | `tokens.go:460-463`, `555-590`, `692-697` |
| 400 | `invalid_grant` | `The PKCE code verifier is invalid` | Verifier does not hash to the challenge. The code is deleted. | `tokens.go:464-467`, `600-609` |
| 400 | `invalid_target` | `The resource parameter is invalid` | `resource` differs from the authorize or original value | `tokens.go:468-471`, `611-623`, `791-797` |
| 400 | `invalid_grant` | `The refresh token is invalid or expired` | Unparsable, unknown, wrong hash, other app's token, expired, or already used | `tokens.go:472-475`, `759-789`, `852-858` |
| 400 | `invalid_grant` | `'{name}': scope is not a valid API key scope` or `the grant names no scope: scope is not a valid API key scope` | Stored grant names something no key can be minted from | `tokens.go:52`, `140-161`, `481-485` |
| 400 | `invalid_grant` | `'{name}': scope is no longer allowed by this app's registered scopes; authorize again to obtain a code within the current scopes` | App allowlist narrowed between authorize and exchange | `tokens.go:55`, `69-94`, `481-485` |
| 400 | `invalid_grant` | `none of the scopes registered for this app are supported by this deployment; ...` | Allowlist became ungrantable before exchange | `tokens.go:74-79`, `481-485` |
| 400 | `invalid_scope` | `'{name}': unknown or unsupported scope` | `scope` field names something outside the catalog | `tokens.go:112-121`, `488-491` |
| 400 | `invalid_scope` | `'{name}': scope requests permissions beyond the scope originally granted; a refresh cannot widen a grant, so authorize again to obtain a broader one` | `scope` field exceeds the grant | `tokens.go:59`, `126-136`, `488-491` |
| 500 | `server_error` | `The requested scope could not be evaluated` | Coverage check failed | `tokens.go:492-495` |
| 500 | not OAuth2 shaped: `{"message":"Failed to exchange token","detail":"..."}` or `{"message":"Failed to validate form values.",...}` | Other internal errors | `tokens.go:373-380`, `496-502` |

### 6.5 `POST /oauth2/revoke`

| HTTP | `error` | `error_description` | When | Source |
|---|---|---|---|---|
| 405 | `invalid_request` | `Method not allowed` | Not POST | `revoke.go:75-79` |
| 400 | `invalid_request` | secret-in-query message as above | | `revoke.go:81-89` |
| 400 | `invalid_request` | conflicting-credentials message as above | | `revoke.go:92-95` |
| 400 | `invalid_request` | `missing token parameter` or `invalid form data: ...` | | `revoke.go:35-37`, `56-58`, `105` |
| 401 | `invalid_client` | `The client credentials are invalid` | Confidential client fails authentication | `revoke.go:116-124` |
| 400 | `invalid_request` | `Invalid token format` | Token cannot be parsed | `revoke.go:166-173` |
| 500 | `server_error` | `Internal server error` | | `revoke.go:125-130`, `174-179` |
| 200 | (empty body) | Revoked, unknown, foreign, or not an OAuth2 token | `revoke.go:148-165`, `182-183` |

### 6.6 `POST /oauth2/register` and `/oauth2/clients/{client_id}`

Same JSON shape, written by `writeOAuth2RegistrationError` (`registration.go:691-703`).

| HTTP | `error` | `error_description` | When | Source |
|---|---|---|---|---|
| 403 | `invalid_request` | `Dynamic client registration is disabled on this deployment` | DCR off | `registration.go:69-73` |
| 500 | `server_error` | `Failed to check registration availability`, `Failed to generate client credentials`, `Failed to generate registration token`, `Failed to store client registration` | Internal | `registration.go:64-67`, `116-119`, `125-128`, `207-208` |
| 413 | `invalid_request` | `Maximum request body size is {n} bytes.` | Body over 4 MiB | `registration.go:669-677` |
| 400 | `invalid_request` | `Request body must be valid JSON. {decoder error}` | Bad JSON | `registration.go:683-685` |
| 400 | `invalid_client_metadata` | validation text, for example `invalid redirect_uris: redirect URI at index 0: must name a host or a path` | `Validate()` failed | `registration.go:90-94`, `codersdk/oauth2_validation.go:41-106` |
| 400 | `invalid_client_metadata` | `invalid scope: ...` | Scope list too long, blank, or keeps no catalog name | `registration.go:95-100`, `33-50` |
| 400 | `invalid_client_id` | `Invalid client ID format` | Path `client_id` not a UUID (middleware) | `registration.go:546-551` |
| 400 | `invalid_client_metadata` | `Invalid client ID format` | Same, in the handler | `registration.go:251-256`, `321-326`, `491-496` |
| 401 | `invalid_token` | `Missing Authorization header`, `Authorization header must use Bearer scheme`, `Missing registration access token`, `Client not found`, `Invalid registration access token` | Registration access token problems | `registration.go:555-572`, `578-581`, `604-608` |
| 403 | `invalid_token` | `Client was not dynamically registered` | Admin-created app | `registration.go:590-594` |
| 400 | `invalid_client_metadata` | `token_endpoint_auth_method cannot move an existing client between public and confidential ...` | PUT tries to change client type | `registration.go:395-406` |
| 500 | `server_error` | `Failed to retrieve client`, `Client has no registration access token`, `Failed to update client`, `Failed to delete client` | Internal | `registration.go:583-584`, `597-601`, `441-443`, `526-528` |

## 7. Gaps for a native client

Only facts from code. Each item is something that blocks or complicates the flow above.

1. The provider is off by default and returns 404 everywhere when off (`codersdk/deployment.go:2838`, `coderd/httpmw/oauth2provider.go:15-25`). The app needs a clear "ask your admin to set `CODER_OAUTH2_PROVIDER_ENABLE=true`" state, detectable from `oauth2_provider: false` in `/api/v2/buildinfo`.
2. Self-registration is off by default (`coderd/database/queries/siteconfig.sql:143-147`), and a secretless public client can only be created through DCR (`coderd/oauth2provider/apps.go:239`, `docs/admin/integrations/oauth2-provider/integration-patterns.md:21`). With DCR off, the only option is an admin-created confidential app whose `client_secret` is mandatory at the token endpoint (`tokens.go:212-217`). A native app cannot keep that secret confidential.
3. No device authorization grant. `// TODO: Client creds, device code.` (`tokens.go:439`), and "No support for the device authorization grant" (`docs/admin/integrations/oauth2-provider/security.md:38`). No client credentials grant either (`security.md:37`).
4. No chat scope in the external catalog. The only chat-related names are `chat_model_config:read` and `chat_model_config:share` (`coderd/rbac/scopes_catalog.go:41-43`), while the Agents check is `chat` `create` (`site/permissions.json:162-165`). INFERRED: a token granted anything narrower than `coder:all` gets `createChat: false` and cannot use chat endpoints, because the key's scope bounds every request (`coderd/httpmw/apikey.go:520`, `coderd/authorize.go:181-182`). An app that wants Agents must be granted `coder:all`, which the consent page words as "full access" (`site/static/oauth2allow.html:151-154`).
5. Composite workspace scopes cover `template`, `workspace`, `workspace_secret` and `organization_member` only (`coderd/rbac/scopes.go:130-158`). NOT FOUND: a mapping from each dashboard endpoint in `08-workspaces.md` to the scope it needs. Looked in `coderd/rbac/scopes.go` and `coderd/rbac/scopes_catalog.go`. INFERRED: treat anything narrower than `coder:all` as unverified for the dashboard-equivalent feature set until tested against a live server.
6. One token per app and user (`tokens.go:663`, `702-712`). A shared `client_id` used on two devices by the same user logs the first device out on the second sign-in.
7. OAuth2 access tokens are ignored in the URL query string (`coderd/httpmw/apikey.go:613-638`). The web's fallback of `?coder_session_token=` on WebSockets (`site/src/api/api.ts:4427-4430`) does not work with these tokens. Everything must use headers. "A dashboard page embedded in another application and authenticated with an OAuth2 access token cannot open WebSocket connections" (`docs/admin/integrations/oauth2-provider/troubleshooting.md:180`), so an embedded web view of the dashboard is not a fallback either.
8. Consent always needs a browser with a Coder session cookie and a click on `Allow` (`coderd/coderd.go:1299-1307`, `site/static/oauth2allow.html:157-160`). NOT FOUND: an API to approve on behalf of a user, or to remember consent.
9. Some authorize failures never reach the callback (section 2.5). The app gets only a dismissed browser session.
10. A redirect URI in the bare custom scheme form `scheme:path` is rejected (`codersdk/oauth2_validation.go:148-150`). Use `scheme:/path` or `scheme://host/path`.
11. Sending `resource` binds the token to an audience that the API then checks against the access URL (`coderd/httpmw/apikey.go:735-748`). A value other than the access URL produces 403 on `/api/v2`.
12. `expires_in` is not authoritative because of sliding expiry, and that sliding can be turned off per deployment (`coderd/httpmw/apikey.go:471-481`).
13. Refresh rotates on every use and the previous access token dies immediately (`tokens.go:845-858`). A crash between receiving and persisting the new pair loses the session.
14. Web sign-out deletes every API key of the user that carries `coder:application_connect` (`coderd/database/queries/apikeys.sql:109-114`). Do not request that scope alongside others unless that side effect is acceptable.
15. Opaque tokens and no OIDC: no ID token, no `userinfo`, no introspection (`docs/admin/integrations/oauth2-provider/security.md:41`, section 2.1). Identity comes from `GET /api/v2/users/me`.
16. The login rate limit of 60 per minute applies to discovery, registration, token and revoke calls, keyed by IP when unauthenticated (`coderd/coderd.go:1272-1274`, `docs/admin/integrations/oauth2-provider/security.md:20-26`). Users behind a shared NAT share that budget.
17. Minimum supported server version could not be determined from this checkout (section 1).
