module Env exposing (Mode(..), appBaseUrl, auth0AppClientId, auth0AppClientSecret, auth0AppTenant, logSize, mode, modelKey, slackApiToken, slackChannel, sysAdminEmail)

{-| Per-environment configuration.

Values here are the local development defaults. Set production values in the
Lamdera dashboard: <https://dashboard.lamdera.app/docs/environment>

-}


{-| Shared secret for the `getModel`, `setModel` and `getLogs` RPC endpoints
(sent as the `x-lamdera-model-key` header). The default only works locally:
in Production the RPC endpoints refuse it, so set your own in the dashboard.
-}
modelKey : String
modelKey =
    "1234567890"


{-| Optional Slack bot token and channel used by the task chain example.
Leave empty to disable Slack logging.
-}
slackApiToken : String
slackApiToken =
    ""


slackChannel : String
slackChannel =
    ""


{-| Maximum number of in-memory log entries kept by `Logger`.
-}
logSize : String
logSize =
    "2000"


{-| Auth0 application credentials. Create an application at
<https://manage.auth0.com> and set these in the Lamdera dashboard.
Never commit a real client secret.
-}
auth0AppClientId : String
auth0AppClientId =
    ""


auth0AppClientSecret : String
auth0AppClientSecret =
    ""


auth0AppTenant : String
auth0AppTenant =
    ""


{-| The account with this email gets the SysAdmin role.
-}
sysAdminEmail : String
sysAdminEmail =
    "admin@example.com"


type Mode
    = Development
    | Production


mode : Mode
mode =
    Development


{-| Public base URL used in device authorization links returned to LLM agents.
Override this in the Lamdera dashboard for production deployments (e.g.
"https://myapp.lamdera.app").
-}
appBaseUrl : String
appBaseUrl =
    "http://localhost:8000"
