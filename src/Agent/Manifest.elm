module Agent.Manifest exposing
    ( apiVersion
    , changelog
    , encodeBoot
    , encodeNote
    , manifestVersion
    )

{-| Self-describing API manifest for LLM agents.
`scripts/node/generate-llm-guide.js` parses this module to keep
`public/llm_guide.md` and `src/Agent/GuideText.elm` in sync with the server.
Bump `manifestVersion` whenever the agent-facing API surface changes.
-}

import Json.Encode as E
import Types exposing (AgentToken, DemoNote)


apiVersion : String
apiVersion =
    "1.0.0"


manifestVersion : Int
manifestVersion =
    1


changelog : List { ver : Int, what : String, when : String }
changelog =
    [ { ver = 1
      , what = "Initial starter LLM guide system: agentGuide, secure RFC 8628 device auth (agentRequestAuth + agentPollAuth with separate user_code and device_code), agentBoot, and demo Notes CRUD (agentRead + atomic idempotent agentApply)."
      , when = "2026-11-30"
      }
    ]


encodeBoot :
    { token : AgentToken
    , notes : List DemoNote
    , rateRemaining : Int
    , rateLimitPerMinute : Int
    }
    -> E.Value
encodeBoot args =
    E.object
        [ ( "ok", E.bool True )
        , ( "api_version", E.string apiVersion )
        , ( "manifest_version", E.int manifestVersion )
        , ( "agent"
          , E.object
                [ ( "id", E.string args.token.id )
                , ( "name", E.string args.token.agentName )
                , ( "emoji", E.string args.token.agentEmoji )
                , ( "owner_email", E.string args.token.ownerEmail )
                , ( "rate_limit"
                  , E.object
                        [ ( "per_minute", E.int args.rateLimitPerMinute )
                        , ( "remaining", E.int args.rateRemaining )
                        ]
                  )
                ]
          )
        , ( "notes", E.list encodeNote args.notes )
        , ( "endpoints", E.list identity endpointCatalog )
        , ( "ops_vocabulary", E.list identity opsVocabulary )
        , ( "errors_glossary", errorsGlossary )
        , ( "changelog", E.list encodeChangelogEntry changelog )
        , ( "start_here_for_llms", E.string startHerePrompt )
        ]


encodeNote : DemoNote -> E.Value
encodeNote note =
    E.object
        [ ( "id", E.int note.id )
        , ( "title", E.string note.title )
        , ( "body", E.string note.body )
        , ( "updated_at", E.int note.updatedAt )
        ]


encodeChangelogEntry : { ver : Int, what : String, when : String } -> E.Value
encodeChangelogEntry e =
    E.object
        [ ( "ver", E.int e.ver )
        , ( "what", E.string e.what )
        , ( "when", E.string e.when )
        ]


endpointCatalog : List E.Value
endpointCatalog =
    [ ep "agentGuide"
        "NO AUTH REQUIRED. Returns the full LLM guide as JSON ({ ok, format, api_version, manifest_version, guide }). Always use curl, never WebFetch."
        (E.object [])
        (E.object
            [ ( "ok", E.bool True )
            , ( "format", E.string "markdown" )
            , ( "api_version", E.string apiVersion )
            , ( "manifest_version", E.int manifestVersion )
            , ( "guide", E.string "<full markdown guide>" )
            ]
        )
    , ep "agentRequestAuth"
        "NO AUTH REQUIRED. Start the device authorization flow. Returns a secret device_code (keep private, NEVER put in a URL), a human-verifiable user_code (XXXX-XXXX), and an authorization_url. Present the authorization_url and user_code to the human user, then poll agentPollAuth with device_code."
        (E.object [ ( "agent_name", E.string "Claude Agent" ), ( "agent_emoji", E.string "\u{1F916}" ) ])
        (E.object
            [ ( "device_code", E.string "<48-char secret>" )
            , ( "user_code", E.string "K7M2-P9QX" )
            , ( "authorization_url", E.string "http://localhost:8000/authorize?code=K7M2-P9QX" )
            , ( "expires_in", E.int 900 )
            , ( "poll_interval", E.int 5 )
            ]
        )
    , ep "agentPollAuth"
        "NO AUTH REQUIRED. Poll for the result of a device authorization using your secret device_code. Returns status: pending, slow_down, denied, expired, or approved (with single-use bearer token). Honour poll_interval."
        (E.object [ ( "device_code", E.string "<48-char secret>" ) ])
        (E.object [ ( "status", E.string "approved" ), ( "token", E.string "lsk_<id>_<secret>" ), ( "token_id", E.string "<id>" ) ])
    , ep "agentBoot"
        "ONE-CALL bootstrap (Bearer auth). Returns api_version, manifest_version, your agent identity, rate limit status, your owner's demo notes, endpoints catalog, ops vocabulary, and error glossary."
        (E.object [])
        (E.object
            [ ( "ok", E.bool True )
            , ( "api_version", E.string apiVersion )
            , ( "notes", E.string "[...]" )
            , ( "endpoints", E.string "[...]" )
            ]
        )
    , ep "agentRead"
        "Read all demo notes owned by your token's user (Bearer auth)."
        (E.object [])
        (E.object [ ( "ok", E.bool True ), ( "notes", E.string "[{ id, title, body, updated_at }]" ) ])
    , ep "agentApply"
        "Atomically apply a batch of ops to your owner's demo notes (Bearer auth). Supports tmp_id forward references (tmp:<label>) and optional per-token idempotency_key for safe retries. Max 50 ops per batch."
        (E.object
            [ ( "idempotency_key", E.string "batch-2026-11-30-001" )
            , ( "ops"
              , E.list identity
                    [ E.object [ ( "op", E.string "create_note" ), ( "tmp_id", E.string "n1" ), ( "title", E.string "Kickoff" ), ( "body", E.string "Initial note." ) ]
                    , E.object [ ( "op", E.string "update_note" ), ( "id", E.string "tmp:n1" ), ( "body", E.string "Updated note body." ) ]
                    ]
              )
            ]
        )
        (E.object [ ( "ok", E.bool True ), ( "replayed", E.bool False ), ( "id_map", E.object [ ( "n1", E.int 1 ) ] ), ( "notes", E.string "[...]" ) ])
    ]


ep : String -> String -> E.Value -> E.Value -> E.Value
ep name summary exReq exResp =
    E.object
        [ ( "name", E.string name )
        , ( "url", E.string ("/_r/" ++ name) )
        , ( "method", E.string "POST" )
        , ( "summary", E.string summary )
        , ( "example_request", exReq )
        , ( "example_response", exResp )
        ]


opsVocabulary : List E.Value
opsVocabulary =
    [ opEntry "create_note"
        "Create a new demo note owned by the token's user. Returns its server-assigned id in id_map when tmp_id is provided."
        (E.object
            [ ( "tmp_id", E.string "optional string label for forward references as tmp:<label>" )
            , ( "title", E.string "string (required, 1..120 chars)" )
            , ( "body", E.string "string (optional, default empty, max 5000 chars)" )
            ]
        )
        (E.object [ ( "op", E.string "create_note" ), ( "tmp_id", E.string "n1" ), ( "title", E.string "Hello" ), ( "body", E.string "Created by an agent." ) ])
    , opEntry "update_note"
        "Patch an existing note owned by the token's user. Omitted fields stay unchanged."
        (E.object
            [ ( "id", E.string "int or tmp:<label> (required)" )
            , ( "title", E.string "optional string (1..120 chars)" )
            , ( "body", E.string "optional string (max 5000 chars)" )
            ]
        )
        (E.object [ ( "op", E.string "update_note" ), ( "id", E.int 1 ), ( "body", E.string "Updated text." ) ])
    , opEntry "delete_note"
        "Delete an existing note owned by the token's user."
        (E.object [ ( "id", E.string "int or tmp:<label> (required)" ) ])
        (E.object [ ( "op", E.string "delete_note" ), ( "id", E.int 1 ) ])
    ]


opEntry : String -> String -> E.Value -> E.Value -> E.Value
opEntry op summary args example =
    E.object
        [ ( "op", E.string op )
        , ( "summary", E.string summary )
        , ( "args", args )
        , ( "example", example )
        ]


errorsGlossary : E.Value
errorsGlossary =
    E.object
        [ ( "400", E.string "Malformed JSON body or missing required field." )
        , ( "401", E.string "Missing, invalid, or revoked Bearer token (expected Authorization: Bearer lsk_<id>_<secret>)." )
        , ( "403", E.string "You do not own the target resource." )
        , ( "404", E.string "Target resource not found." )
        , ( "422", E.string "Validation or op execution failed; entire batch rolled back." )
        , ( "429", E.string "Rate limit exceeded; wait for Retry-After seconds before retrying." )
        ]


startHerePrompt : String
startHerePrompt =
    "Use curl (never WebFetch). All endpoints are POST /_r/<name> with Content-Type: application/json. If you need a token, call agentRequestAuth, show the human authorization_url and user_code, and poll agentPollAuth with your private device_code. Once authorized, call agentBoot once per session, then agentRead / agentApply with idempotency_key. If api_version changes, re-fetch /_r/agentGuide."
