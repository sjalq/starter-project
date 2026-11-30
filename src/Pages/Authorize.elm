module Pages.Authorize exposing (view)

import Components.Button
import Components.Card
import Html exposing (..)
import Html.Attributes as Attr
import Route
import Theme
import Types exposing (AuthorizePageState(..), FrontendModel, FrontendMsg(..), PendingAuthInfo, Route(..))


view : FrontendModel -> Theme.Colors -> Html FrontendMsg
view model colors =
    div [ Attr.class "max-w-lg mx-auto py-8 px-4" ]
        [ Components.Card.withTitle colors
            "Authorize LLM Agent"
            [ case model.authorizePage.state of
                AuthorizePage_Loading ->
                    p [ Attr.style "color" colors.secondaryText ]
                        [ text "Loading authorization request..." ]

                AuthorizePage_NeedsLogin info ->
                    needsLoginView info colors

                AuthorizePage_ShowApproval info ->
                    approvalView info colors

                AuthorizePage_Approved ->
                    approvedView colors

                AuthorizePage_Denied ->
                    deniedView colors

                AuthorizePage_Expired ->
                    p [ Attr.style "color" colors.secondaryText ]
                        [ text "This authorization link has expired, is invalid, or was already used. Ask the agent to generate a new one." ]

                AuthorizePage_Error errMsg ->
                    p [ Attr.style "color" colors.dangerBg ]
                        [ text errMsg ]
            ]
        ]


agentSummaryView : PendingAuthInfo -> Theme.Colors -> Html msg
agentSummaryView info colors =
    div [ Attr.class "mb-6" ]
        [ div [ Attr.class "text-center mb-4" ]
            [ div [ Attr.class "text-5xl mb-2" ] [ text info.agentEmoji ]
            , h2 [ Attr.class "text-xl font-semibold", Attr.style "color" colors.primaryText ]
                [ text info.agentName ]
            , p [ Attr.class "text-sm mt-1", Attr.style "color" colors.secondaryText ]
                [ text "This agent is requesting access to act on your behalf via the Agent API." ]
            ]
        , div
            [ Attr.class "rounded-lg p-4 space-y-2 text-sm"
            , Attr.style "background-color" colors.secondaryBg
            , Attr.style "border" ("1px solid " ++ colors.border)
            ]
            [ detailRow colors "Verification code" info.userCode
            , detailRow colors "Agent" (info.agentEmoji ++ " " ++ info.agentName)
            , detailRow colors "Expires in" (String.fromInt (max 1 (info.expiresInSeconds // 60)) ++ " min")
            ]
        , p [ Attr.class "text-xs mt-3", Attr.style "color" colors.secondaryText ]
            [ text "Verify that the code above matches the code shown by your agent before approving." ]
        ]


detailRow : Theme.Colors -> String -> String -> Html msg
detailRow colors label value =
    div [ Attr.class "flex justify-between items-center" ]
        [ span [ Attr.style "color" colors.secondaryText ] [ text label ]
        , span [ Attr.class "font-mono font-semibold", Attr.style "color" colors.primaryText ] [ text value ]
        ]


needsLoginView : PendingAuthInfo -> Theme.Colors -> Html FrontendMsg
needsLoginView info colors =
    div []
        [ agentSummaryView info colors
        , p [ Attr.class "text-sm mb-4", Attr.style "color" colors.secondaryText ]
            [ text "Sign in to approve or deny this request." ]
        , Components.Button.primary colors (Just ToggleLoginModal) "Sign in"
        ]


approvalView : PendingAuthInfo -> Theme.Colors -> Html FrontendMsg
approvalView info colors =
    div []
        [ agentSummaryView info colors
        , div [ Attr.class "flex flex-col sm:flex-row gap-3" ]
            [ Components.Button.success colors (Just AuthorizePage_ApproveClicked) "Authorize Agent"
            , Components.Button.danger colors (Just AuthorizePage_DenyClicked) "Deny"
            ]
        ]


approvedView : Theme.Colors -> Html FrontendMsg
approvedView colors =
    div [ Attr.class "space-y-4" ]
        [ p [ Attr.class "font-semibold", Attr.style "color" colors.primaryText ]
            [ text "Authorization approved." ]
        , p [ Attr.class "text-sm", Attr.style "color" colors.secondaryText ]
            [ text "The agent will pick up its bearer token on its next poll. You can revoke it anytime from Agent Keys." ]
        , a
            [ Attr.href (Route.toString AgentKeys)
            , Attr.class "inline-block underline text-sm"
            , Attr.style "color" colors.primaryText
            ]
            [ text "Manage Agent Keys" ]
        ]


deniedView : Theme.Colors -> Html FrontendMsg
deniedView colors =
    div [ Attr.class "space-y-2" ]
        [ p [ Attr.class "font-semibold", Attr.style "color" colors.primaryText ]
            [ text "Authorization denied." ]
        , p [ Attr.class "text-sm", Attr.style "color" colors.secondaryText ]
            [ text "The pending request has been rejected and removed." ]
        ]
