module Agent.RPC exposing (handle)

{-| Dispatcher and handlers for all `/_r/agent*` RPC endpoints.
-}

import Agent.DeviceAuth
import Agent.GuideText
import Agent.Manifest
import Agent.RPCHelpers as RH
import Agent.Tokens as Tokens
import Dict exposing (Dict)
import Json.Decode as D
import Json.Encode as E
import Lamdera exposing (SessionId)
import LamderaRPC
import Types exposing (..)


maxOpsPerBatch : Int
maxOpsPerBatch =
    50


maxTitleLength : Int
maxTitleLength =
    120


maxBodyLength : Int
maxBodyLength =
    5000


handle :
    SessionId
    -> BackendModel
    -> LamderaRPC.HttpRequest
    -> Maybe ( LamderaRPC.RPCResult, BackendModel, Cmd msg )
handle _ model req =
    case req.endpoint of
        "agentGuide" ->
            Just (handleGuide model)

        "agentRequestAuth" ->
            Just (Agent.DeviceAuth.handleRequestAuth req model)

        "agentPollAuth" ->
            Just (Agent.DeviceAuth.handlePollAuth req model)

        "agentBoot" ->
            Just (withTokenAndRate req model handleBoot)

        "agentRead" ->
            Just (withTokenAndRate req model handleRead)

        "agentApply" ->
            Just (withTokenAndRate req model handleApply)

        _ ->
            Nothing



-- AUTH + RATE-LIMIT WRAPPER --------------------------------------------------


withTokenAndRate :
    LamderaRPC.HttpRequest
    -> BackendModel
    -> (AgentToken -> D.Value -> BackendModel -> ( LamderaRPC.RPCResult, BackendModel, Cmd msg ))
    -> ( LamderaRPC.RPCResult, BackendModel, Cmd msg )
withTokenAndRate req model fn =
    let
        authHeader =
            RH.findHeader "authorization" req.headers
                |> Maybe.withDefault ""
    in
    case Tokens.verifyBearer authHeader model.agentTokens of
        Nothing ->
            ( RH.jsonError req.endpoint 401 "Unauthorized: invalid or revoked agent token. Header must be 'Authorization: Bearer lsk_<id>_<secret>'."
            , model
            , Cmd.none
            )

        Just token ->
            let
                nowMillis =
                    model.currentTimeMillis
            in
            case Tokens.checkRate Tokens.rateLimitPerMinute nowMillis (Dict.get token.id model.agentRate) of
                Tokens.RateLimited info ->
                    ( RH.jsonErrorWithHeaders req.endpoint
                        429
                        "Rate limited. Honour the Retry-After header."
                        [ ( "Retry-After", String.fromInt (info.retryAfterMillis // 1000 + 1) ) ]
                    , model
                    , Cmd.none
                    )

                Tokens.Allowed newRateState ->
                    let
                        updatedToken =
                            { token | lastUsedAt = Just nowMillis }

                        model2 =
                            { model
                                | agentRate = Dict.insert token.id newRateState model.agentRate
                                , agentTokens = Dict.insert token.id updatedToken model.agentTokens
                            }

                        body =
                            RH.extractJsonBody req
                    in
                    fn updatedToken body model2



-- HANDLERS -------------------------------------------------------------------


handleGuide : BackendModel -> ( LamderaRPC.RPCResult, BackendModel, Cmd msg )
handleGuide model =
    ( LamderaRPC.ResultJson
        (E.object
            [ ( "ok", E.bool True )
            , ( "format", E.string "markdown" )
            , ( "api_version", E.string Agent.Manifest.apiVersion )
            , ( "manifest_version", E.int Agent.Manifest.manifestVersion )
            , ( "guide", E.string Agent.GuideText.guideText )
            ]
        )
    , model
    , Cmd.none
    )


handleBoot : AgentToken -> D.Value -> BackendModel -> ( LamderaRPC.RPCResult, BackendModel, Cmd msg )
handleBoot token _ model =
    let
        remaining =
            Tokens.rateRemaining Tokens.rateLimitPerMinute model.currentTimeMillis (Dict.get token.id model.agentRate)
    in
    ( LamderaRPC.ResultJson
        (Agent.Manifest.encodeBoot
            { token = token
            , notes = ownerNotes token.ownerEmail model
            , rateRemaining = remaining
            , rateLimitPerMinute = Tokens.rateLimitPerMinute
            }
        )
    , model
    , Cmd.none
    )


handleRead : AgentToken -> D.Value -> BackendModel -> ( LamderaRPC.RPCResult, BackendModel, Cmd msg )
handleRead token _ model =
    ( LamderaRPC.ResultJson
        (E.object
            [ ( "ok", E.bool True )
            , ( "owner_email", E.string token.ownerEmail )
            , ( "notes", E.list Agent.Manifest.encodeNote (ownerNotes token.ownerEmail model) )
            ]
        )
    , model
    , Cmd.none
    )


handleApply : AgentToken -> D.Value -> BackendModel -> ( LamderaRPC.RPCResult, BackendModel, Cmd msg )
handleApply token body model =
    let
        maybeIdempotencyKey =
            D.decodeValue (D.field "idempotency_key" D.string) body
                |> Result.toMaybe
                |> Maybe.map String.trim
                |> Maybe.andThen
                    (\k ->
                        if String.isEmpty k then
                            Nothing

                        else
                            Just (String.left 128 k)
                    )
    in
    case maybeIdempotencyKey |> Maybe.andThen (\k -> lookupIdempotentResponse token.id k model) of
        Just cachedJson ->
            ( LamderaRPC.ResultRaw 200
                "OK"
                [ ( "Content-Type", "application/json" ) ]
                (LamderaRPC.BodyString cachedJson)
            , model
            , Cmd.none
            )

        Nothing ->
            case D.decodeValue (D.field "ops" (D.list noteOpDecoder)) body of
                Err err ->
                    ( RH.jsonError "agentApply" 422 ("Failed to decode ops: " ++ D.errorToString err)
                    , model
                    , Cmd.none
                    )

                Ok ops ->
                    if List.length ops > maxOpsPerBatch then
                        ( RH.jsonError "agentApply" 422 ("Too many ops in batch. Max allowed: " ++ String.fromInt maxOpsPerBatch)
                        , model
                        , Cmd.none
                        )

                    else
                        case applyOpsAtomic token.ownerEmail model.currentTimeMillis ops model of
                            Err { index, code, reason } ->
                                ( LamderaRPC.ResultRaw code
                                    (LamderaRPC.statusToString (RH.intToStatus code))
                                    [ ( "Content-Type", "application/json" ) ]
                                    (LamderaRPC.BodyString
                                        (E.encode 0
                                            (E.object
                                                [ ( "ok", E.bool False )
                                                , ( "error_code", E.int code )
                                                , ( "failed_op_index", E.int index )
                                                , ( "reason", E.string reason )
                                                , ( "endpoint", E.string "agentApply" )
                                                ]
                                            )
                                        )
                                    )
                                , model
                                , Cmd.none
                                )

                            Ok { nextModel, idMap } ->
                                let
                                    notes =
                                        ownerNotes token.ownerEmail nextModel

                                    buildResponse isReplayed =
                                        E.object
                                            [ ( "ok", E.bool True )
                                            , ( "replayed", E.bool isReplayed )
                                            , ( "id_map", E.dict identity E.int idMap )
                                            , ( "notes", E.list Agent.Manifest.encodeNote notes )
                                            ]

                                    finalModel =
                                        case maybeIdempotencyKey of
                                            Just key ->
                                                { nextModel
                                                    | agentIdempotency =
                                                        Dict.insert token.id
                                                            { key = key
                                                            , responseJson = E.encode 0 (buildResponse True)
                                                            }
                                                            nextModel.agentIdempotency
                                                }

                                            Nothing ->
                                                nextModel
                                in
                                ( LamderaRPC.ResultJson (buildResponse False)
                                , finalModel
                                , Cmd.none
                                )


lookupIdempotentResponse : String -> String -> BackendModel -> Maybe String
lookupIdempotentResponse tokenId key model =
    case Dict.get tokenId model.agentIdempotency of
        Just entry ->
            if entry.key == key then
                Just entry.responseJson

            else
                Nothing

        Nothing ->
            Nothing


ownerNotes : Email -> BackendModel -> List DemoNote
ownerNotes email model =
    Dict.values model.demoNotes
        |> List.filter (\n -> n.ownerEmail == email)
        |> List.sortBy .id



-- ATOMIC OPS -----------------------------------------------------------------


type NoteRef
    = RealId Int
    | TmpId String


type NoteOp
    = CreateNote { tmpId : Maybe String, title : String, body : String }
    | UpdateNote { ref : NoteRef, title : Maybe String, body : Maybe String }
    | DeleteNote { ref : NoteRef }


noteRefDecoder : D.Decoder NoteRef
noteRefDecoder =
    D.oneOf
        [ D.map RealId D.int
        , D.string
            |> D.andThen
                (\s ->
                    if String.startsWith "tmp:" s && String.length s > 4 then
                        D.succeed (TmpId (String.dropLeft 4 s))

                    else
                        D.fail "id must be an integer or \"tmp:<label>\""
                )
        ]


noteOpDecoder : D.Decoder NoteOp
noteOpDecoder =
    D.field "op" D.string
        |> D.andThen
            (\opName ->
                case opName of
                    "create_note" ->
                        D.map3
                            (\tmpId title body ->
                                CreateNote { tmpId = tmpId, title = title, body = body }
                            )
                            (D.maybe (D.field "tmp_id" D.string))
                            (D.field "title" D.string)
                            (D.oneOf [ D.field "body" D.string, D.succeed "" ])

                    "update_note" ->
                        D.map3
                            (\ref title body ->
                                UpdateNote { ref = ref, title = title, body = body }
                            )
                            (D.field "id" noteRefDecoder)
                            (D.maybe (D.field "title" D.string))
                            (D.maybe (D.field "body" D.string))

                    "delete_note" ->
                        D.map (\ref -> DeleteNote { ref = ref })
                            (D.field "id" noteRefDecoder)

                    other ->
                        D.fail ("Unknown op: " ++ other)
            )


type alias OpFailure =
    { index : Int
    , code : Int
    , reason : String
    }


applyOpsAtomic :
    Email
    -> Int
    -> List NoteOp
    -> BackendModel
    -> Result OpFailure { nextModel : BackendModel, idMap : Dict String Int }
applyOpsAtomic ownerEmail nowMillis ops initialModel =
    let
        step op ( idx, accResult ) =
            case accResult of
                Err failure ->
                    ( idx + 1, Err failure )

                Ok state ->
                    case applyOneOp ownerEmail nowMillis idx op state of
                        Ok nextState ->
                            ( idx + 1, Ok nextState )

                        Err failure ->
                            ( idx + 1, Err failure )
    in
    List.foldl step ( 0, Ok { nextModel = initialModel, idMap = Dict.empty } ) ops
        |> Tuple.second


resolveRef : NoteRef -> Dict String Int -> Result String Int
resolveRef ref idMap =
    case ref of
        RealId n ->
            Ok n

        TmpId label ->
            case Dict.get label idMap of
                Just n ->
                    Ok n

                Nothing ->
                    Err ("Unknown tmp_id: tmp:" ++ label)


validateTitle : String -> Result String String
validateTitle raw =
    let
        trimmed =
            String.trim raw
    in
    if String.isEmpty trimmed then
        Err "title cannot be empty"

    else if String.length trimmed > maxTitleLength then
        Err ("title exceeds max length of " ++ String.fromInt maxTitleLength)

    else
        Ok trimmed


validateBody : String -> Result String String
validateBody raw =
    if String.length raw > maxBodyLength then
        Err ("body exceeds max length of " ++ String.fromInt maxBodyLength)

    else
        Ok raw


applyOneOp :
    Email
    -> Int
    -> Int
    -> NoteOp
    -> { nextModel : BackendModel, idMap : Dict String Int }
    -> Result OpFailure { nextModel : BackendModel, idMap : Dict String Int }
applyOneOp ownerEmail nowMillis idx op state =
    case op of
        CreateNote { tmpId, title, body } ->
            case ( validateTitle title, validateBody body ) of
                ( Err reason, _ ) ->
                    Err { index = idx, code = 422, reason = reason }

                ( _, Err reason ) ->
                    Err { index = idx, code = 422, reason = reason }

                ( Ok validTitle, Ok validBody ) ->
                    let
                        noteId =
                            state.nextModel.nextDemoNoteId

                        note =
                            { id = noteId
                            , ownerEmail = ownerEmail
                            , title = validTitle
                            , body = validBody
                            , updatedAt = nowMillis
                            }

                        m =
                            state.nextModel

                        nextModel =
                            { m
                                | demoNotes = Dict.insert noteId note m.demoNotes
                                , nextDemoNoteId = noteId + 1
                            }

                        nextIdMap =
                            case tmpId of
                                Just label ->
                                    Dict.insert label noteId state.idMap

                                Nothing ->
                                    state.idMap
                    in
                    Ok { nextModel = nextModel, idMap = nextIdMap }

        UpdateNote { ref, title, body } ->
            case resolveRef ref state.idMap of
                Err reason ->
                    Err { index = idx, code = 422, reason = reason }

                Ok noteId ->
                    case Dict.get noteId state.nextModel.demoNotes of
                        Nothing ->
                            Err { index = idx, code = 404, reason = "Note not found: " ++ String.fromInt noteId }

                        Just existing ->
                            if existing.ownerEmail /= ownerEmail then
                                Err { index = idx, code = 403, reason = "You do not own note " ++ String.fromInt noteId }

                            else
                                let
                                    titleResult =
                                        case title of
                                            Just t ->
                                                validateTitle t

                                            Nothing ->
                                                Ok existing.title

                                    bodyResult =
                                        case body of
                                            Just b ->
                                                validateBody b

                                            Nothing ->
                                                Ok existing.body
                                in
                                case ( titleResult, bodyResult ) of
                                    ( Err reason, _ ) ->
                                        Err { index = idx, code = 422, reason = reason }

                                    ( _, Err reason ) ->
                                        Err { index = idx, code = 422, reason = reason }

                                    ( Ok validTitle, Ok validBody ) ->
                                        let
                                            updated =
                                                { existing
                                                    | title = validTitle
                                                    , body = validBody
                                                    , updatedAt = nowMillis
                                                }

                                            m =
                                                state.nextModel
                                        in
                                        Ok
                                            { state
                                                | nextModel = { m | demoNotes = Dict.insert noteId updated m.demoNotes }
                                            }

        DeleteNote { ref } ->
            case resolveRef ref state.idMap of
                Err reason ->
                    Err { index = idx, code = 422, reason = reason }

                Ok noteId ->
                    case Dict.get noteId state.nextModel.demoNotes of
                        Nothing ->
                            Err { index = idx, code = 404, reason = "Note not found: " ++ String.fromInt noteId }

                        Just existing ->
                            if existing.ownerEmail /= ownerEmail then
                                Err { index = idx, code = 403, reason = "You do not own note " ++ String.fromInt noteId }

                            else
                                let
                                    m =
                                        state.nextModel
                                in
                                Ok
                                    { state
                                        | nextModel = { m | demoNotes = Dict.remove noteId m.demoNotes }
                                    }
