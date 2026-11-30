module Backend exposing (Model, app, init, subscriptions, update, updateFromFrontendCheckingRights)

import Agent.DeviceAuth
import Agent.Tokens
import Auth.EmailPasswordAuth as EmailPasswordAuth
import Auth.Flow
import Crypto.Hash
import Dict
import Duration
import Effect.Command as Command exposing (BackendOnly, Command)
import Effect.Lamdera
import Effect.Subscription exposing (Subscription)
import Effect.Task
import Effect.Time
import Env
import Lamdera
import Logger
import Random
import Rights.Auth0 exposing (backendConfig)
import Rights.Permissions exposing (sessionCanPerformAction)
import Rights.Role exposing (roleToString)
import Rights.User exposing (createUser, getUserRole, insertUser, isSysAdmin)
import TestData
import Time
import Types exposing (..)


type alias Model =
    BackendModel


app :
    { init : ( Model, Cmd BackendMsg )
    , update : BackendMsg -> Model -> ( Model, Cmd BackendMsg )
    , updateFromFrontend : String -> String -> ToBackend -> Model -> ( Model, Cmd BackendMsg )
    , subscriptions : Model -> Sub BackendMsg
    }
app =
    Effect.Lamdera.backend Lamdera.broadcast
        Lamdera.sendToFrontend
        { init = init
        , update = update
        , updateFromFrontend = updateFromFrontendCheckingRights
        , subscriptions = subscriptions
        }


subscriptions : Model -> Subscription BackendOnly BackendMsg
subscriptions _ =
    Effect.Time.every (Duration.seconds 15) (Time.posixToMillis >> BackendTimeTick)


init : ( Model, Command BackendOnly ToFrontend BackendMsg )
init =
    let
        logSize =
            Env.logSize |> String.toInt |> Maybe.withDefault 2000

        initialModel =
            { logState = Logger.init logSize
            , pendingAuths = Dict.empty
            , sessions = Dict.empty
            , users = Dict.empty
            , emailPasswordCredentials = Dict.empty
            , pollingJobs = Dict.empty
            , currentTimeMillis = 0
            , entropySeed = ""
            , entropyCounter = 0
            , agentTokens = Dict.empty
            , agentRate = Dict.empty
            , agentAuthRate = Dict.empty
            , agentIdempotency = Dict.empty
            , pendingAuthorizations = Dict.empty
            , userCodeIndex = Dict.empty
            , demoNotes = Dict.empty
            , nextDemoNoteId = 1
            }

        seededModel =
            case Env.mode of
                Env.Development ->
                    TestData.initializeTestData initialModel

                Env.Production ->
                    initialModel

        entropySeedGenerator =
            Random.map4
                (\a b c d ->
                    String.fromInt a
                        ++ ":"
                        ++ String.fromInt b
                        ++ ":"
                        ++ String.fromInt c
                        ++ ":"
                        ++ String.fromInt d
                )
                (Random.int Random.minInt Random.maxInt)
                (Random.int Random.minInt Random.maxInt)
                (Random.int Random.minInt Random.maxInt)
                (Random.int Random.minInt Random.maxInt)
    in
    ( seededModel
    , Command.batch
        [ Effect.Time.now |> Effect.Task.perform (Time.posixToMillis >> BackendTimeTick)
        , Command.fromCmd "InitEntropySeed" (Random.generate GotEntropySeed entropySeedGenerator)
        ]
    )


update : BackendMsg -> Model -> ( Model, Command BackendOnly ToFrontend BackendMsg )
update msg model =
    case msg of
        NoOpBackendMsg ->
            ( model, Command.none )

        GotLogTime loggerMsg ->
            ( { model | logState = Logger.handleMsg loggerMsg model.logState }
            , Command.none
            )

        AuthBackendMsg authMsg ->
            Auth.Flow.backendUpdate (backendConfig model) authMsg
                |> Tuple.mapSecond (Command.fromCmd "AuthBackendMsg")

        EmailPasswordAuthResult (EmailPasswordSignupWithHash browserCookie connectionId email maybeName salt hash) ->
            EmailPasswordAuth.completeSignup browserCookie connectionId email maybeName salt hash model

        StoreTaskResult token result ->
            let
                updatedPollingJobs =
                    Dict.insert token (Ready result) model.pollingJobs
            in
            case result of
                Ok _ ->
                    Logger.logInfo ("Task completed successfully: " ++ token) GotLogTime ( { model | pollingJobs = updatedPollingJobs }, Cmd.none )
                        |> wrapLogCmd

                Err err ->
                    Logger.logError ("Task failed: " ++ token ++ " - " ++ err) GotLogTime ( { model | pollingJobs = updatedPollingJobs }, Cmd.none )
                        |> wrapLogCmd

        GotJobTime token timestamp ->
            let
                updatedPollingJobs =
                    Dict.update token
                        (Maybe.map
                            (\status ->
                                case status of
                                    Busy ->
                                        BusyWithTime timestamp

                                    _ ->
                                        status
                            )
                        )
                        model.pollingJobs
            in
            Logger.logDebug ("Updated job " ++ token ++ " with timestamp: " ++ String.fromInt timestamp) GotLogTime ( { model | pollingJobs = updatedPollingJobs }, Cmd.none )
                |> wrapLogCmd

        BackendTimeTick nowMillis ->
            ( Agent.DeviceAuth.pruneExpired { model | currentTimeMillis = nowMillis }
            , Command.none
            )

        GotEntropySeed rawSeed ->
            ( { model | entropySeed = Crypto.Hash.sha256 (model.entropySeed ++ ":" ++ rawSeed) }
            , Command.none
            )


{-| Helper to wrap Logger Cmd results into Command
-}
wrapLogCmd : ( Model, Cmd BackendMsg ) -> ( Model, Command BackendOnly ToFrontend BackendMsg )
wrapLogCmd ( m, cmd ) =
    ( m, Command.fromCmd "logger" cmd )


updateFromFrontend : Effect.Lamdera.SessionId -> Effect.Lamdera.ClientId -> ToBackend -> Model -> ( Model, Command BackendOnly ToFrontend BackendMsg )
updateFromFrontend sessionId clientId msg model =
    let
        browserCookie =
            Effect.Lamdera.sessionIdToString sessionId

        connectionId =
            Effect.Lamdera.clientIdToString clientId
    in
    case msg of
        NoOpToBackend ->
            ( model, Command.none )

        Admin_FetchLogs searchQuery ->
            let
                allLogs =
                    Logger.toList model.logState

                filteredLogs =
                    if String.isEmpty searchQuery then
                        allLogs

                    else
                        allLogs
                            |> List.filter
                                (\logEntry ->
                                    String.contains (String.toLower searchQuery)
                                        (String.toLower logEntry.message)
                                )
            in
            ( model, Effect.Lamdera.sendToFrontend clientId (Admin_Logs_ToFrontend filteredLogs) )

        Admin_ClearLogs ->
            let
                logSize =
                    Env.logSize |> String.toInt |> Maybe.withDefault 2000

                newModel =
                    { model | logState = Logger.init logSize }
            in
            ( newModel, Effect.Lamdera.sendToFrontend clientId (Admin_Logs_ToFrontend []) )

        AuthPage_FetchInfo userCode ->
            ( model
            , Effect.Lamdera.sendToFrontend clientId
                (AuthPage_InfoResult (Agent.DeviceAuth.fetchPendingInfo userCode model))
            )

        AuthPage_Approve userCode ->
            case getUserFromCookie browserCookie model of
                Nothing ->
                    ( model, Effect.Lamdera.sendToFrontend clientId (AuthPage_ApproveResult (Err "Please sign in first.")) )

                Just user ->
                    let
                        ( result, nextModel ) =
                            Agent.DeviceAuth.approveByUserCode user.email userCode model
                    in
                    ( nextModel, Effect.Lamdera.sendToFrontend clientId (AuthPage_ApproveResult result) )

        AuthPage_Deny userCode ->
            let
                ( result, nextModel ) =
                    Agent.DeviceAuth.denyByUserCode userCode model
            in
            ( nextModel, Effect.Lamdera.sendToFrontend clientId (AuthPage_DenyResult result) )

        AgentKeys_List ->
            case getUserFromCookie browserCookie model of
                Nothing ->
                    ( model, Effect.Lamdera.sendToFrontend clientId (AgentKeys_Loaded [] []) )

                Just user ->
                    let
                        myKeys =
                            Dict.values model.agentTokens
                                |> List.filter (\t -> t.ownerEmail == user.email)
                                |> List.sortBy (\t -> negate t.createdAt)
                                |> List.map Agent.Tokens.summarize

                        myNotes =
                            Dict.values model.demoNotes
                                |> List.filter (\n -> n.ownerEmail == user.email)
                                |> List.sortBy .id
                    in
                    ( model, Effect.Lamdera.sendToFrontend clientId (AgentKeys_Loaded myKeys myNotes) )

        AgentKeys_Revoke tokenId ->
            case getUserFromCookie browserCookie model of
                Nothing ->
                    ( model, Command.none )

                Just user ->
                    case Dict.get tokenId model.agentTokens of
                        Just token ->
                            if token.ownerEmail == user.email then
                                let
                                    revokedToken =
                                        { token | revokedAt = Just (max 1 model.currentTimeMillis) }
                                in
                                ( { model | agentTokens = Dict.insert tokenId revokedToken model.agentTokens }
                                , Effect.Lamdera.sendToFrontend clientId (AgentKeys_Revoked tokenId)
                                )

                            else
                                ( model, Effect.Lamdera.sendToFrontend clientId (PermissionDenied msg) )

                        Nothing ->
                            ( model, Command.none )

        AuthToBackend authToBackend ->
            Auth.Flow.updateFromFrontend (backendConfig model) connectionId browserCookie authToBackend model
                |> Tuple.mapSecond (Command.fromCmd "AuthToBackend")

        EmailPasswordAuthToBackend authMsg ->
            handleEmailPasswordAuth browserCookie connectionId authMsg model

        GetUserToBackend ->
            case Dict.get browserCookie model.sessions of
                Just userInfo ->
                    case getUserFromCookie browserCookie model of
                        Just user ->
                            ( model, Command.batch [ Effect.Lamdera.sendToFrontend clientId <| UserInfoMsg <| Just userInfo, Effect.Lamdera.sendToFrontend clientId <| UserDataToFrontend <| userToFrontend user ] )

                        Nothing ->
                            let
                                user =
                                    createUser userInfo defaultPreferences

                                newModel =
                                    insertUser userInfo.email user model
                            in
                            ( newModel, Command.batch [ Effect.Lamdera.sendToFrontend clientId <| UserInfoMsg <| Just userInfo, Effect.Lamdera.sendToFrontend clientId <| UserDataToFrontend <| userToFrontend user ] )

                Nothing ->
                    ( model, Effect.Lamdera.sendToFrontend clientId <| UserInfoMsg Nothing )

        LoggedOut ->
            ( { model | sessions = Dict.remove browserCookie model.sessions }, Command.none )

        SetDarkModePreference preference ->
            case getUserFromCookie browserCookie model of
                Just user ->
                    let
                        currentPreferences =
                            user.preferences

                        updatedUserPreferences : Preferences
                        updatedUserPreferences =
                            { currentPreferences | darkMode = preference }

                        updatedUser : User
                        updatedUser =
                            { user | preferences = updatedUserPreferences }

                        updatedUsers =
                            Dict.insert user.email updatedUser model.users
                    in
                    ( { model | users = updatedUsers }, Command.none )

                Nothing ->
                    Logger.logWarn "User or session not found for SetDarkModePreference" GotLogTime ( model, Cmd.none )
                        |> wrapLogCmd

        A message ->
            -- Echo websocket message back to frontend
            ( model, Effect.Lamdera.sendToFrontend clientId (A0 ("Echo: " ++ message)) )


updateFromFrontendCheckingRights : Effect.Lamdera.SessionId -> Effect.Lamdera.ClientId -> ToBackend -> Model -> ( Model, Command BackendOnly ToFrontend BackendMsg )
updateFromFrontendCheckingRights sessionId clientId msg model =
    let
        browserCookie =
            Effect.Lamdera.sessionIdToString sessionId
    in
    if sessionCanPerformAction model browserCookie msg then
        updateFromFrontend sessionId clientId msg model

    else
        ( model, Effect.Lamdera.sendToFrontend clientId (PermissionDenied msg) )


getUserFromCookie : BrowserCookie -> Model -> Maybe User
getUserFromCookie browserCookie model =
    Dict.get browserCookie model.sessions
        |> Maybe.andThen (\userInfo -> Dict.get userInfo.email model.users)


userToFrontend : User -> UserFrontend
userToFrontend user =
    { email = user.email
    , isSysAdmin = isSysAdmin user
    , role = getUserRole user |> roleToString
    , preferences = user.preferences
    }


handleEmailPasswordAuth : BrowserCookie -> ConnectionId -> EmailPasswordAuthToBackend -> Model -> ( Model, Command BackendOnly ToFrontend BackendMsg )
handleEmailPasswordAuth browserCookie connectionId authMsg model =
    case authMsg of
        EmailPasswordLoginToBackend email password ->
            EmailPasswordAuth.handleLogin browserCookie connectionId email password model

        EmailPasswordSignupToBackend email password maybeName ->
            EmailPasswordAuth.handleSignup browserCookie connectionId email password maybeName model
