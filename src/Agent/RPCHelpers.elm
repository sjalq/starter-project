module Agent.RPCHelpers exposing
    ( extractJsonBody
    , findHeader
    , intToStatus
    , jsonError
    , jsonErrorWithHeaders
    )

import Dict exposing (Dict)
import Json.Encode as E
import LamderaRPC


extractJsonBody : LamderaRPC.HttpRequest -> E.Value
extractJsonBody req =
    case req.body of
        LamderaRPC.BodyJson v ->
            v

        _ ->
            E.object []


{-| Case-insensitive HTTP header lookup.
-}
findHeader : String -> Dict String String -> Maybe String
findHeader targetName headers =
    let
        lowerTarget =
            String.toLower targetName
    in
    case Dict.get lowerTarget headers of
        Just v ->
            Just v

        Nothing ->
            Dict.toList headers
                |> List.filterMap
                    (\( k, v ) ->
                        if String.toLower k == lowerTarget then
                            Just v

                        else
                            Nothing
                    )
                |> List.head


jsonError : String -> Int -> String -> LamderaRPC.RPCResult
jsonError endpoint code msg =
    jsonErrorWithHeaders endpoint code msg []


jsonErrorWithHeaders : String -> Int -> String -> List ( String, String ) -> LamderaRPC.RPCResult
jsonErrorWithHeaders endpoint code msg extraHeaders =
    LamderaRPC.ResultRaw code
        (LamderaRPC.statusToString (intToStatus code))
        (( "Content-Type", "application/json" ) :: extraHeaders)
        (LamderaRPC.BodyString
            (E.encode 0
                (E.object
                    [ ( "ok", E.bool False )
                    , ( "error_code", E.int code )
                    , ( "error", E.string msg )
                    , ( "endpoint", E.string endpoint )
                    , ( "guide", E.string "/_r/agentGuide" )
                    ]
                )
            )
        )


intToStatus : Int -> LamderaRPC.StatusCode
intToStatus code =
    case code of
        400 ->
            LamderaRPC.StatusBadRequest

        401 ->
            LamderaRPC.StatusUnauthorized

        403 ->
            LamderaRPC.StatusForbidden

        404 ->
            LamderaRPC.StatusNotFound

        409 ->
            LamderaRPC.StatusConflict

        422 ->
            LamderaRPC.StatusUnprocessableEntity

        429 ->
            LamderaRPC.StatusTooManyRequests

        500 ->
            LamderaRPC.StatusInternalServerError

        _ ->
            LamderaRPC.StatusBadRequest
