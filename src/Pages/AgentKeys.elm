module Pages.AgentKeys exposing (view)

import Components.Button
import Components.Card
import Components.Header
import Html exposing (..)
import Html.Attributes as Attr
import Theme
import Types exposing (AgentKeySummary, DemoNote, FrontendModel, FrontendMsg(..))


view : FrontendModel -> Theme.Colors -> Html FrontendMsg
view model colors =
    div [ Attr.class "container mx-auto px-4 md:px-6 py-4 md:py-8 space-y-6" ]
        [ div [ Attr.class "flex flex-col sm:flex-row sm:items-center sm:justify-between gap-3" ]
            [ Components.Header.sectionHeader colors "LLM Agent Keys & Demo Notes"
            , Components.Button.secondary colors (Just AgentKeys_RefreshClicked) "Refresh"
            ]
        , case model.currentUser of
            Nothing ->
                Components.Card.withTitle colors
                    "Sign In Required"
                    [ p [ Attr.class "mb-4 text-sm", Attr.style "color" colors.secondaryText ]
                        [ text "Sign in to view and revoke your authorized LLM agent keys and inspect demo notes." ]
                    , Components.Button.primary colors (Just ToggleLoginModal) "Sign in"
                    ]

            Just _ ->
                div [ Attr.class "space-y-6" ]
                    [ viewQuickstartCard colors
                    , viewKeysCard model.agentKeysPage.keys colors
                    , viewNotesCard model.agentKeysPage.notes colors
                    ]
        ]


viewQuickstartCard : Theme.Colors -> Html FrontendMsg
viewQuickstartCard colors =
    let
        guideCmd =
            "curl -s -X POST \"http://localhost:8000/_r/agentGuide\" -H \"Content-Type: application/json\" -d '{}' | jq -r '.guide'"
    in
    Components.Card.withTitle colors
        "Connect an LLM Agent"
        [ p [ Attr.class "text-sm mb-3", Attr.style "color" colors.secondaryText ]
            [ text "Point any LLM agent at the self-describing guide endpoint (or /llm_guide.md) to run the secure device authorization loop:" ]
        , pre
            [ Attr.class "p-3 rounded text-xs overflow-x-auto mb-3"
            , Attr.style "background-color" colors.secondaryBg
            , Attr.style "color" colors.primaryText
            , Attr.style "border" ("1px solid " ++ colors.border)
            ]
            [ code [] [ text guideCmd ] ]
        , Components.Button.secondary colors (Just (CopyToClipboard guideCmd)) "Copy Guide Command"
        ]


viewKeysCard : List AgentKeySummary -> Theme.Colors -> Html FrontendMsg
viewKeysCard keys colors =
    Components.Card.withTitle colors
        "Authorized Agent Keys"
        [ if List.isEmpty keys then
            p [ Attr.class "text-sm", Attr.style "color" colors.secondaryText ]
                [ text "No agent keys yet. Start a device authorization flow via POST /_r/agentRequestAuth and approve it at /authorize." ]

          else
            div [ Attr.class "space-y-3" ]
                (List.map (viewKeyRow colors) keys)
        ]


viewKeyRow : Theme.Colors -> AgentKeySummary -> Html FrontendMsg
viewKeyRow colors key =
    div
        [ Attr.class "flex flex-col sm:flex-row sm:items-center sm:justify-between gap-3 p-3 rounded"
        , Attr.style "background-color" colors.secondaryBg
        , Attr.style "border" ("1px solid " ++ colors.border)
        ]
        [ div []
            [ div [ Attr.class "font-medium", Attr.style "color" colors.primaryText ]
                [ text (key.agentEmoji ++ " " ++ key.agentName) ]
            , div [ Attr.class "text-xs font-mono", Attr.style "color" colors.secondaryText ]
                [ text ("ID: " ++ key.id) ]
            ]
        , div [ Attr.class "flex items-center gap-3" ]
            [ if key.revoked then
                span [ Attr.class "text-xs font-semibold px-2 py-1 rounded", Attr.style "color" colors.secondaryText ]
                    [ text "Revoked" ]

              else
                Components.Button.danger colors (Just (AgentKeys_RevokeClicked key.id)) "Revoke"
            ]
        ]


viewNotesCard : List DemoNote -> Theme.Colors -> Html FrontendMsg
viewNotesCard notes colors =
    Components.Card.withTitle colors
        "Demo Notes (via agentApply)"
        [ if List.isEmpty notes then
            p [ Attr.class "text-sm", Attr.style "color" colors.secondaryText ]
                [ text "No demo notes yet. Once an agent is authorized, it can create and edit notes here via POST /_r/agentApply." ]

          else
            div [ Attr.class "space-y-3" ]
                (List.map (viewNoteRow colors) notes)
        ]


viewNoteRow : Theme.Colors -> DemoNote -> Html msg
viewNoteRow colors note =
    div
        [ Attr.class "p-3 rounded"
        , Attr.style "background-color" colors.secondaryBg
        , Attr.style "border" ("1px solid " ++ colors.border)
        ]
        [ div [ Attr.class "font-medium text-sm", Attr.style "color" colors.primaryText ]
            [ text ("#" ++ String.fromInt note.id ++ " " ++ note.title) ]
        , if String.isEmpty note.body then
            text ""

          else
            p [ Attr.class "text-sm mt-1 whitespace-pre-wrap", Attr.style "color" colors.secondaryText ]
                [ text note.body ]
        ]
