module Agent.Tokens exposing
    ( RateOutcome(..)
    , bearerPrefix
    , bearerWireFormat
    , checkRate
    , constantTimeEquals
    , generateTokenIdAndSecret
    , hashSecret
    , parseBearer
    , rateLimitPerMinute
    , rateRemaining
    , ratchetEntropy
    , summarize
    , verifyBearer
    )

{-| Agent bearer tokens, constant-time verification, entropy ratcheting,
and per-minute window rate limiting.

Wire format: `lsk_<id>_<secret>`
  - `lsk_` prefix is greppable and secret-scanner friendly.
  - `<id>` is the public lookup key in `BackendModel.agentTokens`.
  - `<secret>` is a 192-bit random hex secret; only its salted SHA-256 hash
    is persisted in `BackendModel`.

-}

import Auth.PasswordHash as PasswordHash
import Bitwise
import Crypto.Hash
import Dict exposing (Dict)
import Env
import Types exposing (AgentKeySummary, AgentRateState, AgentToken, BackendModel)


bearerPrefix : String
bearerPrefix =
    "lsk_"


bearerWireFormat : String -> String -> String
bearerWireFormat id secret =
    bearerPrefix ++ id ++ "_" ++ secret


parseBearer : String -> Maybe { id : String, secret : String }
parseBearer raw =
    let
        trimmed =
            String.trim raw

        withoutScheme =
            if String.startsWith "Bearer " trimmed then
                String.dropLeft 7 trimmed |> String.trim

            else
                trimmed
    in
    if String.startsWith bearerPrefix withoutScheme then
        case String.split "_" (String.dropLeft (String.length bearerPrefix) withoutScheme) of
            id :: secretParts ->
                let
                    secret =
                        String.join "_" secretParts
                in
                if String.isEmpty id || String.isEmpty secret then
                    Nothing

                else
                    Just { id = id, secret = secret }

            _ ->
                Nothing

    else
        Nothing


hashSecret : String -> String -> String
hashSecret salt secret =
    (PasswordHash.hashPassword salt secret).hash


{-| Constant-time string comparison to avoid timing side-channels when
comparing secret hashes. Always walks the full length of both strings.
-}
constantTimeEquals : String -> String -> Bool
constantTimeEquals a b =
    let
        aCodes =
            String.toList a |> List.map Char.toCode

        bCodes =
            String.toList b |> List.map Char.toCode

        lenDiff =
            Bitwise.xor (List.length aCodes) (List.length bCodes)

        walk xs ys acc =
            case ( xs, ys ) of
                ( x :: restX, y :: restY ) ->
                    walk restX restY (Bitwise.or acc (Bitwise.xor x y))

                ( _ :: restX, [] ) ->
                    walk restX [] (Bitwise.or acc 1)

                ( [], _ :: restY ) ->
                    walk [] restY (Bitwise.or acc 1)

                ( [], [] ) ->
                    acc
    in
    walk aCodes bCodes lenDiff == 0


verifyBearer : String -> Dict String AgentToken -> Maybe AgentToken
verifyBearer authHeader tokens =
    case parseBearer authHeader of
        Just { id, secret } ->
            case Dict.get id tokens of
                Just token ->
                    if token.revokedAt /= Nothing then
                        Nothing

                    else if constantTimeEquals (hashSecret token.salt secret) token.hashedSecret then
                        Just token

                    else
                        Nothing

                Nothing ->
                    Nothing

        Nothing ->
            Nothing


{-| Advance the server-side entropy pool and derive a domain-separated,
unguessable 256-bit hex output. Mixes:
  - runtime random `entropySeed` (initialized via Random.generate at boot)
  - monotonic `entropyCounter` (guarantees uniqueness even within same ms)
  - `Env.modelKey` (server secret)
  - caller-provided `context` (timestamp, requestId, email, etc.)
-}
ratchetEntropy : String -> BackendModel -> ( String, BackendModel )
ratchetEntropy context model =
    let
        nextCounter =
            model.entropyCounter + 1

        material =
            model.entropySeed
                ++ ":"
                ++ String.fromInt nextCounter
                ++ ":"
                ++ Env.modelKey
                ++ ":"
                ++ String.fromInt model.currentTimeMillis
                ++ ":"
                ++ context

        output =
            Crypto.Hash.sha256 ("out:" ++ material)

        nextSeed =
            Crypto.Hash.sha256 ("seed:" ++ material)
    in
    ( output
    , { model
        | entropySeed = nextSeed
        , entropyCounter = nextCounter
      }
    )


generateTokenIdAndSecret : String -> { id : String, secret : String, salt : String }
generateTokenIdAndSecret highEntropySeed =
    let
        idHex =
            Crypto.Hash.sha256 ("id:" ++ highEntropySeed) |> String.left 16

        secretHex =
            (Crypto.Hash.sha256 ("secret1:" ++ highEntropySeed)
                ++ Crypto.Hash.sha256 ("secret2:" ++ highEntropySeed)
            )
                |> String.left 48

        saltHex =
            Crypto.Hash.sha256 ("salt:" ++ highEntropySeed) |> String.left 24
    in
    { id = idHex, secret = secretHex, salt = saltHex }



-- RATE LIMITING ---------------------------------------------------------------


type RateOutcome
    = Allowed AgentRateState
    | RateLimited { retryAfterMillis : Int }


rateLimitPerMinute : Int
rateLimitPerMinute =
    60


windowMillis : Int
windowMillis =
    60 * 1000


{-| Fixed 60-second window rate limiter using the current timestamp.
Resets automatically once `windowMillis` has elapsed since `windowStartMillis`.
-}
checkRate : Int -> Int -> Maybe AgentRateState -> RateOutcome
checkRate limitPerWindow nowMillis maybeState =
    case maybeState of
        Nothing ->
            Allowed { windowStartMillis = nowMillis, callsInWindow = 1 }

        Just state ->
            let
                elapsed =
                    nowMillis - state.windowStartMillis
            in
            if elapsed >= windowMillis || elapsed < 0 then
                Allowed { windowStartMillis = nowMillis, callsInWindow = 1 }

            else if state.callsInWindow >= limitPerWindow then
                RateLimited { retryAfterMillis = max 1000 (windowMillis - elapsed) }

            else
                Allowed { state | callsInWindow = state.callsInWindow + 1 }


rateRemaining : Int -> Int -> Maybe AgentRateState -> Int
rateRemaining limitPerWindow nowMillis maybeState =
    case maybeState of
        Nothing ->
            limitPerWindow

        Just state ->
            let
                elapsed =
                    nowMillis - state.windowStartMillis
            in
            if elapsed >= windowMillis || elapsed < 0 then
                limitPerWindow

            else
                max 0 (limitPerWindow - state.callsInWindow)


summarize : AgentToken -> AgentKeySummary
summarize t =
    { id = t.id
    , agentName = t.agentName
    , agentEmoji = t.agentEmoji
    , createdAt = t.createdAt
    , lastUsedAt = t.lastUsedAt
    , revoked = t.revokedAt /= Nothing
    }
