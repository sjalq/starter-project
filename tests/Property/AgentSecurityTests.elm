module Property.AgentSecurityTests exposing (suite)

{-| Security and correctness tests for the LLM Guide & Agent Device Auth loop.
-}

import Agent.DeviceAuth as DeviceAuth
import Agent.RPC as AgentRPC
import Agent.Tokens as Tokens
import Dict
import Expect
import Fuzz
import Helpers.TestModels as TestModels
import Json.Decode as D
import Json.Encode as E
import LamderaRPC
import Logger
import RPC
import Test exposing (Test, describe, fuzz2, test)
import Types exposing (..)


makeReq : String -> List ( String, String ) -> E.Value -> LamderaRPC.HttpRequest
makeReq endpoint headers body =
    { endpoint = endpoint
    , headers = Dict.fromList headers
    , body = LamderaRPC.BodyJson body
    , sessionId = "test-session"
    , requestId = "req-1"
    }


decodeResultJson : LamderaRPC.RPCResult -> D.Decoder a -> Result String a
decodeResultJson result decoder =
    case result of
        LamderaRPC.ResultJson val ->
            D.decodeValue decoder val
                |> Result.mapError D.errorToString

        LamderaRPC.ResultRaw _ _ _ (LamderaRPC.BodyString str) ->
            D.decodeString decoder str
                |> Result.mapError D.errorToString

        _ ->
            Err "Expected JSON RPCResult"


resultStatusCode : LamderaRPC.RPCResult -> Int
resultStatusCode result =
    case result of
        LamderaRPC.ResultJson _ ->
            200

        LamderaRPC.ResultString _ ->
            200

        LamderaRPC.ResultBytes _ ->
            200

        LamderaRPC.ResultRaw code _ _ _ ->
            code


requestAuthDecoder : D.Decoder { deviceCode : String, userCode : String, authorizationUrl : String }
requestAuthDecoder =
    D.map3 (\dc uc url -> { deviceCode = dc, userCode = uc, authorizationUrl = url })
        (D.field "device_code" D.string)
        (D.field "user_code" D.string)
        (D.field "authorization_url" D.string)


suite : Test
suite =
    describe "Agent LLM Guide & Security Loop"
        [ describe "Constant-time comparison"
            [ fuzz2 Fuzz.string Fuzz.string "matches standard string equality for all inputs" <|
                \a b ->
                    Tokens.constantTimeEquals a b
                        |> Expect.equal (a == b)
            ]
        , describe "Bearer token verification"
            [ test "accepts valid token and rejects tampered secret or revoked token" <|
                \_ ->
                    let
                        generated =
                            Tokens.generateTokenIdAndSecret "high-entropy-seed-123"

                        token =
                            { id = generated.id
                            , hashedSecret = Tokens.hashSecret generated.salt generated.secret
                            , salt = generated.salt
                            , ownerEmail = "alice@example.com"
                            , agentName = "Claude Agent"
                            , agentEmoji = "\u{1F916}"
                            , createdAt = 1000
                            , lastUsedAt = Nothing
                            , revokedAt = Nothing
                            }

                        tokens =
                            Dict.singleton generated.id token

                        validHeader =
                            "Bearer " ++ Tokens.bearerWireFormat generated.id generated.secret

                        tamperedHeader =
                            "Bearer " ++ Tokens.bearerWireFormat generated.id (generated.secret ++ "x")

                        revokedTokens =
                            Dict.singleton generated.id { token | revokedAt = Just 2000 }
                    in
                    ( Tokens.verifyBearer validHeader tokens |> Maybe.map .id
                    , Tokens.verifyBearer tamperedHeader tokens
                    , Tokens.verifyBearer validHeader revokedTokens
                    )
                        |> Expect.equal ( Just generated.id, Nothing, Nothing )
            ]
        , describe "Per-minute sliding/fixed window rate limiting"
            [ test "allows up to limit, blocks at limit, and resets after 60 seconds" <|
                \_ ->
                    let
                        limit =
                            3

                        t0 =
                            100000

                        r1 =
                            Tokens.checkRate limit t0 Nothing

                        s1 =
                            case r1 of
                                Tokens.Allowed s ->
                                    Just s

                                _ ->
                                    Nothing

                        r2 =
                            Tokens.checkRate limit (t0 + 1000) s1

                        s2 =
                            case r2 of
                                Tokens.Allowed s ->
                                    Just s

                                _ ->
                                    Nothing

                        r3 =
                            Tokens.checkRate limit (t0 + 2000) s2

                        s3 =
                            case r3 of
                                Tokens.Allowed s ->
                                    Just s

                                _ ->
                                    Nothing

                        r4Blocked =
                            Tokens.checkRate limit (t0 + 3000) s3

                        r5AfterWindow =
                            Tokens.checkRate limit (t0 + 60000) s3
                    in
                    ( case r4Blocked of
                        Tokens.RateLimited _ ->
                            True

                        _ ->
                            False
                    , case r5AfterWindow of
                        Tokens.Allowed s ->
                            s.callsInWindow == 1

                        _ ->
                            False
                    )
                        |> Expect.equal ( True, True )
            ]
        , describe "Device authorization security properties"
            [ test "separates secret device_code from public user_code in authorization_url" <|
                \_ ->
                    let
                        req =
                            makeReq "agentRequestAuth" [] (E.object [ ( "agent_name", E.string "Claude" ) ])

                        ( res, _, _ ) =
                            DeviceAuth.handleRequestAuth req TestModels.emptyBackendModel
                    in
                    case decodeResultJson res requestAuthDecoder of
                        Err e ->
                            Expect.fail e

                        Ok info ->
                            ( info.deviceCode /= info.userCode
                            , String.contains info.userCode info.authorizationUrl
                            , String.contains info.deviceCode info.authorizationUrl
                            )
                                |> Expect.equal ( True, True, False )
            , test "polling with public user_code fails; only secret device_code works" <|
                \_ ->
                    let
                        req =
                            makeReq "agentRequestAuth" [] (E.object [ ( "agent_name", E.string "Claude" ) ])

                        ( res, m1, _ ) =
                            DeviceAuth.handleRequestAuth req TestModels.emptyBackendModel
                    in
                    case decodeResultJson res requestAuthDecoder of
                        Err e ->
                            Expect.fail e

                        Ok info ->
                            let
                                pollWithUserCode =
                                    makeReq "agentPollAuth" [] (E.object [ ( "device_code", E.string info.userCode ) ])

                                ( pollRes, _, _ ) =
                                    DeviceAuth.handlePollAuth pollWithUserCode m1
                            in
                            decodeResultJson pollRes (D.field "status" D.string)
                                |> Expect.equal (Ok "expired")
            , test "zero plaintext token at rest, single-use pickup, and slow_down enforcement" <|
                \_ ->
                    let
                        m0 =
                            TestModels.emptyBackendModel

                        req =
                            makeReq "agentRequestAuth" [] (E.object [ ( "agent_name", E.string "Claude" ) ])

                        ( res, m1, _ ) =
                            DeviceAuth.handleRequestAuth req m0
                    in
                    case decodeResultJson res requestAuthDecoder of
                        Err e ->
                            Expect.fail e

                        Ok info ->
                            let
                                pollReq =
                                    makeReq "agentPollAuth" [] (E.object [ ( "device_code", E.string info.deviceCode ) ])

                                -- First poll: pending
                                ( p1, m2, _ ) =
                                    DeviceAuth.handlePollAuth pollReq m1

                                -- Immediate second poll (< 3s): slow_down
                                ( p2, m3, _ ) =
                                    DeviceAuth.handlePollAuth pollReq { m2 | currentTimeMillis = m2.currentTimeMillis + 1000 }

                                -- Human approves using user_code
                                ( approveRes, m4 ) =
                                    DeviceAuth.approveByUserCode "alice@example.com" info.userCode m3

                                -- Before pickup: NO token exists yet in agentTokens
                                tokensBeforePickup =
                                    Dict.size m4.agentTokens

                                -- Agent polls after approval: receives single-use token
                                ( p3, m5, _ ) =
                                    DeviceAuth.handlePollAuth pollReq { m4 | currentTimeMillis = m4.currentTimeMillis + 5000 }

                                -- Second poll with same device_code: expired (single-use)
                                ( p4, _, _ ) =
                                    DeviceAuth.handlePollAuth pollReq m5
                            in
                            { firstPoll = decodeResultJson p1 (D.field "status" D.string)
                            , fastSecondPoll = decodeResultJson p2 (D.field "status" D.string)
                            , approveResult = approveRes
                            , tokensBeforePickup = tokensBeforePickup
                            , pickupStatus = decodeResultJson p3 (D.field "status" D.string)
                            , pickupHasPrefix = decodeResultJson p3 (D.field "token" D.string) |> Result.map (String.startsWith "lsk_")
                            , tokensAfterPickup = Dict.size m5.agentTokens
                            , secondPickupStatus = decodeResultJson p4 (D.field "status" D.string)
                            }
                                |> Expect.equal
                                    { firstPoll = Ok "pending"
                                    , fastSecondPoll = Ok "slow_down"
                                    , approveResult = Ok ()
                                    , tokensBeforePickup = 0
                                    , pickupStatus = Ok "approved"
                                    , pickupHasPrefix = Ok True
                                    , tokensAfterPickup = 1
                                    , secondPickupStatus = Ok "expired"
                                    }
            , test "expired code cannot be fetched, approved, or polled" <|
                \_ ->
                    let
                        m0 =
                            TestModels.emptyBackendModel

                        req =
                            makeReq "agentRequestAuth" [] (E.object [ ( "agent_name", E.string "Claude" ) ])

                        ( res, m1, _ ) =
                            DeviceAuth.handleRequestAuth req m0
                    in
                    case decodeResultJson res requestAuthDecoder of
                        Err e ->
                            Expect.fail e

                        Ok info ->
                            let
                                expiredModel =
                                    { m1 | currentTimeMillis = m1.currentTimeMillis + DeviceAuth.expiryMillis + 1 }

                                fetched =
                                    DeviceAuth.fetchPendingInfo info.userCode expiredModel

                                ( approveResult, _ ) =
                                    DeviceAuth.approveByUserCode "alice@example.com" info.userCode expiredModel

                                ( pollRes, _, _ ) =
                                    DeviceAuth.handlePollAuth
                                        (makeReq "agentPollAuth" [] (E.object [ ( "device_code", E.string info.deviceCode ) ]))
                                        expiredModel
                            in
                            ( fetched
                            , Result.toMaybe approveResult
                            , decodeResultJson pollRes (D.field "status" D.string)
                            )
                                |> Expect.equal ( Nothing, Nothing, Ok "expired" )
            , test "deny flow rejects and removes pending authorization" <|
                \_ ->
                    let
                        req =
                            makeReq "agentRequestAuth" [] (E.object [ ( "agent_name", E.string "Claude" ) ])

                        ( res, m1, _ ) =
                            DeviceAuth.handleRequestAuth req TestModels.emptyBackendModel
                    in
                    case decodeResultJson res requestAuthDecoder of
                        Err e ->
                            Expect.fail e

                        Ok info ->
                            let
                                ( denyRes, m2 ) =
                                    DeviceAuth.denyByUserCode info.userCode m1

                                ( pollRes, m3, _ ) =
                                    DeviceAuth.handlePollAuth
                                        (makeReq "agentPollAuth" [] (E.object [ ( "device_code", E.string info.deviceCode ) ]))
                                        m2
                            in
                            ( denyRes
                            , decodeResultJson pollRes (D.field "status" D.string)
                            , Dict.isEmpty m3.pendingAuthorizations
                            )
                                |> Expect.equal ( Ok (), Ok "denied", True )
            ]
        , describe "RPC log redaction"
            [ test "agentRequestAuth and agentPollAuth never write device_code or bearer tokens to logs" <|
                \_ ->
                    let
                        m0 =
                            TestModels.emptyBackendModel

                        reqAuth =
                            makeReq "agentRequestAuth" [] (E.object [ ( "agent_name", E.string "Claude" ) ])

                        ( resAuth, m1, _ ) =
                            RPC.lamdera_handleEndpoints () reqAuth m0
                    in
                    case decodeResultJson resAuth requestAuthDecoder of
                        Err e ->
                            Expect.fail e

                        Ok info ->
                            let
                                ( _, m2 ) =
                                    DeviceAuth.approveByUserCode "alice@example.com" info.userCode m1

                                reqPoll =
                                    makeReq "agentPollAuth" [] (E.object [ ( "device_code", E.string info.deviceCode ) ])

                                ( resPoll, m3, _ ) =
                                    RPC.lamdera_handleEndpoints () reqPoll m2

                                tokenStr =
                                    decodeResultJson resPoll (D.field "token" D.string)
                                        |> Result.withDefault ""

                                allLogMessages =
                                    Logger.toList m3.logState
                                        |> List.map .message
                                        |> String.join "\n"
                            in
                            ( String.startsWith "lsk_" tokenStr
                            , String.contains info.deviceCode allLogMessages
                            , String.contains tokenStr allLogMessages
                            )
                                |> Expect.equal ( True, False, False )
            ]
        , describe "Agent API cross-user isolation, atomicity, and idempotency"
            [ test "token for User B cannot read, update, or delete User A's notes" <|
                \_ ->
                    let
                        ( tokenA, m1 ) =
                            mintTestToken "alice@example.com" "seed-a" TestModels.emptyBackendModel

                        ( tokenB, m2 ) =
                            mintTestToken "bob@example.com" "seed-b" m1

                        createReq =
                            makeReq "agentApply"
                                [ ( "Authorization", "Bearer " ++ tokenA ) ]
                                (E.object
                                    [ ( "idempotency_key", E.string "k1" )
                                    , ( "ops"
                                      , E.list identity
                                            [ E.object
                                                [ ( "op", E.string "create_note" )
                                                , ( "tmp_id", E.string "n1" )
                                                , ( "title", E.string "Alice Secret" )
                                                , ( "body", E.string "Private" )
                                                ]
                                            ]
                                      )
                                    ]
                                )

                        ( _, m3, _ ) =
                            AgentRPC.handle "s" m2 createReq |> Maybe.withDefault ( LamderaRPC.ResultString "", m2, Cmd.none )

                        -- Replay with same idempotency key does NOT create a second note
                        ( replayRes, m4, _ ) =
                            AgentRPC.handle "s" m3 createReq |> Maybe.withDefault ( LamderaRPC.ResultString "", m3, Cmd.none )

                        -- Bob reads notes -> should see 0 notes
                        bobReadReq =
                            makeReq "agentRead" [ ( "Authorization", "Bearer " ++ tokenB ) ] (E.object [])

                        ( bobReadRes, _, _ ) =
                            AgentRPC.handle "s" m4 bobReadReq |> Maybe.withDefault ( LamderaRPC.ResultString "", m4, Cmd.none )

                        -- Bob tries to delete Alice's note #1 -> 403 Forbidden
                        bobDeleteReq =
                            makeReq "agentApply"
                                [ ( "Authorization", "Bearer " ++ tokenB ) ]
                                (E.object
                                    [ ( "ops", E.list identity [ E.object [ ( "op", E.string "delete_note" ), ( "id", E.int 1 ) ] ] )
                                    ]
                                )

                        ( bobDeleteRes, m5, _ ) =
                            AgentRPC.handle "s" m4 bobDeleteReq |> Maybe.withDefault ( LamderaRPC.ResultString "", m4, Cmd.none )
                    in
                    { replayed = decodeResultJson replayRes (D.field "replayed" D.bool)
                    , notesAfterReplay = Dict.size m4.demoNotes
                    , bobVisibleNotes = decodeResultJson bobReadRes (D.field "notes" (D.list D.value) |> D.map List.length)
                    , bobDeleteStatus = resultStatusCode bobDeleteRes
                    , notesAfterBobDelete = Dict.size m5.demoNotes
                    }
                        |> Expect.equal
                            { replayed = Ok True
                            , notesAfterReplay = 1
                            , bobVisibleNotes = Ok 0
                            , bobDeleteStatus = 403
                            , notesAfterBobDelete = 1
                            }
            , test "agentApply rolls back entire batch when a later op fails" <|
                \_ ->
                    let
                        ( tokenA, m1 ) =
                            mintTestToken "alice@example.com" "seed-atomic" TestModels.emptyBackendModel

                        failingBatchReq =
                            makeReq "agentApply"
                                [ ( "Authorization", "Bearer " ++ tokenA ) ]
                                (E.object
                                    [ ( "ops"
                                      , E.list identity
                                            [ E.object [ ( "op", E.string "create_note" ), ( "title", E.string "Should Roll Back" ) ]
                                            , E.object [ ( "op", E.string "delete_note" ), ( "id", E.int 9999 ) ]
                                            ]
                                      )
                                    ]
                                )

                        ( res, m2, _ ) =
                            AgentRPC.handle "s" m1 failingBatchReq |> Maybe.withDefault ( LamderaRPC.ResultString "", m1, Cmd.none )
                    in
                    ( resultStatusCode res, Dict.size m2.demoNotes )
                        |> Expect.equal ( 404, 0 )
            ]
        ]


mintTestToken : Email -> String -> BackendModel -> ( String, BackendModel )
mintTestToken email seed model =
    let
        generated =
            Tokens.generateTokenIdAndSecret seed

        tokenRecord =
            { id = generated.id
            , hashedSecret = Tokens.hashSecret generated.salt generated.secret
            , salt = generated.salt
            , ownerEmail = email
            , agentName = "Test Agent"
            , agentEmoji = "\u{1F916}"
            , createdAt = model.currentTimeMillis
            , lastUsedAt = Nothing
            , revokedAt = Nothing
            }
    in
    ( Tokens.bearerWireFormat generated.id generated.secret
    , { model | agentTokens = Dict.insert generated.id tokenRecord model.agentTokens }
    )
