module Types exposing
    ( AdminLogsUrlParams
    , AdminPageModel
    , AdminRoute(..)
    , AgentIdempotencyEntry
    , AgentKeySummary
    , AgentKeysPageModel
    , AgentRateState
    , AgentToken
    , AuthorizePageModel
    , AuthorizePageState(..)
    , BackendModel
    , BackendMsg(..)
    , BrowserCookie
    , ConnectionId
    , DemoNote
    , Email
    , EmailPasswordAuthMsg(..)
    , EmailPasswordAuthResult(..)
    , EmailPasswordAuthToBackend(..)
    , EmailPasswordCredentials
    , EmailPasswordFormModel
    , EmailPasswordFormMsg(..)
    , ExampleChartMetric(..)
    , ExampleChartRange(..)
    , FrontendModel
    , FrontendMsg(..)
    , LoginState(..)
    , PendingAuthInfo
    , PendingAuthStatus(..)
    , PendingAuthorization
    , PollData
    , PollingStatus(..)
    , PollingToken
    , Preferences
    , Role(..)
    , Route(..)
    , ToBackend(..)
    , ToFrontend(..)
    , User
    , UserFrontend
    , defaultPreferences
    )

import Auth.Common
import Browser exposing (UrlRequest)
import Dict exposing (Dict)
import Effect.Browser.Navigation
import Lamdera
import Logger
import Url exposing (Url)


{-| A single browser tab connected to the Lamdera backend
-}
type alias ConnectionId =
    Lamdera.ClientId


{-| The session cookie Lamdera uses to identify a browser
-}
type alias BrowserCookie =
    Lamdera.SessionId


type Route
    = Default
    | Admin AdminRoute
    | Examples
    | Authorize (Maybe String)
    | AgentKeys
    | NotFound


type AdminRoute
    = AdminDefault
    | AdminLogs AdminLogsUrlParams


type alias AdminLogsUrlParams =
    { page : Int
    , pageSize : Int
    , search : String
    }


type alias AdminPageModel =
    { logs : List Logger.LogEntry
    }


type alias FrontendModel =
    { key : Effect.Browser.Navigation.Key
    , currentRoute : Route
    , adminPage : AdminPageModel
    , authorizePage : AuthorizePageModel
    , agentKeysPage : AgentKeysPageModel
    , authFlow : Auth.Common.Flow
    , authRedirectBaseUrl : Url
    , login : LoginState
    , currentUser : Maybe UserFrontend
    , pendingAuth : Bool
    , preferences : Preferences
    , emailPasswordForm : EmailPasswordFormModel
    , profileDropdownOpen : Bool
    , loginModalOpen : Bool
    , portFeedback : Maybe String
    , shaderTimeSeconds : Float
    , shaderRunning : Bool
    , exampleChartMetric : ExampleChartMetric
    , exampleChartRange : ExampleChartRange
    , exampleChartHoveredIndex : Maybe Int
    }


type ExampleChartMetric
    = ThroughputMetric
    | LatencyMetric


type ExampleChartRange
    = Last7Days
    | Last14Days
    | AllDays


type alias AuthorizePageModel =
    { userCode : String
    , state : AuthorizePageState
    }


type AuthorizePageState
    = AuthorizePage_Loading
    | AuthorizePage_NeedsLogin PendingAuthInfo
    | AuthorizePage_ShowApproval PendingAuthInfo
    | AuthorizePage_Approved
    | AuthorizePage_Denied
    | AuthorizePage_Expired
    | AuthorizePage_Error String


type alias PendingAuthInfo =
    { userCode : String
    , agentName : String
    , agentEmoji : String
    , expiresInSeconds : Int
    }


type alias AgentKeysPageModel =
    { keys : List AgentKeySummary
    , notes : List DemoNote
    , loading : Bool
    }


type alias AgentKeySummary =
    { id : String
    , agentName : String
    , agentEmoji : String
    , createdAt : Int
    , lastUsedAt : Maybe Int
    , revoked : Bool
    }


type alias DemoNote =
    { id : Int
    , ownerEmail : Email
    , title : String
    , body : String
    , updatedAt : Int
    }


type alias AgentToken =
    { id : String
    , hashedSecret : String
    , salt : String
    , ownerEmail : Email
    , agentName : String
    , agentEmoji : String
    , createdAt : Int
    , lastUsedAt : Maybe Int
    , revokedAt : Maybe Int
    }


type alias AgentRateState =
    { windowStartMillis : Int
    , callsInWindow : Int
    }


type alias AgentIdempotencyEntry =
    { key : String
    , responseJson : String
    }


{-| MISI: Plaintext bearer tokens are NEVER stored in BackendModel.
PendingAuth_Approved records only who approved the request; the actual token
is minted once during agentPollAuth pickup and its entry is immediately removed.
-}
type PendingAuthStatus
    = PendingAuth_AwaitingApproval
    | PendingAuth_Approved { approvedBy : Email, approvedAtMillis : Int }
    | PendingAuth_Denied


type alias PendingAuthorization =
    { deviceCode : String
    , userCode : String
    , agentName : String
    , agentEmoji : String
    , expiresAtMillis : Int
    , lastPollAtMillis : Maybe Int
    , status : PendingAuthStatus
    }


type alias EmailPasswordFormModel =
    { email : String
    , password : String
    , confirmPassword : String
    , name : String
    , isSignupMode : Bool
    , error : Maybe String
    }


type alias BackendModel =
    { logState : Logger.LogState
    , pendingAuths : Dict Lamdera.SessionId Auth.Common.PendingAuth
    , sessions : Dict Lamdera.SessionId Auth.Common.UserInfo
    , users : Dict Email User
    , emailPasswordCredentials : Dict Email EmailPasswordCredentials
    , pollingJobs : Dict PollingToken (PollingStatus PollData)
    , currentTimeMillis : Int
    , entropySeed : String
    , entropyCounter : Int
    , agentTokens : Dict String AgentToken
    , agentRate : Dict String AgentRateState
    , agentAuthRate : Dict String AgentRateState
    , agentIdempotency : Dict String AgentIdempotencyEntry
    , pendingAuthorizations : Dict String PendingAuthorization
    , userCodeIndex : Dict String String
    , demoNotes : Dict Int DemoNote
    , nextDemoNoteId : Int
    }


type alias EmailPasswordCredentials =
    { email : String
    , passwordHash : String
    , passwordSalt : String
    , createdAt : Int
    }


type EmailPasswordAuthMsg
    = EmailPasswordFormMsg EmailPasswordFormMsg


type EmailPasswordFormMsg
    = EmailPasswordFormEmailChanged String
    | EmailPasswordFormPasswordChanged String
    | EmailPasswordFormConfirmPasswordChanged String
    | EmailPasswordFormNameChanged String
    | EmailPasswordFormToggleMode
    | EmailPasswordFormSubmit


type EmailPasswordAuthToBackend
    = EmailPasswordLoginToBackend String String
    | EmailPasswordSignupToBackend String String (Maybe String)


type EmailPasswordAuthResult
    = EmailPasswordSignupWithHash BrowserCookie ConnectionId Email (Maybe String) String String


type FrontendMsg
    = UrlClicked UrlRequest
    | UrlChanged Url
    | NoOpFrontendMsg
    | DirectToBackend ToBackend
    | Admin_LogsNavigate AdminLogsUrlParams
    | Auth0SigninRequested
    | EmailPasswordAuthMsg EmailPasswordAuthMsg
    | Logout
    | ToggleDarkMode
    | ToggleProfileDropdown
    | ToggleLoginModal
    | CloseLoginModal
    | EmailPasswordAuthError String
    | ConsoleLogClicked
    | ConsoleLogReceived String
    | CopyToClipboard String
    | ClipboardResult (Result String String)
    | AuthorizePage_ApproveClicked
    | AuthorizePage_DenyClicked
    | AgentKeys_RevokeClicked String
    | AgentKeys_RefreshClicked
    | ShaderAnimationTick Float
    | ToggleShaderAnimation
    | ExampleChartMetricSelected ExampleChartMetric
    | ExampleChartRangeSelected ExampleChartRange
    | ExampleChartHovered (Maybe Int)


type ToBackend
    = A String -- WebSocket message from JS (guaranteed tag 0)
    | Admin_ClearLogs
    | Admin_FetchLogs String -- Search query parameter
    | AgentKeys_List
    | AgentKeys_Revoke String
    | AuthPage_Approve String
    | AuthPage_Deny String
    | AuthPage_FetchInfo String
    | AuthToBackend Auth.Common.ToBackend
    | EmailPasswordAuthToBackend EmailPasswordAuthToBackend
    | GetUserToBackend
    | LoggedOut
    | NoOpToBackend
    | SetDarkModePreference Bool


type BackendMsg
    = NoOpBackendMsg
    | GotLogTime Logger.Msg
    | AuthBackendMsg Auth.Common.BackendMsg
    | EmailPasswordAuthResult EmailPasswordAuthResult
    | GotJobTime PollingToken Int
    | StoreTaskResult PollingToken (Result String String)
    | BackendTimeTick Int
    | GotEntropySeed String


type ToFrontend
    = A0 String -- WebSocket message to JS (guaranteed tag 0, '0' < 'A' so A0 < Admin...)
    | Admin_Logs_ToFrontend (List Logger.LogEntry)
    | AgentKeys_Loaded (List AgentKeySummary) (List DemoNote)
    | AgentKeys_Revoked String
    | AuthPage_ApproveResult (Result String ())
    | AuthPage_DenyResult (Result String ())
    | AuthPage_InfoResult (Maybe PendingAuthInfo)
    | AuthSuccess Auth.Common.UserInfo
    | AuthToFrontend Auth.Common.ToFrontend
    | NoOpToFrontend
    | PermissionDenied ToBackend
    | UserDataToFrontend UserFrontend
    | UserInfoMsg (Maybe Auth.Common.UserInfo)


type alias Email =
    String


type alias User =
    { email : Email
    , name : Maybe String
    , preferences : Preferences
    }


type alias UserFrontend =
    { email : Email
    , isSysAdmin : Bool
    , role : String
    , preferences : Preferences
    }


type LoginState
    = NotLogged Bool
    | LoginTokenSent
    | LoggedIn Auth.Common.UserInfo



-- Role types


type Role
    = SysAdmin
    | UserRole
    | Anonymous



-- Polling types


type alias PollingToken =
    String


type PollingStatus a
    = Busy
    | BusyWithTime Int
    | Ready (Result String a)


type alias PollData =
    String



-- USER RELATED TYPES


type alias Preferences =
    { darkMode : Bool
    }


defaultPreferences : Preferences
defaultPreferences =
    { darkMode = True
    }
