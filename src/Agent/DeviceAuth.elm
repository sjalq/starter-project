module Agent.DeviceAuth exposing
    ( approveByUserCode
    , denyByUserCode
    , expiryMillis
    , fetchPendingInfo
    , formatUserCode
    , handlePollAuth
    , handleRequestAuth
    , isExpired
    , maxPendingAuthorizations
    , minPollIntervalMillis
    , normalizeUserCode
    , pruneExpired
    , requestAuthRateLimitPerMinute
    )

{-| Secure RFC 8628-style Device Authorization flow for LLM agents.

Security properties:
  1. Separate secret `device_code` (kept ONLY by the agent for polling) and
     human-verifiable `user_code` (shown in `/authorize?code=XXXX-XXXX`).
     Seeing the URL or browser history NEVER grants the ability to poll for
     the token.
  2. Zero plaintext tokens stored at rest: approval stores only `approvedBy`
     and `approvedAtMillis`. The bearer token is minted once during
     `agentPollAuth` pickup and the pending entry is immediately deleted.
  3. Server-side ratcheted entropy pool (seeded with `Random.generate` on
     boot) mixed with `Env.modelKey`, monotonic counter, timestamp, and
     request metadata.
  4. Rate limiting on unauthenticated `agentRequestAuth`, hard cap on
     in-flight pending authorizations, automatic expiry pruning, and minimum
     poll interval (`slow_down`) on `agentPollAuth`.
  5. Explicit expiry checks on fetch, approve, deny, and poll.

-}

import Agent.RPCHelpers as RH
import Agent.Tokens as Tokens
import Array
import Crypto.Hash
import Dict
import Env
import Json.Decode as D
import Json.Encode as E
import LamderaRPC
import Types exposing (..)


expiryMillis : Int
expiryMillis =
    15 * 60 * 1000


minPollIntervalMillis : Int
minPollIntervalMillis =
    3 * 1000


recommendedPollIntervalSec : Int
recommendedPollIntervalSec =
    5


maxPendingAuthorizations : Int
maxPendingAuthorizations =
    100


requestAuthRateLimitPerMinute : Int
requestAuthRateLimitPerMinute =
    10


maxAgentNameLength : Int
maxAgentNameLength =
    60


maxAgentEmojiLength : Int
maxAgentEmojiLength =
    8


{-| Unambiguous uppercase alphabet (no 0/O/1/I/L) for human-readable user codes.
-}
userCodeAlphabet : Array.Array Char
userCodeAlphabet =
    Array.fromList (String.toList "ABCDEFGHJKMNPQRSTUVWXYZ23456789")


formatUserCode : String -> String
formatUserCode entropyHex =
    let
        alphabetLen =
            Array.length userCodeAlphabet

        pickChar idx =
            let
                pairHex =
                    String.slice (idx * 2) (idx * 2 + 2) entropyHex

                byteVal =
                    hexByteToInt pairHex
            in
            Array.get (modBy alphabetLen byteVal) userCodeAlphabet
                |> Maybe.withDefault 'X'

        chars =
            List.range 0 7 |> List.map pickChar
    in
    String.fromList (List.take 4 chars) ++ "-" ++ String.fromList (List.drop 4 chars)


hexByteToInt : String -> Int
hexByteToInt s =
    let
        hexDigit c =
            case Char.toLower c of
                '0' ->
                    0

                '1' ->
                    1

                '2' ->
                    2

                '3' ->
                    3

                '4' ->
                    4

                '5' ->
                    5

                '6' ->
                    6

                '7' ->
                    7

                '8' ->
                    8

                '9' ->
                    9

                'a' ->
                    10

                'b' ->
                    11

                'c' ->
                    12

                'd' ->
                    13

                'e' ->
                    14

                'f' ->
                    15

                _ ->
                    0
    in
    String.toList s
        |> List.foldl (\c acc -> acc * 16 + hexDigit c) 0


normalizeUserCode : String -> String
normalizeUserCode raw =
    raw
        |> String.trim
        |> String.toUpper


isExpired : Int -> PendingAuthorization -> Bool
isExpired nowMillis auth =
    nowMillis >= auth.expiresAtMillis


pruneExpired : BackendModel -> BackendModel
pruneExpired model =
    let
        nowMillis =
            model.currentTimeMillis

        activePending =
            Dict.filter (\_ auth -> not (isExpired nowMillis auth)) model.pendingAuthorizations

        activeUserIndex =
            Dict.foldl
                (\devCode auth acc -> Dict.insert auth.userCode devCode acc)
                Dict.empty
                activePending
    in
    { model
        | pendingAuthorizations = activePending
        , userCodeIndex = activeUserIndex
    }


removePending : String -> BackendModel -> BackendModel
removePending deviceCode model =
    case Dict.get deviceCode model.pendingAuthorizations of
        Just pending ->
            { model
                | pendingAuthorizations = Dict.remove deviceCode model.pendingAuthorizations
                , userCodeIndex = Dict.remove pending.userCode model.userCodeIndex
            }

        Nothing ->
            model


sanitizeAgentName : String -> String
sanitizeAgentName raw =
    let
        trimmed =
            String.trim raw

        base =
            if String.isEmpty trimmed then
                "Unnamed"

            else
                String.left (maxAgentNameLength - 6) trimmed
    in
    if String.endsWith " Agent" base then
        base

    else
        base ++ " Agent"


sanitizeAgentEmoji : String -> String
sanitizeAgentEmoji raw =
    let
        trimmed =
            String.trim raw
    in
    if String.isEmpty trimmed then
        "\u{1F916}"

    else
        String.left maxAgentEmojiLength trimmed



-- FRONTEND-FACING STATE TRANSITIONS (called from Backend.elm) -----------------


fetchPendingInfo : String -> BackendModel -> Maybe PendingAuthInfo
fetchPendingInfo rawUserCode model =
    let
        code =
            normalizeUserCode rawUserCode
    in
    Dict.get code model.userCodeIndex
        |> Maybe.andThen (\deviceCode -> Dict.get deviceCode model.pendingAuthorizations)
        |> Maybe.andThen
            (\pending ->
                if isExpired model.currentTimeMillis pending || pending.status /= PendingAuth_AwaitingApproval then
                    Nothing

                else
                    Just
                        { userCode = pending.userCode
                        , agentName = pending.agentName
                        , agentEmoji = pending.agentEmoji
                        , expiresInSeconds = max 0 ((pending.expiresAtMillis - model.currentTimeMillis) // 1000)
                        }
            )


approveByUserCode : Email -> String -> BackendModel -> ( Result String (), BackendModel )
approveByUserCode email rawUserCode model =
    let
        cleanedModel =
            pruneExpired model

        code =
            normalizeUserCode rawUserCode
    in
    case Dict.get code cleanedModel.userCodeIndex |> Maybe.andThen (\dc -> Dict.get dc cleanedModel.pendingAuthorizations) of
        Nothing ->
            ( Err "Authorization code is invalid or expired.", cleanedModel )

        Just pending ->
            if isExpired cleanedModel.currentTimeMillis pending then
                ( Err "Authorization code has expired.", removePending pending.deviceCode cleanedModel )

            else if pending.status /= PendingAuth_AwaitingApproval then
                ( Err "Authorization code was already processed.", cleanedModel )

            else
                let
                    updatedPending =
                        { pending
                            | status =
                                PendingAuth_Approved
                                    { approvedBy = email
                                    , approvedAtMillis = cleanedModel.currentTimeMillis
                                    }
                        }

                    model2 =
                        { cleanedModel
                            | pendingAuthorizations =
                                Dict.insert pending.deviceCode updatedPending cleanedModel.pendingAuthorizations
                        }
                in
                ( Ok (), model2 )


denyByUserCode : String -> BackendModel -> ( Result String (), BackendModel )
denyByUserCode rawUserCode model =
    let
        cleanedModel =
            pruneExpired model

        code =
            normalizeUserCode rawUserCode
    in
    case Dict.get code cleanedModel.userCodeIndex |> Maybe.andThen (\dc -> Dict.get dc cleanedModel.pendingAuthorizations) of
        Nothing ->
            ( Err "Authorization code is invalid or expired.", cleanedModel )

        Just pending ->
            if isExpired cleanedModel.currentTimeMillis pending then
                ( Err "Authorization code has expired.", removePending pending.deviceCode cleanedModel )

            else if pending.status /= PendingAuth_AwaitingApproval then
                ( Err "Authorization code was already processed.", cleanedModel )

            else
                let
                    updatedPending =
                        { pending | status = PendingAuth_Denied }

                    model2 =
                        { cleanedModel
                            | pendingAuthorizations =
                                Dict.insert pending.deviceCode updatedPending cleanedModel.pendingAuthorizations
                            , userCodeIndex = Dict.remove pending.userCode cleanedModel.userCodeIndex
                        }
                in
                ( Ok (), model2 )



-- RPC HANDLERS ---------------------------------------------------------------


handleRequestAuth : LamderaRPC.HttpRequest -> BackendModel -> ( LamderaRPC.RPCResult, BackendModel, Cmd msg )
handleRequestAuth req model =
    let
        nowMillis =
            model.currentTimeMillis

        rateBucketKey =
            if String.isEmpty req.sessionId then
                "anon"

            else
                req.sessionId
    in
    case Tokens.checkRate requestAuthRateLimitPerMinute nowMillis (Dict.get rateBucketKey model.agentAuthRate) of
        Tokens.RateLimited info ->
            ( RH.jsonErrorWithHeaders "agentRequestAuth"
                429
                "Too many authorization requests. Honour Retry-After."
                [ ( "Retry-After", String.fromInt (info.retryAfterMillis // 1000 + 1) ) ]
            , model
            , Cmd.none
            )

        Tokens.Allowed newRateState ->
            let
                prunedModel =
                    pruneExpired { model | agentAuthRate = Dict.insert rateBucketKey newRateState model.agentAuthRate }
            in
            if Dict.size prunedModel.pendingAuthorizations >= maxPendingAuthorizations then
                ( RH.jsonError "agentRequestAuth" 429 "Too many pending authorizations in flight. Try again later."
                , prunedModel
                , Cmd.none
                )

            else
                let
                    body =
                        RH.extractJsonBody req

                    agentName =
                        D.decodeValue (D.field "agent_name" D.string) body
                            |> Result.withDefault "Unnamed"
                            |> sanitizeAgentName

                    agentEmoji =
                        D.decodeValue (D.field "agent_emoji" D.string) body
                            |> Result.withDefault "\u{1F916}"
                            |> sanitizeAgentEmoji

                    ( entropyHex, modelWithEntropy ) =
                        Tokens.ratchetEntropy
                            ("device_auth:" ++ req.requestId ++ ":" ++ req.sessionId ++ ":" ++ agentName)
                            prunedModel

                    deviceCode =
                        Crypto.Hash.sha256 ("device_code:" ++ entropyHex)
                            |> String.left 48

                    userCode =
                        formatUserCode (Crypto.Hash.sha256 ("user_code:" ++ entropyHex))

                    pending =
                        { deviceCode = deviceCode
                        , userCode = userCode
                        , agentName = agentName
                        , agentEmoji = agentEmoji
                        , expiresAtMillis = nowMillis + expiryMillis
                        , lastPollAtMillis = Nothing
                        , status = PendingAuth_AwaitingApproval
                        }

                    model2 =
                        { modelWithEntropy
                            | pendingAuthorizations = Dict.insert deviceCode pending modelWithEntropy.pendingAuthorizations
                            , userCodeIndex = Dict.insert userCode deviceCode modelWithEntropy.userCodeIndex
                        }

                    baseUrl =
                        if String.endsWith "/" Env.appBaseUrl then
                            String.dropRight 1 Env.appBaseUrl

                        else
                            Env.appBaseUrl
                in
                ( LamderaRPC.ResultJson
                    (E.object
                        [ ( "device_code", E.string deviceCode )
                        , ( "user_code", E.string userCode )
                        , ( "authorization_url", E.string (baseUrl ++ "/authorize?code=" ++ userCode) )
                        , ( "expires_in", E.int (expiryMillis // 1000) )
                        , ( "poll_interval", E.int recommendedPollIntervalSec )
                        , ( "guide", E.string "/_r/agentGuide" )
                        ]
                    )
                , model2
                , Cmd.none
                )


handlePollAuth : LamderaRPC.HttpRequest -> BackendModel -> ( LamderaRPC.RPCResult, BackendModel, Cmd msg )
handlePollAuth req model =
    let
        body =
            RH.extractJsonBody req
    in
    case D.decodeValue (D.field "device_code" D.string) body of
        Err _ ->
            ( RH.jsonError "agentPollAuth" 400 "Body must contain { \"device_code\": \"<code>\" }"
            , model
            , Cmd.none
            )

        Ok deviceCode ->
            case Dict.get deviceCode model.pendingAuthorizations of
                Nothing ->
                    ( LamderaRPC.ResultJson
                        (E.object [ ( "status", E.string "expired" ) ])
                    , model
                    , Cmd.none
                    )

                Just pending ->
                    let
                        nowMillis =
                            model.currentTimeMillis
                    in
                    if isExpired nowMillis pending then
                        ( LamderaRPC.ResultJson
                            (E.object [ ( "status", E.string "expired" ) ])
                        , removePending deviceCode model
                        , Cmd.none
                        )

                    else
                        case pending.status of
                            PendingAuth_Denied ->
                                ( LamderaRPC.ResultJson
                                    (E.object [ ( "status", E.string "denied" ) ])
                                , removePending deviceCode model
                                , Cmd.none
                                )

                            PendingAuth_AwaitingApproval ->
                                let
                                    polledTooFast =
                                        case pending.lastPollAtMillis of
                                            Just lastPoll ->
                                                (nowMillis - lastPoll) < minPollIntervalMillis && (nowMillis - lastPoll) >= 0

                                            Nothing ->
                                                False

                                    updatedPending =
                                        { pending | lastPollAtMillis = Just nowMillis }

                                    model2 =
                                        { model
                                            | pendingAuthorizations =
                                                Dict.insert deviceCode updatedPending model.pendingAuthorizations
                                        }
                                in
                                if polledTooFast then
                                    ( LamderaRPC.ResultJson
                                        (E.object
                                            [ ( "status", E.string "slow_down" )
                                            , ( "poll_interval", E.int recommendedPollIntervalSec )
                                            ]
                                        )
                                    , model2
                                    , Cmd.none
                                    )

                                else
                                    ( LamderaRPC.ResultJson
                                        (E.object
                                            [ ( "status", E.string "pending" )
                                            , ( "poll_interval", E.int recommendedPollIntervalSec )
                                            ]
                                        )
                                    , model2
                                    , Cmd.none
                                    )

                            PendingAuth_Approved { approvedBy, approvedAtMillis } ->
                                let
                                    ( entropyHex, modelWithEntropy ) =
                                        Tokens.ratchetEntropy
                                            ("mint_token:" ++ deviceCode ++ ":" ++ approvedBy ++ ":" ++ String.fromInt approvedAtMillis)
                                            model

                                    generated =
                                        Tokens.generateTokenIdAndSecret entropyHex

                                    tokenRecord =
                                        { id = generated.id
                                        , hashedSecret = Tokens.hashSecret generated.salt generated.secret
                                        , salt = generated.salt
                                        , ownerEmail = approvedBy
                                        , agentName = pending.agentName
                                        , agentEmoji = pending.agentEmoji
                                        , createdAt = nowMillis
                                        , lastUsedAt = Nothing
                                        , revokedAt = Nothing
                                        }

                                    tokenString =
                                        Tokens.bearerWireFormat generated.id generated.secret

                                    model2 =
                                        removePending deviceCode
                                            { modelWithEntropy
                                                | agentTokens =
                                                    Dict.insert generated.id tokenRecord modelWithEntropy.agentTokens
                                            }
                                in
                                ( LamderaRPC.ResultJson
                                    (E.object
                                        [ ( "status", E.string "approved" )
                                        , ( "token", E.string tokenString )
                                        , ( "token_id", E.string generated.id )
                                        ]
                                    )
                                , model2
                                , Cmd.none
                                )
